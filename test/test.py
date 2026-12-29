
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer, RisingEdge


# ============================================================
# Tiny Tapeout pin mapping
# ============================================================
# ui_in[0] = SPI SCK
# ui_in[1] = SPI CS_N
# ui_in[2] = SPI MOSI
#
# uo_out[0] = SPI MISO
# uo_out[1] = processor_busy
# uo_out[2] = processor_halted
# uo_out[3] = descriptor_error
# uo_out[4] = timing_busy
# uo_out[5] = timing_timeout
# uo_out[6] = sampling_busy
# uo_out[7] = waveform_busy


def set_spi_pins(dut, cs_n, sck, mosi):
    dut.ui_in.value = (cs_n << 1) | sck | (mosi << 2)


async def spi_send_byte(dut, data):
    """SPI Mode 0, MSB first."""

    for bit in range(7, -1, -1):
        mosi = (data >> bit) & 1

        # Set MOSI while SCK is low.
        set_spi_pins(dut, 0, 0, mosi)
        await Timer(200, unit="ns")

        # Rising edge: SPI programmer samples MOSI.
        set_spi_pins(dut, 0, 1, mosi)
        await Timer(200, unit="ns")

        # Return SCK low.
        set_spi_pins(dut, 0, 0, mosi)
        await Timer(200, unit="ns")


def read_bit(signal, bit):
    """Read one bit without converting a bus containing X values."""
    return str(signal.value[bit])


def log_outputs(dut):
    dut._log.info("uo_out  = %s", str(dut.uo_out.value))
    dut._log.info("uio_out = %s", str(dut.uio_out.value))
    dut._log.info("uio_oe  = %s", str(dut.uio_oe.value))

    dut._log.info(
        "processor_busy=%s processor_halted=%s "
        "descriptor_error=%s waveform_busy=%s",
        read_bit(dut.uo_out, 1),
        read_bit(dut.uo_out, 2),
        read_bit(dut.uo_out, 3),
        read_bit(dut.uo_out, 7),
    )


@cocotb.test()
async def test_spi_to_processor(dut):

    dut._log.info("Starting SPI-to-processor integration test")

    # ========================================================
    # 1. Clock and reset
    # ========================================================

    cocotb.start_soon(
        Clock(dut.clk, 20, unit="ns").start()
    )

    dut.ena.value = 1
    dut.rst_n.value = 0
    dut.uio_in.value = 0

    # SPI inactive.
    set_spi_pins(dut, 1, 0, 0)

    await ClockCycles(dut.clk, 10)

    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 10)

    # ========================================================
    # 2. Start SPI programming transaction
    # ========================================================

    set_spi_pins(dut, 0, 0, 0)
    await Timer(500, unit="ns")

    # Clear instruction memory and hold CPU reset.
    await spi_send_byte(dut, 0xC0)

    dut._log.info("Instruction memory clear command sent")

    # ========================================================
    # 3. Program instructions
    # ========================================================
    #
    # LDI     R1, 1       = 0x8901
    # SET_OE  R1          = 0x1100
    # PIN_OUT R1, 0x01    = 0x0101
    # HALT                = 0x9800
    #
    # Each instruction:
    #   0xA5, instruction[15:8], instruction[7:0]
    # ========================================================

    program = [
        0xA5, 0x89, 0x01,  # LDI R1, 1
        0xA5, 0x11, 0x00,  # SET_OE R1
        0xA5, 0x01, 0x01,  # PIN_OUT R1, 0x01
        0xA5, 0x98, 0x00,  # HALT
    ]

    for byte in program:
        await spi_send_byte(dut, byte)

    dut._log.info("Four instructions programmed")

    # ========================================================
    # 4. Load task descriptor
    # ========================================================
    #
    # CMD_DESC = 0xD0
    #
    # Descriptor:
    #   Byte 0: Task ID
    #   Byte 1: Start address
    #   Byte 2-3: Program length (big-endian)
    #   Byte 4-7: Relative deadline budget (big-endian)
    #
    # Task ID         = 0x01
    # Start address   = 0x00
    # Program length  = 4 instructions
    # Deadline budget = 0x00001000
    # ========================================================

    descriptor = [
        0xD0,
        0x01,                   # Task ID
        0x00,                   # Start address
        0x00, 0x04,             # Program length
        0x00, 0x00, 0x10, 0x00 # Deadline budget
    ]

    for byte in descriptor:
        await spi_send_byte(dut, byte)

    dut._log.info("Task descriptor sent")

    # ========================================================
    # 5. Release reset BEFORE task submission
    # ========================================================

    await spi_send_byte(dut, 0xF0)

    dut._log.info("CPU reset release command sent")

    # Allow reset deassertion to propagate.
    await ClockCycles(dut.clk, 5)

    # Submit task to the active scheduler.
    await spi_send_byte(dut, 0xD1)

    dut._log.info("Task submission command sent")

    await ClockCycles(dut.clk, 5)

    # End SPI transaction.
    set_spi_pins(dut, 1, 0, 0)
    await Timer(500, unit="ns")

    # ========================================================
    # 6. Wait for processor to HALT
    # ========================================================

    halted = False

    for cycle in range(500):

        await RisingEdge(dut.clk)

        halted_bit = read_bit(dut.uo_out, 2)

        if halted_bit == "1":
            halted = True

            dut._log.info(
                "Processor halted after %d cycles",
                cycle + 1
            )
            break

    if not halted:
        dut._log.error("Processor did not halt within timeout")
        log_outputs(dut)

        assert False, "Processor did not HALT within timeout"

    await ClockCycles(dut.clk, 2)

    # ========================================================
    # 7. Verify outputs
    # ========================================================

    dut._log.info("Final processor status:")
    log_outputs(dut)

    # Processor must report HALT.
    assert read_bit(dut.uo_out, 2) == "1", \
        "Processor did not HALT"

    # No descriptor error.
    assert read_bit(dut.uo_out, 3) == "0", \
        "Descriptor error detected or unknown"

    # GPIO 0 must be configured as output.
    assert read_bit(dut.uio_oe, 0) == "1", \
        "GPIO 0 output enable not set or unknown"

    # GPIO 0 must be driven HIGH.
    assert read_bit(dut.uio_out, 0) == "1", \
        "GPIO 0 output is not HIGH or unknown"

    dut._log.info("--------------------------------")
    dut._log.info("SPI-TO-PROCESSOR TEST PASSED")
    dut._log.info("--------------------------------")
