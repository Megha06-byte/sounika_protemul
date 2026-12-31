# import cocotb
# from cocotb.clock import Clock
# from cocotb.triggers import ClockCycles, Timer, RisingEdge


# # Tiny Tapeout pin mapping:
# # ui_in[0] = SPI SCK, ui_in[1] = SPI CS_N, ui_in[2] = SPI MOSI
# # uo_out[0] = SPI MISO
# # uo_out[1] = processor_busy
# # uo_out[2] = processor_halted
# # uo_out[3] = descriptor_error
# # uo_out[4] = timing_busy
# # uo_out[5] = timing_timeout
# # uo_out[6] = sampling_busy
# # uo_out[7] = waveform_busy

# SPI_HALF_PERIOD_NS = 200
# HALT_TIMEOUT_CYCLES = 10_000


# def set_spi_pins(dut, cs_n, sck, mosi):
#     dut.ui_in.value = (cs_n << 1) | sck | (mosi << 2)


# async def spi_send_byte(dut, data):
#     """SPI Mode 0, MSB first. Keep CS_N low for the complete command stream."""
#     for bit in range(7, -1, -1):
#         mosi = (data >> bit) & 1
#         set_spi_pins(dut, 0, 0, mosi)
#         await Timer(SPI_HALF_PERIOD_NS, unit="ns")
#         set_spi_pins(dut, 0, 1, mosi)
#         await Timer(SPI_HALF_PERIOD_NS, unit="ns")
#         set_spi_pins(dut, 0, 0, mosi)
#         await Timer(SPI_HALF_PERIOD_NS, unit="ns")


# def bit_value(signal, bit):
#     return str(signal.value[bit])


# def log_outputs(dut):
#     dut._log.info("uo_out  = %s", str(dut.uo_out.value))
#     dut._log.info("uio_out = %s", str(dut.uio_out.value))
#     dut._log.info("uio_oe  = %s", str(dut.uio_oe.value))
#     dut._log.info(
#         "busy=%s halted=%s descriptor_error=%s waveform_busy=%s",
#         bit_value(dut.uo_out, 1),
#         bit_value(dut.uo_out, 2),
#         bit_value(dut.uo_out, 3),
#         bit_value(dut.uo_out, 7),
#     )


# @cocotb.test()
# async def test_spi_to_processor(dut):
#     dut._log.info("Starting corrected SPI-to-processor integration test")

#     cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
#     dut.ena.value = 1
#     dut.rst_n.value = 0
#     dut.uio_in.value = 0
#     set_spi_pins(dut, 1, 0, 0)

#     await ClockCycles(dut.clk, 10)
#     dut.rst_n.value = 1
#     await ClockCycles(dut.clk, 20)

#     # Begin one SPI transaction. The parser returns to STATE_CMD after
#     # each complete instruction write and after the 12-byte descriptor.
#     set_spi_pins(dut, 0, 0, 0)
#     await Timer(500, unit="ns")

#     # Clear instruction memory and assert CPU reset.
#     await spi_send_byte(dut, 0xC0)

#     # Five 16-bit instructions:
#     #   0x8901 = LDI R1, 1
#     #   0x1100 = SET_OE R1
#     #   0x0101 = PIN_OUT R1, mask 0x01
#     #   0xB800 = WAVE_COMMIT (required by current task_finished condition)
#     #   0x9800 = HALT
#     program = [
#         0xA5, 0x89, 0x01,
#         0xA5, 0x11, 0x00,
#         0xA5, 0x01, 0x01,
#         0xA5, 0xB8, 0x00,
#         0xA5, 0x98, 0x00,
#     ]
#     for byte in program:
#         await spi_send_byte(dut, byte)

#     dut._log.info("Five instructions programmed (including WAVE_COMMIT)")

#     # Current spi_programmer descriptor format is exactly 12 bytes:
#     # task_id, start_addr, length[15:8], length[7:0],
#     # deadline_budget[31:24..7:0], start_time[31:24..7:0].
#     # The command byte 0xD0 is not part of those 12 descriptor bytes.
#     descriptor = [
#         0xD0,
#         0x01,                   # task ID
#         0x00,                   # start address
#         0x00, 0x05,             # program length = 5 instructions
#         0x00, 0x00, 0x10, 0x00, # relative deadline budget
#         0x00, 0x00, 0x00, 0x00, # absolute start time
#     ]
#     for byte in descriptor:
#         await spi_send_byte(dut, byte)

