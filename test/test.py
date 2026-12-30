import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer, RisingEdge


# Tiny Tapeout pin mapping:
# ui_in[0] = SPI SCK, ui_in[1] = SPI CS_N, ui_in[2] = SPI MOSI
# uo_out[0] = SPI MISO
# uo_out[1] = processor_busy
# uo_out[2] = processor_halted
# uo_out[3] = descriptor_error
# uo_out[4] = timing_busy
# uo_out[5] = timing_timeout
# uo_out[6] = sampling_busy
# uo_out[7] = waveform_busy

SPI_HALF_PERIOD_NS = 200
HALT_TIMEOUT_CYCLES = 10_000


def set_spi_pins(dut, cs_n, sck, mosi):
    dut.ui_in.value = (cs_n << 1) | sck | (mosi << 2)


async def spi_send_byte(dut, data):
    """SPI Mode 0, MSB first. Keep CS_N low for the complete command stream."""
    for bit in range(7, -1, -1):
        mosi = (data >> bit) & 1
        set_spi_pins(dut, 0, 0, mosi)
        await Timer(SPI_HALF_PERIOD_NS, unit="ns")
        set_spi_pins(dut, 0, 1, mosi)
        await Timer(SPI_HALF_PERIOD_NS, unit="ns")
        set_spi_pins(dut, 0, 0, mosi)
        await Timer(SPI_HALF_PERIOD_NS, unit="ns")


def bit_value(signal, bit):
    return str(signal.value[bit])


def log_outputs(dut):
    dut._log.info("uo_out  = %s", str(dut.uo_out.value))
    dut._log.info("uio_out = %s", str(dut.uio_out.value))
    dut._log.info("uio_oe  = %s", str(dut.uio_oe.value))
    dut._log.info(
        "busy=%s halted=%s descriptor_error=%s waveform_busy=%s",
        bit_value(dut.uo_out, 1),
        bit_value(dut.uo_out, 2),
        bit_value(dut.uo_out, 3),
        bit_value(dut.uo_out, 7),
    )


@cocotb.test()
async def test_spi_to_processor(dut):
    dut._log.info("Starting corrected SPI-to-processor integration test")

    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    dut.ena.value = 1
    dut.rst_n.value = 0
    dut.uio_in.value = 0
    set_spi_pins(dut, 1, 0, 0)

    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 20)

    # Begin one SPI transaction. The parser returns to STATE_CMD after
    # each complete instruction write and after the 12-byte descriptor.
    set_spi_pins(dut, 0, 0, 0)
    await Timer(500, unit="ns")

    # Clear instruction memory and assert CPU reset.
    await spi_send_byte(dut, 0xC0)

    # Five 16-bit instructions:
    #   0x8901 = LDI R1, 1
    #   0x1100 = SET_OE R1
    #   0x0101 = PIN_OUT R1, mask 0x01
    #   0xB800 = WAVE_COMMIT (required by current task_finished condition)
    #   0x9800 = HALT
    program = [
        0xA5, 0x89, 0x01,
        0xA5, 0x11, 0x00,
        0xA5, 0x01, 0x01,
        0xA5, 0xB8, 0x00,
        0xA5, 0x98, 0x00,
    ]
    for byte in program:
        await spi_send_byte(dut, byte)

    dut._log.info("Five instructions programmed (including WAVE_COMMIT)")

    # Current spi_programmer descriptor format is exactly 12 bytes:
    # task_id, start_addr, length[15:8], length[7:0],
    # deadline_budget[31:24..7:0], start_time[31:24..7:0].
    # The command byte 0xD0 is not part of those 12 descriptor bytes.
    descriptor = [
        0xD0,
        0x01,                   # task ID
        0x00,                   # start address
        0x00, 0x05,             # program length = 5 instructions
        0x00, 0x00, 0x10, 0x00, # relative deadline budget
        0x00, 0x00, 0x00, 0x00, # absolute start time
    ]
    for byte in descriptor:
        await spi_send_byte(dut, byte)

    dut._log.info("Complete 12-byte task descriptor sent")

    # Release CPU reset only after the descriptor has been fully received.
    await spi_send_byte(dut, 0xF0)
    await ClockCycles(dut.clk, 10)

    # Submit the now-loaded descriptor.
    await spi_send_byte(dut, 0xD1)
    await ClockCycles(dut.clk, 10)

    # End SPI transaction.
    set_spi_pins(dut, 1, 0, 0)
    await Timer(500, unit="ns")

    # A malformed/incomplete descriptor should fail immediately and clearly.
    assert bit_value(dut.uo_out, 3) == "0", "Descriptor error after submission"

    halted = False
    for cycle in range(HALT_TIMEOUT_CYCLES):
        await RisingEdge(dut.clk)
        if bit_value(dut.uo_out, 2) == "1":
            halted = True
            dut._log.info("Processor core halted after %d cycles", cycle + 1)
            break

    if not halted:
        dut._log.error("Processor did not halt within timeout")
        log_outputs(dut)
        assert False, "Processor did not HALT within timeout"

    await ClockCycles(dut.clk, 5)
    log_outputs(dut)

    assert bit_value(dut.uo_out, 3) == "0", "Descriptor error detected"
    assert bit_value(dut.uio_oe, 0) == "1", "GPIO 0 output enable was not set"
    assert bit_value(dut.uio_out, 0) == "1", "GPIO 0 was not driven HIGH"

    dut._log.info("SPI-TO-PROCESSOR TEST PASSED")
