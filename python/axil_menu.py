#!/usr/bin/env python3
"""
axil_menu.py - simple number-menu for the AXI4-Lite design on the Basys-3.

    python axil_menu.py          # lists the serial ports and lets you pick one
    python axil_menu.py COM5     # or give the port directly

Type the number of an option and press Enter. Numbers can be hex (0xBEEF) or
decimal. Press Enter on an empty line to take the [default] shown in brackets.

Registers are picked by number 0-7:  0-3 = A[0..3] (addr 0x00-0x0C),
                                     4-7 = B[0..3] (addr 0x10-0x1C)

Board LEDs show the real register contents (read straight from the slave, not
from Python):  SW2..SW0 = register,  SW3 = 0 bits 15..0 / 1 bits 31..16,
SW15 = 1 shows the self-test status instead.
"""
import sys

from axil_bridge import AxilBridge, BridgeError, REG_NAMES

ORDER_NAMES = ["TOGETHER", "AW_FIRST", "W_FIRST"]

MENU = """
==================== AXI4-Lite menu ====================
  1  Write a register
  2  Read a register
  3  Show all 8 registers
  4  Write with byte strobes (change only some bytes)
  5  Write with a chosen AW / W order
  6  Bad address test (expect SLVERR, nothing changes)
  7  Run the built-in self-test
  8  Check the board against Python's own copy (scoreboard)
  9  LED guide (which switches show what)
  0  Quit
========================================================"""

LED_GUIDE = """
LED view (the 16 LEDs show REAL values from the slave's registers):
  SW15 = 0 : register view
      SW2..SW0 = register   000-011 = A[0..3]    100-111 = B[0..3]
      SW3      = 0 -> bits 15..0 on LD15..LD0
                 1 -> bits 31..16 on LD15..LD0     (LD15 = leftmost = top bit)
  SW15 = 1 : status view
      LD15 pass, LD14 fail, LD13 busy, LD12 test_done,
      LD10..LD8 step, LD7..LD0 err_count
Example: B[0] = 0xDEADBEEF -> SW = 0100 shows BEEF = 1011 1110 1110 1111,
                              SW = 1100 shows DEAD = 1101 1110 1010 1101.
"""


def ask(prompt, default=None):
    """Ask for a number; Enter takes the default; bad text asks again."""
    while True:
        shown = prompt + (" [%s]" % default if default is not None else "") + ": "
        text = input(shown).strip()
        if text == "":
            if default is not None:
                return default if isinstance(default, int) else int(str(default), 0)
            continue
        try:
            return int(text, 0)
        except ValueError:
            print("  not a number, try again (e.g. 255 or 0xFF or 0b1010)")


def ask_reg(prompt="Register 0-7"):
    while True:
        n = ask(prompt)
        if 0 <= n <= 7:
            return n
        print("  pick 0-7  (0-3 = A, 4-7 = B)")


def ask_data(prompt="Data (hex like 0xDEADBEEF)"):
    while True:
        v = ask(prompt)
        if 0 <= v <= 0xFFFFFFFF:
            return v
        print("  must fit in 32 bits (0 to 0xFFFFFFFF)")


def show_regs(b):
    print()
    for i, v in enumerate(b.sync()):
        print("  %d  %s  0x%02X : 0x%08X   %s" % (
            i, REG_NAMES[i], i * 4, v, format(v, "032b")))


def pick_port():
    try:
        from serial.tools import list_ports
        ports = list(list_ports.comports())
    except Exception:
        ports = []
    if not ports:
        return input("No ports found automatically. Type the port (e.g. COM5): ").strip()
    print("Serial ports:")
    for i, p in enumerate(ports):
        print("  %d  %s  (%s)" % (i + 1, p.device, p.description))
    n = ask("Pick the Basys-3 port (look for 'USB Serial Port')", 1)
    return ports[min(max(n, 1), len(ports)) - 1].device


def run(b):
    b.sync()  # copy the board's registers into Python's scoreboard
    print(LED_GUIDE)
    while True:
        print(MENU)
        try:
            choice = input("Option: ").strip()
        except (EOFError, KeyboardInterrupt):
            print()
            break
        try:
            if choice == "1":
                r = ask_reg()
                b.write(r * 4, ask_data())
            elif choice == "2":
                r = ask_reg()
                res = b.read(r * 4)
                print("  = %s   (binary %s)" % ("0x%08X" % res.data, format(res.data, "032b")))
            elif choice == "3":
                show_regs(b)
            elif choice == "4":
                r = ask_reg()
                d = ask_data()
                s = ask("Strobe, one bit per byte, byte0 = lowest (e.g. 0b0101)", 0b0101)
                b.write(r * 4, d, strb=s & 0xF)
                print("  now: 0x%08X" % b.read(r * 4).data)
            elif choice == "5":
                r = ask_reg()
                d = ask_data()
                print("  order: 0 together, 1 address first, 2 data first")
                o = ask("Order", 0)
                b.write(r * 4, d, order=ORDER_NAMES[o % 3])
            elif choice == "6":
                addr = ask("Bad address (0x20 = outside, 0x12 = not word aligned)", 0x20)
                b.write(addr, 0x12345678)
                b.read(addr)
                print("  (registers are unchanged: option 8 will still match)")
            elif choice == "7":
                st = b.selftest()
                b.sync()
                print("  registers now hold what the test left behind (option 3)")
            elif choice == "8":
                b.verify()
            elif choice == "9":
                print(LED_GUIDE)
            elif choice == "0":
                break
            else:
                print("  pick a number from the menu")
        except BridgeError as e:
            print("  error:", e)


def main():
    port = sys.argv[1] if len(sys.argv) > 1 else pick_port()
    try:
        b = AxilBridge(port)
    except Exception as e:  # port busy / wrong name / pyserial missing
        print("could not open %s: %s" % (port, e))
        print("(close the GUI/other scripts first; only one program can hold the port)")
        sys.exit(1)
    print("connected to", port)
    try:
        run(b)
    finally:
        b.close()


if __name__ == "__main__":
    main()
