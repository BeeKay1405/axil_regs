# set_pins.tcl  -  pin and clock constraints for the Basys-3
#
# Use AFTER synthesis, with the synthesized design open
# (Flow Navigator -> Synthesis -> Open Synthesized Design), in the Tcl Console:
#     source C:/FPGA/axil_regs/scripts/set_pins.tcl
# Then press Ctrl+S; when asked, create a new constraints file (e.g. pins.xdc)
# so the constraints are saved inside the project.
# (Doing the same by hand in the I/O Planner is equivalent.)
#
# If you already have a pins.xdc from the first version, the 3 old lines
# (clk, led[0], led[1]) are the same here; running this script again just
# re-applies them together with the new pins.
#
# Pins are from the Digilent Basys-3 master XDC. Double-check them against it.

# 100 MHz clock
set_property -dict {PACKAGE_PIN W5  IOSTANDARD LVCMOS33} [get_ports clk]

# LEDs: LD0 = pass, LD1 = fail
set_property -dict {PACKAGE_PIN U16 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN E19 IOSTANDARD LVCMOS33} [get_ports {led[1]}]

# Slide switches SW0..SW3: sw[2:0] = which register, sw[3] = upper/lower 16 bits
set_property -dict {PACKAGE_PIN V17 IOSTANDARD LVCMOS33} [get_ports {sw[0]}]
set_property -dict {PACKAGE_PIN V16 IOSTANDARD LVCMOS33} [get_ports {sw[1]}]
set_property -dict {PACKAGE_PIN W16 IOSTANDARD LVCMOS33} [get_ports {sw[2]}]
set_property -dict {PACKAGE_PIN W17 IOSTANDARD LVCMOS33} [get_ports {sw[3]}]

# USB-UART (same micro-USB cable that programs the board).
# Names are from the FPGA's point of view: uart_rx = data coming IN from the PC.
set_property -dict {PACKAGE_PIN B18 IOSTANDARD LVCMOS33} [get_ports uart_rx]
set_property -dict {PACKAGE_PIN A18 IOSTANDARD LVCMOS33} [get_ports uart_tx]

# 7-segment display: cathodes CA..CG = seg[0]..seg[6], DP, anodes AN0..AN3
set_property -dict {PACKAGE_PIN W7  IOSTANDARD LVCMOS33} [get_ports {seg[0]}]
set_property -dict {PACKAGE_PIN W6  IOSTANDARD LVCMOS33} [get_ports {seg[1]}]
set_property -dict {PACKAGE_PIN U8  IOSTANDARD LVCMOS33} [get_ports {seg[2]}]
set_property -dict {PACKAGE_PIN V8  IOSTANDARD LVCMOS33} [get_ports {seg[3]}]
set_property -dict {PACKAGE_PIN U5  IOSTANDARD LVCMOS33} [get_ports {seg[4]}]
set_property -dict {PACKAGE_PIN V5  IOSTANDARD LVCMOS33} [get_ports {seg[5]}]
set_property -dict {PACKAGE_PIN U7  IOSTANDARD LVCMOS33} [get_ports {seg[6]}]
set_property -dict {PACKAGE_PIN V7  IOSTANDARD LVCMOS33} [get_ports dp]
set_property -dict {PACKAGE_PIN U2  IOSTANDARD LVCMOS33} [get_ports {an[0]}]
set_property -dict {PACKAGE_PIN U4  IOSTANDARD LVCMOS33} [get_ports {an[1]}]
set_property -dict {PACKAGE_PIN V4  IOSTANDARD LVCMOS33} [get_ports {an[2]}]
set_property -dict {PACKAGE_PIN W4  IOSTANDARD LVCMOS33} [get_ports {an[3]}]

create_clock -period 10.000 -name sys_clk [get_ports clk]
