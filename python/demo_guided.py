#!/usr/bin/env python3
"""
demo_guided.py - a talk-through demo of the AXI4-Lite design, one step at a time.

    python demo_guided.py COM5            # pauses before each step (press Enter)
    python demo_guided.py COM5 --fast     # no pauses (quick sanity check)

Each step prints what is about to happen, does it over the UART, and checks the
answer. Before the steps marked [ILA] you can arm the ILA (trigger: AWVALID = 1,
or ARVALID = 1 for reads) so the waveform of exactly that command is captured.
Watch the 16 LEDs (binary): SW2..SW0 = register (0-3 = A, 4-7 = B), SW3 = upper half.
"""
import sys
from axil_bridge import AxilBridge, repl

FAST = "--fast" in sys.argv
fails = 0


def pause(msg="press Enter to continue"):
    if not FAST:
        input("   >> " + msg + " ")


def step(title, why):
    print("\n" + "=" * 72)
    print(title)
    print("-" * 72)
    print(why)


def expect(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    got_s = "0x%08X" % got if isinstance(got, int) and not isinstance(got, bool) else got
    want_s = "0x%08X" % want if isinstance(want, int) and not isinstance(want, bool) else want
    print("   %-34s %s   %s" % (name, got_s, "OK" if ok else "<-- expected %s" % want_s))


def main():
    port = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not port:
        print(__doc__)
        sys.exit(1)
    b = AxilBridge(port[0])
    print("connected to", port[0])

    step("0. Start from a known state",
         "Reset the board with the VIO (rst_req 1 then 0) so all 8 registers are 0.\n"
         "Python copies the 8 registers into its own scoreboard; later we check the board against it.")
    pause("do the VIO reset now, then press Enter")
    b.sync()
    print("   registers:", ["0x%08X" % v for v in b.model])

    step("1. One write, one read  [ILA]",
         "Write 0xDEADBEEF to B[0] (address 0x10). The LEDs show it when SW = 0100 (BEEF) or 1100 (DEAD).\n"
         "On the ILA you will see AW and W accepted together, then BVALID/BREADY.")
    pause("arm the ILA on AWVALID = 1, then press Enter")
    r = b.write(0x10, 0xDEADBEEF)
    expect("write response is OKAY", r.resp, 0)
    pause("look at the LEDs, then press Enter")
    r = b.read(0x10)
    expect("read back B[0]", r.data, 0xDEADBEEF)

    step("2. The three AW / W orders  [ILA]",
         "Same data, three orders. The result is identical; the waveform differs:\n"
         "together = both on one clock edge, AW first = address one clock early, W first = data one clock early.\n"
         "The slave accepts all three because the two channels are independent.")
    for i, order in enumerate(["TOGETHER", "AW_FIRST", "W_FIRST"]):
        pause("arm the ILA again (AWVALID = 1) for the %s write, then press Enter" % order)
        b.write(0x04, 0xCAFE0001 + i, order=order)
        expect("A[1] after %s" % order, b.read(0x04).data, 0xCAFE0001 + i)

    step("3. Byte strobes (WSTRB)  [ILA]",
         "B[1] = 0x11223344, then write 0xEEEEEEEE with WSTRB = 0101: only bytes 2 and 0 change.\n"
         "Expected result 0x11EE33EE. WSTRB is visible on ILA probe5.")
    b.write(0x14, 0x11223344)
    pause("arm the ILA, then press Enter")
    b.write(0x14, 0xEEEEEEEE, strb=0b0101, order="W_FIRST")
    expect("B[1] after partial write", b.read(0x14).data, 0x11EE33EE)
    b.write(0x14, 0x000000AA, strb=0b0001)
    expect("B[1] after strobe 0001", b.read(0x14).data, 0x11EE33AA)

    step("4. Bad address -> SLVERR, nothing changes  [ILA]",
         "0x20 is the first address outside the 8 registers; 0x12 is not word-aligned.\n"
         "The slave still completes the handshakes but answers BRESP/RRESP = 2 (SLVERR),\n"
         "writes nothing and returns 0 on a read.")
    pause("arm the ILA, then press Enter")
    r = b.write(0x20, 0x12345678)
    expect("write 0x20 response (2 = SLVERR)", r.resp, 2)
    r = b.read(0x20)
    expect("read 0x20 response", r.resp, 2)
    expect("read 0x20 data", r.data, 0)
    r = b.write(0x12, 0x12345678)
    expect("write 0x12 (misaligned) response", r.resp, 2)
    expect("B[1] still unchanged", b.read(0x14).data, 0x11EE33AA)

    step("5. Scoreboard: do the board and Python agree?",
         "Python kept its own copy of every write. Now read all 8 registers from the board\n"
         "and compare. A bad write (SLVERR) must not appear in either.")
    bad = b.verify()
    expect("registers matching Python", 8 - len(bad), 8)

    step("6. Free choice",
         "Ask the audience for an address and a value, e.g.\n"
         "    axil> w 0x08 0xA5A5A5A5\n"
         "    axil> r 0x08\n"
         "Type quit to go on. Python keeps checking the scoreboard in the next steps.")
    if not FAST:
        repl(None, bridge=b)

    step("7. The built-in 31-command self-test  [ILA]",
         "The same sequencer used before the Python link existed: 6 steps, 77 handshakes,\n"
         "every read compared with a constant. About 1.7 microseconds on the board.\n"
         "Arm the ILA with a deeper window (e.g. trigger position 100 of 2048) to see the whole run.")
    pause("arm the ILA, then press Enter")
    st = b.selftest()
    expect("self-test passed", st.passed and not st.failed, True)
    expect("err_count", st.err_count, 0)
    bad = b.verify(show=False)
    expect("registers after self-test match", 8 - len(bad), 8)

    print("\n" + "=" * 72)
    print("demo finished: %s" % ("all checks passed" if fails == 0 else "%d check(s) FAILED" % fails))
    b.close()
    sys.exit(0 if fails == 0 else 1)


if __name__ == "__main__":
    main()
