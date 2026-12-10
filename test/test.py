
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer


# ui_in mapping:
# bit 0 = SPI SCK
# bit 1 = SPI CS_N
# bit 2 = SPI MOSI

def set_spi_pins(dut, cs_n, sck, mosi):
    dut.ui_in.value = (cs_n << 1) | sck | (mosi << 2)


async def spi_send_byte(dut, data):
    """SPI Mode 0, MSB first."""
    for bit in range(7, -1, -1):
        mosi = (data >> bit) & 1

        # Set MOSI while clock is low.
        set_spi_pins(dut, 0, 0, mosi)
        await Timer(200, unit="ns")

        # Rising edge: programmer samples the bit.
        set_spi_pins(dut, 0, 1, mosi)
        await Timer(200, unit="ns")

        # Return clock low.
        set_spi_pins(dut, 0, 0, mosi)
        await Timer(200, unit="ns")


@cocotb.test()
async def test_spi_to_processor(dut):

    dut._log.info("Starting SPI-to-processor integration test")

    # 50 MHz system clock
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())

    dut.ena.value = 1
    dut.rst_n.value = 0
    dut.uio_in.value = 0
    set_spi_pins(dut, 1, 0, 0)

    await ClockCycles(dut.clk, 10)

    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 10)

    # --------------------------------------------------
    # 1. Clear instruction memory
    # --------------------------------------------------

    set_spi_pins(dut, 0, 0, 0)
    await Timer(500, unit="ns")

    await spi_send_byte(dut, 0xC0)

    # --------------------------------------------------
    # 2. Program the processor
    #
    # LDI     R1, 1       = 0x8801
    # SET_OE  R1          = 0x1100
    # PIN_OUT R1, 0x01    = 0x0101
    # HALT                = 0x9800
    # --------------------------------------------------

    program = [
        0xC0,

        0xA5, 0x89, 0x01,
        0xA5, 0x11, 0x00,
        0xA5, 0x01, 0x01,
        0xA5, 0x98, 0x00,

        0xF0
    ]

    for byte in program[1:]:
        await spi_send_byte(dut, byte)

    # End SPI transaction.
    set_spi_pins(dut, 1, 0, 0)

    # --------------------------------------------------
    # 3. Allow processor to execute
    # --------------------------------------------------

    await ClockCycles(dut.clk, 100)

    # --------------------------------------------------
    # 4. Verify processor outputs
    # --------------------------------------------------

    status = int(dut.uo_out.value)
    gpio_out = int(dut.uio_out.value)
    gpio_oe = int(dut.uio_oe.value)

    dut._log.info("Status output: 0x%02X", status)
    dut._log.info("GPIO output:   0x%02X", gpio_out)
    dut._log.info("GPIO enable:   0x%02X", gpio_oe)

    # CPU must have halted.
    assert (status & (1 << 1)) != 0, "Processor did not HALT"

    # GPIO 0 must be configured as output.
    assert (gpio_oe & 0x01) != 0, "GPIO 0 output enable not set"

    # GPIO 0 must be driven HIGH.
    assert (gpio_out & 0x01) != 0, "GPIO 0 output is not HIGH"

    # No processor fault.
    assert (status & (1 << 2)) == 0, "Processor fault detected"

    dut._log.info("--------------------------------")
    dut._log.info("SPI-TO-PROCESSOR TEST PASSED")
    dut._log.info("--------------------------------")
