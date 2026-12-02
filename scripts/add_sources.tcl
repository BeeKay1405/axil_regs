# add_sources.tcl
# Run inside the open Vivado project (Tcl Console at the bottom of the window):
#     source C:/FPGA/axil_regs/scripts/add_sources.tcl
#
# Adds every .v file that sits in the project's own source folders
#     axil_regs.srcs/sources_1/new   -> Design Sources
#     axil_regs.srcs/sim_1/new       -> Simulation Sources
# (the files already live inside the project, so nothing is referenced
#  from outside it). Safe to run again: files already added are skipped.
#
# Edit the two lines below when the design grows.

set design_top top                   ;# FPGA wrapper
set sim_top    tb_top             ;# change to tb_slave or tb_master to run those

set proj_dir [get_property DIRECTORY [current_project]]
set src_dir  $proj_dir/axil_regs.srcs/sources_1/new
set sim_dir  $proj_dir/axil_regs.srcs/sim_1/new

proc add_if_new {fileset files} {
    foreach f $files {
        set f [file normalize $f]
        if {[llength [get_files -quiet $f]] == 0} {
            add_files -fileset $fileset $f
            puts "added to $fileset: $f"
        } else {
            puts "already in project: $f"
        }
    }
}

add_if_new sources_1 [glob -nocomplain $src_dir/*.v]
add_if_new sim_1     [glob -nocomplain $sim_dir/*.v]

set_property top $design_top [get_filesets sources_1]
set_property top $sim_top    [get_filesets sim_1]

# run the simulation until the testbench calls $finish (default would stop at 1 us)
set_property -name {xsim.simulate.runtime} -value {-all} -objects [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
puts "done: design top = $design_top, sim top = $sim_top"
