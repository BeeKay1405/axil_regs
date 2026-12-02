#!/usr/bin/env python3
"""
axil_bridge.py - talk to the AXI4-Lite master on the Basys-3 from Python.

Setup (once):   pip install pyserial
Find the port:  Device Manager -> Ports (COM & LPT) -> "USB Serial Port (COMx)"
                (it is the same micro-USB cable that programs the board)

In a script / Jupyter notebook:
    from axil_bridge import AxilBridge
    b = AxilBridge("COM5")
    b.write(0x10, 0xDEADBEEF)                 # AXI write, AW and W together
    b.write(0x10, 0xEEEEEEEE, strb=0b0101, order="W_FIRST")
    b.read(0x10)                              # -> Result(data=0xDE EE ..., resp='OKAY')
    b.dump()                                  # all 8 registers
    b.selftest()                              # the built-in 31-command test

Interactive prompt:   python axil_bridge.py COM5

Wire protocol (see cmd_bridge.v):
    PC -> FPGA, 11 bytes:  A5, ctrl, strb, addr[4, big-endian], data[4, big-endian]
        ctrl: bit0 = write, bits[2:1] = order (0 together, 1 AW first, 2 W first),
              bit6 = status request, bit7 = start self-test
    FPGA -> PC, 6 bytes:   5A, resp-or-status, data[4, big-endian]
"""
import sys
import time
from collections import namedtuple

try:
    import serial
except ImportError:  # pragma: no cover
    serial = None

Result = namedtuple("Result", "data resp ok")
Status = namedtuple("Status", "passed failed busy done step err_count")

RESP_NAMES = {0: "OKAY", 1: "EXOKAY", 2: "SLVERR", 3: "REJECTED (self-test running)"}
ORDERS = {"TOGETHER": 0, "AW_FIRST": 1, "W_FIRST": 2}

REG_NAMES = ["A[0]", "A[1]", "A[2]", "A[3]", "B[0]", "B[1]", "B[2]", "B[3]"]


class BridgeError(Exception):
    pass