#     dut._log.info("Complete 12-byte task descriptor sent")

#     # Release CPU reset only after the descriptor has been fully received.
#     await spi_send_byte(dut, 0xF0)
#     await ClockCycles(dut.clk, 10)

#     # Submit the now-loaded descriptor.
#     await spi_send_byte(dut, 0xD1)
#     await ClockCycles(dut.clk, 10)

#     # End SPI transaction.
#     set_spi_pins(dut, 1, 0, 0)
#     await Timer(500, unit="ns")

#     # A malformed/incomplete descriptor should fail immediately and clearly.
#     assert bit_value(dut.uo_out, 3) == "0", "Descriptor error after submission"

#     halted = False
#     for cycle in range(HALT_TIMEOUT_CYCLES):
#         await RisingEdge(dut.clk)
#         if bit_value(dut.uo_out, 2) == "1":
#             halted = True
#             dut._log.info("Processor core halted after %d cycles", cycle + 1)
#             break

#     if not halted:
#         dut._log.error("Processor did not halt within timeout")
#         log_outputs(dut)
#         assert False, "Processor did not HALT within timeout"

#     await ClockCycles(dut.clk, 5)
#     log_outputs(dut)

#     assert bit_value(dut.uo_out, 3) == "0", "Descriptor error detected"
#     assert bit_value(dut.uio_oe, 0) == "1", "GPIO 0 output enable was not set"
#     assert bit_value(dut.uio_out, 0) == "1", "GPIO 0 was not driven HIGH"

#     dut._log.info("SPI-TO-PROCESSOR TEST PASSED")


# import cocotb
# from cocotb.clock import Clock
# from cocotb.triggers import RisingEdge, Timer

# # ------------------------------------------------------------
# # SPI / TEST CONFIGURATION
# # ------------------------------------------------------------

# CLOCK_PERIOD_NS = 20
# SPI_HALF_PERIOD_NS = 200

# TASK_TIMEOUT_CYCLES = 10000

# # Tiny Tapeout pin mapping:
# # ui_in[0] = SPI SCK
# # ui_in[1] = SPI CS_N
# # ui_in[2] = SPI MOSI
# #
# # uo_out[0] = SPI MISO
# # uo_out[1] = processor_busy
# # uo_out[2] = processor_halted
# # uo_out[3] = descriptor_error
# # uo_out[7] = waveform_busy
# #
# # uio_out = GPIO output values
# # uio_oe  = GPIO output enables


# # ------------------------------------------------------------
# # SPI HELPERS
# # ------------------------------------------------------------

# def set_spi_pins(dut, cs_n, sck, mosi):
#     value = (cs_n << 1) | sck | (mosi << 2)
#     dut.ui_in.value = value


# async def spi_send_byte(dut, data):
#     """SPI Mode 0, MSB first."""

#     for bit in range(7, -1, -1):
#         mosi = (data >> bit) & 1

#         set_spi_pins(dut, 0, 0, mosi)
#         await Timer(SPI_HALF_PERIOD_NS, unit="ns")

#         set_spi_pins(dut, 0, 1, mosi)
#         await Timer(SPI_HALF_PERIOD_NS, unit="ns")

#         set_spi_pins(dut, 0, 0, mosi)
#         await Timer(SPI_HALF_PERIOD_NS, unit="ns")


# async def spi_write_instruction(dut, instruction):
#     """Send CMD_WRITE followed by one 16-bit instruction."""

#     await spi_send_byte(dut, 0xA5)
#     await spi_send_byte(dut, (instruction >> 8) & 0xFF)
#     await spi_send_byte(dut, instruction & 0xFF)


# async def spi_send_descriptor(dut, task_id, start_addr,
#                               program_length, deadline_budget,
#                               start_time):
#     """Send CMD_DESC followed by the 12 descriptor bytes."""

#     descriptor = [
#         task_id,
#         start_addr,
#         (program_length >> 8) & 0xFF,
#         program_length & 0xFF,

#         (deadline_budget >> 24) & 0xFF,
#         (deadline_budget >> 16) & 0xFF,
#         (deadline_budget >> 8) & 0xFF,
#         deadline_budget & 0xFF,

#         (start_time >> 24) & 0xFF,
#         (start_time >> 16) & 0xFF,
#         (start_time >> 8) & 0xFF,
#         start_time & 0xFF,
#     ]

