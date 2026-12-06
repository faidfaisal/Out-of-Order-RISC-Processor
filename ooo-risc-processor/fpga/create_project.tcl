# =============================================================================
# create_project.tcl - Vivado project for RTL simulation (xsim) and synthesis.
#
#   vivado -mode batch -source fpga/create_project.tcl
#   vivado vivado/ooo_risc.xpr          # open the GUI
#
# Simulation: tb_soc is the top. Point it at a program with
#   set_property -name {xsim.simulate.xsim.more_options} \
#     -value {-testplusarg IMEM=<abs>/build/sw/matmul.imem.hex \
#             -testplusarg DMEM=<abs>/build/sw/matmul.dmem.hex} \
#     -objects [get_filesets sim_1]
# (run `make sw` first to assemble the benchmarks)
# =============================================================================
set root [file normalize [file join [file dirname [info script]] ..]]
set part xc7a100tcsg324-1    ;# Artix-7 100T (Nexys A7 / Arty A7-100)

create_project ooo_risc [file join $root vivado] -part $part -force

set rtl {
  core_pkg.sv decoder.sv fetch.sv regfile.sv rat.sv rob.sv
  reservation_station.sv alu_unit.sv mul_unit.sv lsq.sv cdb_arbiter.sv
  dcache.sv main_memory.sv core_top.sv soc_top.sv
}
foreach f $rtl { add_files -norecurse [file join $root rtl $f] }
set_property file_type SystemVerilog [get_files *.sv]
set_property top core_top [current_fileset]

add_files -fileset sim_1 -norecurse [file join $root tb sv tb_soc.sv]
set_property file_type SystemVerilog [get_files -of_objects [get_filesets sim_1] *.sv]
set_property top tb_soc [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]

puts "Project created at [file join $root vivado ooo_risc.xpr]"
