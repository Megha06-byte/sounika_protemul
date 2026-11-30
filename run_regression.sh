#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
iverilog -g2012 -Wall -I. -s tb_processor -o processor_regression.vvp \
  alu.v branch_unit.v control_unit.v ex_wb_reg.v execution_stage.v \
  fetch_stage.v hazard_unit.v id_ex_reg.v if_id_reg.v instr_decode.v \
  instruction_memory.v pin_controller.v program_counter.v reg_file.v \
  timing_engine.v writeback_stage.v processor.v tb_processor.v
vvp processor_regression.vvp
