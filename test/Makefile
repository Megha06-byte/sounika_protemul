# Makefile
# See https://docs.cocotb.org/en/stable/quickstart.html for more info

# defaults
SIM ?= icarus
FST ?= -fst # Use more efficient FST format
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
PROJECT_SOURCES = project.v \
    alu.v branch_unit.v control_unit.v ex_wb_reg.v \
    execution.v execution_stage_helper.v execution_stage_main.v \
    fetch_stage.v gpio_arbiter.v hazard_unit.v \
    helper_control_unit.v helper_decoder.v helper_fetch_stage.v \
    helper_id_ex.v helper_if_id.v helper_instruction_memory.v \
    helper_register_file.v helper_writeback.v \
    id_ex_reg.v if_id_reg.v instr_decode.v \
    instruction_memory.v pin_controller.v \
    processor_helper.v processor_main.v processor_system.v \
    program_counter.v reg_file.v \
    sampling_arbiter.v sampling_engine.v \
    spi_programmer.v timing_arbiter.v timing_engine.v \
    waveform_arbiter.v waveform_fifo.v waveform_player.v \
    waveform_subsystem.v writeback_stage.v
ifneq ($(GATES),yes)

# RTL simulation:
SIM_BUILD				= sim_build/rtl
VERILOG_SOURCES += $(addprefix $(SRC_DIR)/,$(PROJECT_SOURCES))

else

# Gate level simulation:
SIM_BUILD				= sim_build/gl
COMPILE_ARGS    += -DGL_TEST
COMPILE_ARGS    += -DFUNCTIONAL
COMPILE_ARGS    += -DSIM
VERILOG_SOURCES += $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_io/verilog/sg13cmos5l_io.v
VERILOG_SOURCES += $(PDK_ROOT)/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/verilog/sg13cmos5l_stdcell.v

# this gets copied in by the GDS action workflow
VERILOG_SOURCES += $(PWD)/gate_level_netlist.v

endif

# Allow sharing configuration between design and testbench via `include`:
COMPILE_ARGS 		+= -I$(SRC_DIR)

# Include the testbench sources:
VERILOG_SOURCES += $(PWD)/tb.v
TOPLEVEL = tb

# List test modules to run, separated by commas and without the .py suffix:
COCOTB_TEST_MODULES = test

# include cocotb's make rules to take care of the simulator setup
include $(shell cocotb-config --makefiles)/Makefile.sim
