# Makefile
# See https://docs.cocotb.org/en/stable/quickstart.html for more info

# defaults
SIM ?= icarus
FST ?= -fst # Use more efficient FST format
TOPLEVEL_LANG ?= verilog
SRC_DIR = $(PWD)/../src
PROJECT_SOURCES = project.v \
    processor.v \
    alu.v branch_unit.v control_unit.v \
    dispatcher.v execution.v ex_wb_reg.v \
    fetch_stage.v id_ex_reg.v if_id_reg.v \
    instr_decode.v instruction_memory.v \
    pin_controller.v pin_dispatcher.v gpio_manager.v \
    player.v global_clock.v \
    program_counter.v reg_file.v \
    sampling_engine.v scheduler.v spi_programmer.v \
    timing_engine.v waveform_fifo.v waveform_subsystem.v \
    waveform_write.v commit_fifo.v \
    writeback_stage.v \
    sram_bb.v

# IHP SRAM behavioural models
SRAM_MODEL_DIR = $(PWD)/sram_model

SRAM_MODEL = $(SRAM_MODEL_DIR)/RM_IHPSG13_1P_256x16_c2_bm_bist.v \
             $(SRAM_MODEL_DIR)/RM_IHPSG13_1P_core_behavioral_bm_bist.v

VERILOG_SOURCES += $(SRAM_MODEL)

# Use the physical SRAM module interface in RTL and gate-level simulation.
# SIM prevents the blackbox declaration from being compiled.
COMPILE_ARGS += -DUSE_IHP_SRAM
COMPILE_ARGS += -DSIM
COMPILE_ARGS += -DFUNCTIONAL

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
