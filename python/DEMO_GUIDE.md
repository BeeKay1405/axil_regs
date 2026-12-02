# AXI4-Lite demo guide

Status when this was written: the new UART/Python path passed static checks and a Python model test, but it has **not been simulated in xsim or tried on the board yet**. Do the "First run" section before relying on it. The old version (VIO + ILA only) is saved in `C:\FPGA\backup_v1_working_before_python\` including its `top.bit`.

## What the audience sees

| Where | What |
|---|---|
| Laptop (Python window or GUI) | You type a write/read; the reply and the register contents appear |
| Board LEDs (16) | The real bits stored in the slave register chosen with the switches (binary), or the self-test status with SW15 = 1 |
| Vivado Hardware Manager, ILA | The AXI wires for the command you just sent |
| Vivado Hardware Manager, VIO | Self-test start/reset and pass/fail/err_count |

Switches: **SW2..SW0** choose the register (000-011 = A[0..3] at 0x00-0x0C, 100-111 = B[0..3] at 0x10-0x1C). **SW3** = 0 shows bits 15..0 on LD15..LD0, 1 shows bits 31..16 (LD15 = leftmost = top bit). Example: `0xDEADBEEF` in B[0] lights `1011 1110 1110 1111` (BEEF) with SW = 0100 and `1101 1110 1010 1101` (DEAD) with SW = 1100.
**SW15 = 1** switches the LEDs to the self-test status: LD15 pass, LD14 fail, LD13 busy, LD12 test_done, LD10..LD8 step, LD7..LD0 err_count.

Simplest way to drive it: `python axil_menu.py` (number menu, no commands to remember).

## First run (do this once, before the demo)

1. Vivado Tcl Console: `source C:/FPGA/axil_regs/scripts/add_sources.tcl`
2. Run the simulations: `run_sim.bat tb_bridge`, then `tb_slave`, `tb_master`, `tb_top`. All four must end with `ALL TESTS PASSED`.
3. Run Synthesis, open the synthesized design, `source C:/FPGA/axil_regs/scripts/set_pins.tcl`, Ctrl+S. **Compare the pin numbers with the Digilent Basys-3 master XDC** (switches, UART B18/A18, 16 LEDs).
4. Generate the bitstream, program the board (same micro-USB cable as before).
5. Device Manager -> Ports: note the `USB Serial Port (COMx)`.
6. `pip install pyserial`, then from `C:\FPGA\axil_regs\python`: `python test_axil_bridge.py` (checks the Python side) and `python axil_bridge.py COMx`.
7. At the prompt: `w 0x10 0xDEADBEEF`, `r 0x10`, `dump`, `test`. Set SW = 0100 and check the LEDs show `BEEF` (1011 1110 1110 1111).

## Running the demo

Pick one:

* **Guided script** (best for talking): `python demo_guided.py COMx` - 7 steps, pauses between them, checks every answer, ends with a scoreboard check. `--fast` skips pauses.
* **GUI**: `python axil_gui.py COMx` - 8 register boxes (a box flashes yellow when its value changes), address/data boxes, byte-strobe tick boxes, AW/W order buttons, self-test button, scoreboard button.
* **Prompt / notebook**: `python axil_bridge.py COMx` or `axil_demo.ipynb`.

Only one program can hold the COM port at a time. Close the GUI before starting a script.

## Arming the ILA for one command

1. Hardware Manager -> ILA dashboard. Load the `.ltx` probes file if the signal names are missing.
2. Trigger setup: add `AWVALID` (probe0 bit 9) with value `1` for writes, or `ARVALID` for reads. Trigger position 50 of 2048 shows a few samples before the command.
3. Press Run Trigger (or "Run trigger immediate" if you are not sure), then send the command from Python. The waveform appears within a second.
4. Useful radix settings: AWADDR, WDATA, RDATA = hex; BRESP, RRESP = unsigned (0 = OKAY, 2 = SLVERR); WSTRB = binary.

What a write looks like on the wire (same as the earlier ILA capture): `AWVALID` and `WVALID` rise on the same clock, `AWREADY`/`WREADY` are already 1 so both are accepted on that edge; two clocks later `BVALID` and `BREADY` are both 1 and `BRESP` = 0. A read: `ARVALID`/`ARREADY` on one edge, `RVALID`/`RREADY` on the next, `RDATA` carries the value.

## Demo flow that works well (about 5 minutes)

1. **Idea**: three blocks (sequencer/Python = who decides, master = protocol, slave = registers), joined only by the AXI wires.
2. **Write, read, display**: `w 0x10 0xDEADBEEF`; show the LEDs (the register itself, not a reply from Python).
3. **ILA**: arm, send one write, point at the handshake edge (VALID and READY both 1).
4. **Orders**: send `together`, `aw`, `w` writes with the ILA armed each time; same result, different waveform.
5. **Byte strobes**: write `0x11223344`, then `0xEEEEEEEE` with strobe `0101`; read gives `0x11EE33EE`.
6. **Error**: write to `0x20`; reply is SLVERR, the registers are unchanged, the ILA shows `BRESP = 2`.
7. **Scoreboard**: `Check scoreboard` / `verify()` compares all 8 registers with Python's own record.
8. **Self-test**: `test` runs the 31-command sequence in about 1.7 microseconds; LD0 lights.
9. Let the professor choose an address and value.

## If something goes wrong

| Symptom | Check |
|---|---|
| `no valid reply from the board` | Wrong COM port; old bitstream (programmed without the bridge); another program holds the port; board not programmed after power-up |
| Replies are wrong or garbled | Baud must be 115200, 8N1, no flow control (`axil_bridge.py` already does this); check uart_rx / uart_tx pins are not swapped (the pin names are from the FPGA's point of view) |
| LEDs dark or wrong | LED/switch pins (run `set_pins.tcl` after synthesis, then Ctrl+S); SW15 must be 0 for the register view |
| LEDs show a different value than Python read | Check SW2..SW0, SW3 and SW15 |
| Self-test never finishes | Press the VIO reset (`rst_req` 1 then 0) and retry; check `err_count` in the VIO |
| Old behaviour needed quickly | Program `C:\FPGA\backup_v1_working_before_python\top.bit` (the version that already worked) |

## Questions the professor may ask

* **Why does the master never wait for READY before raising VALID?** The AXI spec forbids a source waiting for READY; if both sides waited for each other the bus would deadlock. `tb_master` has a responder that withholds READY until it sees the other VALID, and the master passes it.
* **Why are AW and W separate?** They are independent channels so a master can send address and data at different times; the slave must handle any order. Step 1 and step 5 of the self-test and the order buttons show this.
* **What is WSTRB?** One bit per data byte; only strobed bytes are written. `0101` changes bytes 2 and 0 only.
* **How do you know the slave really stored it?** The LEDs read the slave's register bank through a separate read-only debug port, not through AXI.
* **What does SLVERR mean here?** The address is outside the 8 registers or not word-aligned; the slave still completes the handshake but writes nothing and answers 2.
* **Where is the CPU?** The Basys-3 (Artix-7) has none. The laptop plays that role through the UART bridge; on a Zynq board (PYNQ) the ARM CPU would drive an AXI4-Lite port directly in the same way.
* **What is verified?** Four self-checking testbenches in xsim (slave, master, whole chain, UART bridge), the self-test on the board, and the ILA capture.

## Files

`C:\FPGA\axil_regs\python\`: `axil_menu.py` (simple menu), `axil_bridge.py`, `demo_guided.py`, `axil_gui.py`, `axil_demo.ipynb`, `test_axil_bridge.py`, `DEMO_GUIDE.md`.
RTL in `axil_regs.srcs\sources_1\new`: `top.v`, `axil_core.v`, `cmd_bridge.v`, `uart_rx.v`, `uart_tx.v`, `axil_slave_regs.v` (changed: debug port), `axil_master.v`, `test_sequencer.v` (unchanged).