class AxilBridge:
    def __init__(self, port, baud=115200, timeout=1.0, serial_obj=None):
        """serial_obj lets the tests pass in a fake port."""
        if serial_obj is not None:
            self.ser = serial_obj
        else:
            if serial is None:
                raise BridgeError("pyserial is missing: pip install pyserial")
            self.ser = serial.Serial(port, baud, timeout=timeout)
        self.log = []                       # (op, addr, data, strb, order, result) for the demo
        self.verbose = True
        self.model = None                   # Python's own copy of the 8 registers (see sync/verify)
        self._flush()

    # ----------------------------------------------------------------- low level
    def _flush(self):
        self.ser.reset_input_buffer()

    def _packet(self, ctrl, strb, addr, data):
        return (bytes([0xA5, ctrl & 0xFF, strb & 0x0F])
                + (addr & 0xFFFFFFFF).to_bytes(4, "big")
                + (data & 0xFFFFFFFF).to_bytes(4, "big"))

    def _xfer(self, ctrl, strb=0, addr=0, data=0):
        self._flush()
        self.ser.write(self._packet(ctrl, strb, addr, data))
        self.ser.flush()
        reply = self.ser.read(6)
        if len(reply) != 6 or reply[0] != 0x5A:
            self._flush()
            raise BridgeError(
                "no valid reply from the board (got %r). Is the bitstream with the "
                "bridge programmed, and is this the right COM port?" % (reply,))
        return reply[1], int.from_bytes(reply[2:6], "big")

    # ----------------------------------------------------------------- commands
    def write(self, addr, data, strb=0xF, order="TOGETHER"):
        """One AXI4-Lite write. order = TOGETHER | AW_FIRST | W_FIRST."""
        o = ORDERS[order.upper()] if isinstance(order, str) else int(order)
        t0 = time.perf_counter()
        b1, _ = self._xfer(0x01 | (o << 1), strb, addr, data)
        res = Result(None, b1 & 3, (b1 & 3) == 0)
        if res.ok and self.model is not None:       # keep the scoreboard in step with the board
            t = self.model[(addr >> 2) & 7]
            for j in range(4):
                if (strb >> j) & 1:
                    t = (t & ~(0xFF << (8 * j))) | (data & (0xFF << (8 * j)))
            self.model[(addr >> 2) & 7] = t & 0xFFFFFFFF
        self.log.append(("write", addr, data, strb, o, res))
        if self.verbose:
            print("write 0x%08X <- 0x%08X  strb=%s order=%s  -> %s" % (
                addr, data & 0xFFFFFFFF, format(strb & 0xF, "04b"), order if isinstance(order, str) else o,
                RESP_NAMES[res.resp]))
        return res

    def read(self, addr):
        """One AXI4-Lite read. Returns Result(data, resp, ok)."""
        b1, data = self._xfer(0x00, 0, addr, 0)
        res = Result(data, b1 & 3, (b1 & 3) == 0)
        self.log.append(("read", addr, data, 0, 0, res))
        if self.verbose:
            print("read  0x%08X -> 0x%08X  %s" % (addr, data, RESP_NAMES[res.resp]))
        return res

    def status(self):
        """Self-test status: Status(passed, failed, busy, done, step, err_count)."""
        b1, data = self._xfer(0x40)
        return Status(bool(b1 & 0x80), bool(b1 & 0x40), bool(b1 & 0x20), bool(b1 & 0x10),
                      b1 & 7, data & 0xFF)

    def selftest(self, timeout=2.0):
        """Start the built-in 31-command test and wait for it to finish."""
        self._xfer(0x80)
        t0 = time.time()
        while time.time() - t0 < timeout:
            st = self.status()
            if st.done and not st.busy:
                if self.model is not None and st.passed:
                    # what the 31 commands leave in the registers (independent of the board)
                    self.model = [0x11223344, 0x55667788, 0x99AABBCC, 0xDDEEFF00,
                                  0x11EE33EE, 0x55667788, 0x99AABBCC, 0x1C1C1C1C]
                if self.verbose:
                    print("self-test: %s  (err_count=%d, step=%d)" % (
                        "PASS" if st.passed and not st.failed else "FAIL", st.err_count, st.step))
                return st
            time.sleep(0.01)
        raise BridgeError("self-test did not finish within %.1f s" % timeout)

    def dump(self):
        """Read all 8 registers (A[0..3] at 0x00-0x0C, B[0..3] at 0x10-0x1C)."""
        vals = []
        was = self.verbose
        self.verbose = False
        try:
            for i in range(8):
                vals.append(self.read(i * 4).data)
        finally:
            self.verbose = was
        for i, v in enumerate(vals):
            print("%s  0x%02X : 0x%08X" % (REG_NAMES[i], i * 4, v))
        return vals

    def sync(self):
        """Copy the board's 8 registers into the Python scoreboard."""
        was = self.verbose
        self.verbose = False
        try:
            self.model = [self.read(i * 4).data for i in range(8)]
        finally:
            self.verbose = was
        return list(self.model)

    def verify(self, show=True):
        """Read all 8 registers and compare with what Python expects.
        The expectation comes from the writes Python made since sync(); a bad
        address (SLVERR) never changes it. Returns the list of mismatching indexes."""
        if self.model is None:
            raise BridgeError("call sync() first so Python knows the starting values")
        was = self.verbose
        self.verbose = False
        try:
            actual = [self.read(i * 4).data for i in range(8)]
        finally:
            self.verbose = was
        bad = [i for i in range(8) if actual[i] != self.model[i]]
        if show:
            for i in range(8):
                print("%s  expected 0x%08X  board 0x%08X  %s" % (
                    REG_NAMES[i], self.model[i], actual[i], "ok" if i not in bad else "MISMATCH"))
            print("scoreboard: %s" % ("all 8 registers match" if not bad else "%d mismatch(es)" % len(bad)))
        return bad

    def close(self):
        self.ser.close()


# ------------------------------------------------------------------ interactive
HELP = """commands (numbers may be hex like 0x10):
  w ADDR DATA [STRB] [ORDER]   write; STRB e.g. 0b0101 or 5; ORDER = together | aw | w
  r ADDR                       read
  dump                         show all 8 registers
  test                         run the built-in self-test
  status                       self-test status
  help, quit
"""


def _num(s):
    return int(s, 0)


def repl(port, bridge=None):
    """Interactive prompt. Pass an existing bridge to reuse its open COM port
    (a second program cannot open the same port while the first one has it)."""
    b = bridge if bridge is not None else AxilBridge(port)
    print(HELP)
    omap = {"together": "TOGETHER", "aw": "AW_FIRST", "w": "W_FIRST"}
    while True:
        try:
            line = input("axil> ").strip().split()
        except (EOFError, KeyboardInterrupt):
            break
        if not line:
            continue
        cmd, args = line[0].lower(), line[1:]
        try:
            if cmd in ("q", "quit", "exit"):
                break
            elif cmd in ("h", "help", "?"):
                print(HELP)
            elif cmd in ("w", "write"):
                strb = _num(args[2]) if len(args) > 2 else 0xF
                order = omap[args[3].lower()] if len(args) > 3 else "TOGETHER"
                b.write(_num(args[0]), _num(args[1]), strb, order)
            elif cmd in ("r", "read"):
                b.read(_num(args[0]))
            elif cmd == "dump":
                b.dump()
            elif cmd in ("test", "selftest"):
                b.selftest()
            elif cmd == "status":
                print(b.status())
            else:
                print("unknown command, type help")
        except (IndexError, ValueError, KeyError):
            print("bad arguments, type help")
        except BridgeError as e:
            print("error:", e)
    if bridge is None:
        b.close()


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    repl(sys.argv[1])