#     await spi_send_byte(dut, 0xD0)

#     for byte in descriptor:
#         await spi_send_byte(dut, byte)


# # ------------------------------------------------------------
# # GPIO / STATUS MONITOR
# # ------------------------------------------------------------

# async def monitor_task_execution(dut, result):
#     """
#     Sample GPIO and processor status every clock cycle.

#     Starts BEFORE CMD_SUBMIT so short transitions cannot
#     be missed.
#     """

#     result["busy_seen"] = False
#     result["task_completed"] = False
#     result["gpio_high_seen"] = False
#     result["gpio_low_after_high"] = False
#     result["descriptor_error_seen"] = False

#     result["first_high_cycle"] = None
#     result["first_low_cycle"] = None
#     result["samples"] = []

#     was_busy = False

#     for cycle in range(TASK_TIMEOUT_CYCLES):

#         await RisingEdge(dut.clk)
#         await Timer(1, unit="ns")

#         status = int(dut.uo_out.value)
#         gpio_out = int(dut.uio_out.value)
#         gpio_oe = int(dut.uio_oe.value)

#         busy = (status >> 1) & 1
#         halted = (status >> 2) & 1
#         descriptor_error = (status >> 3) & 1
#         waveform_busy = (status >> 7) & 1

#         if busy:
#             result["busy_seen"] = True
#             was_busy = True

#         if descriptor_error:
#             result["descriptor_error_seen"] = True

#         # GPIO 0 must actually be enabled before its output
#         # value is considered a valid physical drive.
#         if gpio_oe & 0x01:

#             if gpio_out & 0x01:
#                 if not result["gpio_high_seen"]:
#                     result["first_high_cycle"] = cycle
#                     dut._log.info(
#                         "GPIO 0 HIGH observed at cycle %d", cycle
#                     )

#                 result["gpio_high_seen"] = True

#             elif result["gpio_high_seen"]:
#                 if not result["gpio_low_after_high"]:
#                     result["first_low_cycle"] = cycle
#                     dut._log.info(
#                         "GPIO 0 returned LOW at cycle %d", cycle
#                     )

#                 result["gpio_low_after_high"] = True

#         # Save initial samples and periodic samples for debugging.
#         if cycle < 30 or cycle % 100 == 0:
#             result["samples"].append(
#                 (cycle, status, gpio_oe, gpio_out)
#             )

#         if cycle % 100 == 0:
#             dut._log.info(
#                 "cycle=%d status=%02X busy=%d halted=%d "
#                 "wave_busy=%d GPIO_OE=%02X GPIO_OUT=%02X",
#                 cycle,
#                 status,
#                 busy,
#                 halted,
#                 waveform_busy,
#                 gpio_oe,
#                 gpio_out,
#             )

#         # Do not accept an initially asserted HALT as completion.
#         # Completion requires observing BUSY first, then BUSY low
#         # and HALTED high.
#         if was_busy and not busy and halted:
#             result["task_completed"] = True
#             dut._log.info(
#                 "Task completed after %d monitor cycles", cycle + 1
#             )
#             return

#     dut._log.warning("Task monitor timed out")


# # ------------------------------------------------------------
# # MAIN INTEGRATION TEST
# # ------------------------------------------------------------

# @cocotb.test()
# async def spi_gpio_output_integration_test(dut):

#     dut._log.info("-----------------------------------------")
#     dut._log.info("SPI -> CPU -> GPIO OUTPUT TEST")
#     dut._log.info("-----------------------------------------")

#     # --------------------------------------------------------
#     # 1. CLOCK AND RESET
#     # --------------------------------------------------------

#     cocotb.start_soon(
#         Clock(dut.clk, CLOCK_PERIOD_NS, unit="ns").start()
#     )

#     dut.ena.value = 1
#     dut.rst_n.value = 0
#     dut.uio_in.value = 0

#     # SPI inactive.
#     set_spi_pins(dut, 1, 0, 0)

#     await Timer(200, unit="ns")

#     dut.rst_n.value = 1

#     await Timer(500, unit="ns")

#     dut._log.info("External reset released")

#     # --------------------------------------------------------
#     # 2. START SPI TRANSACTION
#     # --------------------------------------------------------

#     set_spi_pins(dut, 0, 0, 0)
#     await Timer(500, unit="ns")

#     # Clear instruction memory and assert CPU reset.
#     await spi_send_byte(dut, 0xC0)

#     # --------------------------------------------------------
#     # 3. PROGRAM GPIO TEST
#     # --------------------------------------------------------

#     # Program:
#     #
#     # 0: LDI R1, 1
#     # 1: SET_OE R1
#     # 2: PIN_OUT R1, 0x01   -> GPIO 0 HIGH
#     # 3: LDI R1, 0
#     # 4: PIN_OUT R1, 0x01   -> GPIO 0 LOW
#     # 5: WAVE_COMMIT
#     # 6: HALT
#     #
#     # Encodings used:
#     # 0x8901 = LDI R1, 1
#     # 0x1100 = SET_OE R1
#     # 0x0101 = PIN_OUT R1, mask 0x01
#     # 0x8900 = LDI R1, 0
#     # 0xB800 = WAVE_COMMIT
#     # 0x9800 = HALT

#     program = [
#         0x8901,
#         0x1100,
#         0x0101,
#         0x8900,
#         0x0101,
#         0xB800,
#         0x9800,
#     ]

#     for instruction in program:
#         await spi_write_instruction(dut, instruction)

#     dut._log.info(
#         "Programmed %d instructions", len(program)
#     )

#     # --------------------------------------------------------
#     # 4. SEND TASK DESCRIPTOR
#     # --------------------------------------------------------

#     await spi_send_descriptor(
#         dut,
#         task_id=0x01,
#         start_addr=0x00,
#         program_length=len(program),
#         deadline_budget=0x00001000,
#         start_time=0x00000000,
#     )

#     dut._log.info("Task descriptor transmitted")

#     # Release CPU reset.
#     await spi_send_byte(dut, 0xF0)

#     await Timer(500, unit="ns")

#     # Check descriptor error before submission.
#     status = int(dut.uo_out.value)

#     assert ((status >> 3) & 1) == 0, (
#         f"Descriptor error before submission: status=0x{status:02X}"
#     )

#     # --------------------------------------------------------
#     # 5. START MONITOR BEFORE SUBMISSION
#     # --------------------------------------------------------

#     result = {}

#     monitor = cocotb.start_soon(
#         monitor_task_execution(dut, result)
#     )

#     # Submit descriptor.
#     await spi_send_byte(dut, 0xD1)

#     dut._log.info("Task submitted; monitoring execution")

#     # End SPI transaction.
#     set_spi_pins(dut, 1, 0, 0)

#     # Wait for monitor to finish or time out.
#     await monitor

#     # --------------------------------------------------------
#     # 6. REPORT AND ASSERT RESULTS
#     # --------------------------------------------------------

#     dut._log.info("-----------------------------------------")
#     dut._log.info("GPIO TEST RESULTS")
#     dut._log.info("-----------------------------------------")

#     dut._log.info("Busy observed       : %s", result["busy_seen"])
#     dut._log.info("Task completed      : %s", result["task_completed"])
#     dut._log.info("GPIO HIGH observed  : %s", result["gpio_high_seen"])
#     dut._log.info(
#         "GPIO LOW after HIGH : %s",
#         result["gpio_low_after_high"],
#     )
#     dut._log.info(
#         "Descriptor error    : %s",
#         result["descriptor_error_seen"],
#     )

#     if result["descriptor_error_seen"]:
#         assert False, "SPI programmer reported descriptor_error"

#     assert result["busy_seen"], (
#         "Processor busy was never observed after task submission"
#     )

#     assert result["gpio_high_seen"], (
#         "GPIO 0 was never observed driving HIGH"
#     )

#     assert result["gpio_low_after_high"], (
#         "GPIO 0 did not return LOW after driving HIGH"
#     )

#     assert result["task_completed"], (
#         "Processor task did not complete before timeout"
#     )

#     # Final physical output checks.
#     final_oe = int(dut.uio_oe.value)
#     final_out = int(dut.uio_out.value)

#     assert final_oe & 0x01, (
#         f"GPIO 0 output enable was lost: uio_oe=0x{final_oe:02X}"
#     )

#     assert not (final_out & 0x01), (
#         f"GPIO 0 should finish LOW: uio_out=0x{final_out:02X}"
#     )

#     dut._log.info("-----------------------------------------")
#     dut._log.info("SPI GPIO OUTPUT INTEGRATION TEST PASSED")
#     dut._log.info("-----------------------------------------")


"""
Four-task integration test for tt_um_protocol_emulator.

What it exercises:
  * Four separately programmed instruction streams in instruction memory.
  * Four SPI task descriptors.
  * Task A occupies the CPU with DELAY while B, C and D are enqueued.
  * B, C and D are submitted in that order, with deadlines deliberately out of submission order.
  * The CPU prepares tasks serially; waveform players can play previously
    committed tasks while the CPU prepares later tasks.
  * Tasks use four disjoint GPIO pins so the GPIO manager can allocate separate
    players concurrently.

This is a multi-task/player-concurrency test, not a claim that the CPU executes
multiple instruction streams simultaneously.
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, Timer

CMD_CLEAR = 0xC0
CMD_WRITE = 0xA5
CMD_SET_ADDR = 0xA6
CMD_FINISH = 0xF0
CMD_DESC = 0xD0
CMD_SUBMIT = 0xD1

OP_SET_OE = 0b00010
OP_DELAY = 0b00011
OP_LDI = 0b10001
OP_HALT = 0b10011
OP_WAVE_WRITE = 0b10110
OP_WAVE_COMMIT = 0b10111


def enc_ldi(rd, imm8):
    return (OP_LDI << 11) | ((rd & 7) << 8) | (imm8 & 0xFF)


def enc_set_oe(rs1):
    return (OP_SET_OE << 11) | ((rs1 & 7) << 8)


def enc_delay(rs1):
    return (OP_DELAY << 11) | ((rs1 & 7) << 8)


def enc_wave_write(mask_reg, value_reg, duration_reg):
    # instr_decode.v: RS3=mask, RS1=value, RS2=duration.
    return (
        (OP_WAVE_WRITE << 11)
        | ((mask_reg & 7) << 8)
        | ((value_reg & 7) << 5)
        | ((duration_reg & 7) << 2)
    )


def enc_wave_commit():
    return OP_WAVE_COMMIT << 11


def enc_halt():
    return OP_HALT << 11


def bit_value(handle, index):
    try:
        value = str(handle.value[index]).upper()
        if value == "0":
            return 0
        if value == "1":
            return 1
    except (ValueError, TypeError, AttributeError, IndexError):
        pass
    return None


def bus_text(handle):
    try:
        return str(handle.value)
    except Exception:
        return "<unreadable>"


async def wait_cycles(dut, count):
    for _ in range(count):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")


class SpiHost:
    def __init__(self, dut, clocks_per_half_bit=5):
        self.dut = dut
        self.half = clocks_per_half_bit

    async def transaction(self, *data):
        # Idle high CS, SCK low.
        self.dut.ui_in.value = 0b00000010
        for _ in range(8):
            await RisingEdge(self.dut.clk)

        # Select.
        self.dut.ui_in.value = 0
        for _ in range(8):
            await RisingEdge(self.dut.clk)

        # SPI mode 0, MSB first. Slow enough for the RTL synchronizers.
        for byte in data:
            byte &= 0xFF
            for bit in range(7, -1, -1):
                mosi = (byte >> bit) & 1
                self.dut.ui_in.value = mosi << 2
                for _ in range(self.half):
                    await RisingEdge(self.dut.clk)
                self.dut.ui_in.value = (mosi << 2) | 1
                for _ in range(self.half):
                    await RisingEdge(self.dut.clk)
                self.dut.ui_in.value = mosi << 2
                for _ in range(self.half):
                    await RisingEdge(self.dut.clk)

        # End transaction.
        self.dut.ui_in.value = 0b00000010
        for _ in range(8):
            await RisingEdge(self.dut.clk)

    async def program(self, start_addr, instructions):
        await self.transaction(CMD_SET_ADDR, start_addr)
        for inst in instructions:
            await self.transaction(CMD_WRITE, (inst >> 8) & 0xFF, inst & 0xFF)

    async def submit(self, task_id, start_addr, length, deadline_budget,
                    start_time=0):
        descriptor = [
            task_id & 0xFF,
            start_addr & 0xFF,
            (length >> 8) & 0xFF,
            length & 0xFF,
            (deadline_budget >> 24) & 0xFF,
            (deadline_budget >> 16) & 0xFF,
            (deadline_budget >> 8) & 0xFF,
            deadline_budget & 0xFF,
            (start_time >> 24) & 0xFF,
            (start_time >> 16) & 0xFF,
            (start_time >> 8) & 0xFF,
            start_time & 0xFF,
        ]
        await self.transaction(CMD_DESC, *descriptor)
        err = bit_value(self.dut.uo_out, 3)
        assert err == 0, (
            f"descriptor_error after loading task 0x{task_id:02X}: "
            f"uo_out={bus_text(self.dut.uo_out)}"
        )
        await self.transaction(CMD_SUBMIT)
        # Allow task_pending -> scheduler handshake to complete before the
        # next CMD_DESC. This does not wait for CPU execution to finish.
        await wait_cycles(self.dut, 8)


@cocotb.test()
async def spi_three_tasks_with_overlapping_playback(dut):
    dut._log.info("Starting four-task scheduler/player integration test")

    dut.ui_in.value = 0b00000010
    dut.uio_in.value = 0
    dut.ena.value = 1
    dut.rst_n.value = 0
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await wait_cycles(dut, 12)
    dut.rst_n.value = 1
    await wait_cycles(dut, 20)

    spi = SpiHost(dut)

    # Task A: GPIO0 HIGH for 40 * 255 cycles. After COMMIT, the CPU executes
    # twenty DELAY R5 instructions (20 * 255 cycles) before HALT. This keeps
    # the CPU occupied long enough to enqueue B and C while A is playing.
    task_a = [
        enc_ldi(1, 0x01),       # R1 = GPIO0 mask
        enc_ldi(2, 0xFF),       # R2 = 255-cycle DATA duration
        enc_ldi(3, 0x01),       # R3 = GPIO0 HIGH
        enc_ldi(4, 0x0F),       # R4 = enable GPIO0..GPIO3
        enc_ldi(5, 0xFF),       # R5 = delay 255
        enc_set_oe(4),
    ]
    task_a += [enc_wave_write(1, 3, 2) for _ in range(40)]
    task_a += [enc_wave_commit()]
    task_a += [enc_delay(5) for _ in range(20)]
    task_a += [enc_halt()]

    # Task B: GPIO1 HIGH. Submitted before C, with a later deadline.
    task_b = [
        enc_ldi(1, 0x02),
        enc_ldi(2, 0xFF),
        enc_ldi(3, 0x02),
    ]
    task_b += [enc_wave_write(1, 3, 2) for _ in range(12)]
    task_b += [enc_wave_commit(), enc_halt()]

    # Task C: GPIO2 HIGH. Submitted after B, but with an earlier deadline.
    task_c = [
        enc_ldi(1, 0x04),
        enc_ldi(2, 0xFF),
        enc_ldi(3, 0x04),
    ]
    task_c += [enc_wave_write(1, 3, 2) for _ in range(12)]
    task_c += [enc_wave_commit(), enc_halt()]

    # Task D: GPIO3 HIGH. It is submitted last but has the second-earliest
    # deadline, allowing the EDF queue to distinguish arrival order from
    # deadline order.
    task_d = [
        enc_ldi(1, 0x08),
        enc_ldi(2, 0xFF),
        enc_ldi(3, 0x08),
    ]
    task_d += [enc_wave_write(1, 3, 2) for _ in range(12)]
    task_d += [enc_wave_commit(), enc_halt()]

    # Non-overlapping instruction-memory regions.
    ADDR_A = 0
    ADDR_B = 80
    ADDR_C = 112
    ADDR_D = 144

    assert ADDR_A + len(task_a) <= ADDR_B
    assert ADDR_B + len(task_b) <= ADDR_C
    assert ADDR_C + len(task_c) <= ADDR_D
    assert ADDR_D + len(task_d) <= 256

    dut._log.info(
        "Program sizes: A=%d instructions, B=%d, C=%d, D=%d",
        len(task_a), len(task_b), len(task_c), len(task_d)
    )

    await spi.transaction(CMD_CLEAR)
    await spi.program(ADDR_A, task_a)
    await spi.program(ADDR_B, task_b)
    await spi.program(ADDR_C, task_c)
    await spi.program(ADDR_D, task_d)
    await spi.transaction(CMD_FINISH)

    # A is submitted first and starts the CPU. Its long DELAY section keeps
    # the CPU busy while B and C enter the scheduler queue.
    await spi.submit(
        task_id=0xA1,
        start_addr=ADDR_A,
        length=len(task_a),
        deadline_budget=0x7FFFFFFF,
    )
    dut._log.info("Submitted task A (0xA1); now queueing B and C")

    # B arrives first but has a later deadline.
    await spi.submit(
        task_id=0xB2,
        start_addr=ADDR_B,
        length=len(task_b),
        deadline_budget=0x00010000,
    )

    # C arrives second but has an earlier deadline. Once A finishes, EDF
    # should choose C before B from the scheduler queue.
    await spi.submit(
        task_id=0xC3,
        start_addr=ADDR_C,
        length=len(task_c),
        deadline_budget=0x00001000,
    )
    # D is submitted fourth, with a deadline earlier than B but later than C.
    await spi.submit(
        task_id=0xD4,
        start_addr=ADDR_D,
        length=len(task_d),
        deadline_budget=0x00002000,
    )
    dut._log.info(
        "Queued B, C and D. Arrival order B->C->D; deadline order C->D->B."
    )

    seen_busy = False
    seen_halt = False
    seen_wave_busy = False
    seen_gpio0 = False
    seen_gpio1 = False
    seen_gpio2 = False
    seen_gpio3 = False
    seen_all_four_high = False
    descriptor_error_seen = False

    # A lasts 40*255=10200 cycles; B and C each last 12*255=3060 cycles.
    # Allow enough time for all three complete tasks to be prepared/played.
    for cycle in range(30000):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")

        busy = bit_value(dut.uo_out, 1)
        halted = bit_value(dut.uo_out, 2)
        wave_busy = bit_value(dut.uo_out, 7)
        desc_err = bit_value(dut.uo_out, 3)

        if busy == 1:
            seen_busy = True
        if halted == 1:
            seen_halt = True
        if wave_busy == 1:
            seen_wave_busy = True
        if desc_err == 1:
            descriptor_error_seen = True

        oe = [bit_value(dut.uio_oe, i) for i in range(4)]
        out = [bit_value(dut.uio_out, i) for i in range(4)]

        if oe[0] == 1 and out[0] == 1:
            seen_gpio0 = True
        if oe[1] == 1 and out[1] == 1:
            seen_gpio1 = True
        if oe[2] == 1 and out[2] == 1:
            seen_gpio2 = True
        if oe[3] == 1 and out[3] == 1:
            seen_gpio3 = True
        if all(oe[i] == 1 and out[i] == 1 for i in range(4)):
            seen_all_four_high = True

        # Once all four task pins have been driven and waveform activity
        # has returned idle, the four-task run is complete.
        if seen_gpio0 and seen_gpio1 and seen_gpio2 and seen_gpio3 and wave_busy == 0:
            break

    dut._log.info(
        "Results: busy=%s halt=%s waveform_busy_seen=%s "
        "GPIO0=%s GPIO1=%s GPIO2=%s GPIO3=%s all_four_high=%s",
        seen_busy, seen_halt, seen_wave_busy,
        seen_gpio0, seen_gpio1, seen_gpio2, seen_gpio3, seen_all_four_high
    )

    assert not descriptor_error_seen, (
        "descriptor_error asserted during multi-task submission/execution; "
        f"uo_out={bus_text(dut.uo_out)}"
    )
    assert seen_busy, "No processor_busy pulse was observed"
    assert seen_wave_busy, "No waveform activity was observed"
    assert seen_gpio0, "Task A never drove GPIO0 HIGH"
    assert seen_gpio1, "Task B never drove GPIO1 HIGH"
    assert seen_gpio2, "Task C never drove GPIO2 HIGH"
    assert seen_gpio3, "Task D never drove GPIO3 HIGH"
    assert seen_all_four_high, (
        "The four task outputs were not simultaneously observed HIGH. "
        "Check whether independent players overlap as intended. "
        f"uio_out={bus_text(dut.uio_out)}, uio_oe={bus_text(dut.uio_oe)}"
    )

    # All tasks should eventually drain from the shared dispatcher/player
    # path. GPIO output-enable remains configured and is not expected to fall.
    idle = False
    for _ in range(30000):
        await RisingEdge(dut.clk)
        await Timer(1, unit="ns")
        if bit_value(dut.uo_out, 7) == 0:
            idle = True
            break

    assert idle, (
        "Waveform subsystem did not return idle; "
        f"uo_out={bus_text(dut.uo_out)}, "
        f"uio_out={bus_text(dut.uio_out)}, uio_oe={bus_text(dut.uio_oe)}"
    )

    dut._log.info(
        "PASS: four tasks submitted; A overlapped with later task preparation; "
        "all four GPIO outputs were driven; waveform subsystem drained"
    )