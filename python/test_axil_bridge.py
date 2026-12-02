"""
test_axil_bridge.py - checks the Python side without the board.

    python test_axil_bridge.py

A small Python model of the board (same packet format as cmd_bridge.v) stands in
for the serial port. This tests the packet building, reply parsing, scoreboard
and the GUI wiring - not the FPGA itself (that is tb_bridge.v and the real board).
"""
import sys
import types
from unittest import mock

from axil_bridge import AxilBridge, BridgeError


class FakeBoard:
    """Python model of cmd_bridge + slave."""

    def __init__(self):
        self.reg = [0] * 8
        self.out = b""
        self.done = False
        self.sent = []
        self.dead = False

    def reset_input_buffer(self):
        self.out = b""

    def flush(self):
        pass

    def close(self):
        pass

    def write(self, data):
        self.sent.append(bytes(data))
        assert len(data) == 11 and data[0] == 0xA5, data.hex()
        ctrl, strb = data[1], data[2]
        addr = int.from_bytes(data[3:7], "big")
        wd = int.from_bytes(data[7:11], "big")
        if self.dead:
            return
        if ctrl & 0x80:
            self.done = True
            self.reg = [0x11223344, 0x55667788, 0x99AABBCC, 0xDDEEFF00,
                        0x11EE33EE, 0x55667788, 0x99AABBCC, 0x1C1C1C1C]
            self.out = bytes([0x5A, 0]) + bytes(4)
            return
        if ctrl & 0x40:
            self.out = bytes([0x5A, (0x90 if self.done else 0) | 6]) + bytes(4)
            return
        ok = (addr >> 5) == 0 and (addr & 3) == 0
        i = (addr >> 2) & 7
        if ctrl & 1:
            if ok:
                v = self.reg[i]
                for j in range(4):
                    if (strb >> j) & 1:
                        v = (v & ~(0xFF << (8 * j))) | (wd & (0xFF << (8 * j)))
                self.reg[i] = v
            self.out = bytes([0x5A, 0 if ok else 2]) + bytes(4)
        else:
            self.out = bytes([0x5A, 0 if ok else 2]) + (self.reg[i] if ok else 0).to_bytes(4, "big")

    def read(self, n):
        r, self.out = self.out[:n], self.out[n:]
        return r


def test_bridge():
    fb = FakeBoard()
    b = AxilBridge(None, serial_obj=fb)
    b.verbose = False
    b.sync()
    assert b.write(0x10, 0x11223344).ok
    assert fb.sent[-1].hex() == "a5010f0000001011223344", fb.sent[-1].hex()
    assert b.write(0x10, 0xEEEEEEEE, strb=0b0101, order="W_FIRST").ok
    assert fb.sent[-1][1] == 0x05 and fb.sent[-1][2] == 0x05
    assert b.write(0x14, 1, order="AW_FIRST").ok and fb.sent[-1][1] == 0x03
    r = b.read(0x10)
    assert r.data == 0x11EE33EE and r.ok
    r = b.write(0x20, 1)
    assert r.resp == 2 and not r.ok
    r = b.read(0x20)
    assert r.resp == 2 and r.data == 0
    assert b.write(0x12, 1).resp == 2                      # misaligned
    assert b.write(0x80000000, 1).resp == 2
    assert b.verify(show=False) == []                      # bad writes did not reach the model
    fb.reg[3] ^= 1                                         # corrupt the "board"
    assert b.verify(show=False) == [3]                     # scoreboard notices
    fb.reg[3] ^= 1
    st = b.selftest()
    assert st.passed and not st.failed and st.step == 6 and st.err_count == 0
    assert b.verify(show=False) == []
    assert len(b.dump()) == 8
    fb.dead = True
    try:
        b.read(0)
        raise SystemExit("expected a BridgeError")
    except BridgeError:
        pass
    b2 = AxilBridge(None, serial_obj=FakeBoard())
    try:
        b2.verify()
        raise SystemExit("expected a BridgeError (no sync)")
    except BridgeError:
        pass
    print("bridge tests OK")


class FakeVar:
    def __init__(self, value=None):
        self.v = value

    def get(self):
        return self.v

    def set(self, v):
        self.v = v


def test_gui():
    tk = types.ModuleType("tkinter")
    tk.StringVar, tk.IntVar = FakeVar, FakeVar
    for name in ("Tk", "Label", "Text", "Frame"):
        setattr(tk, name, mock.MagicMock())
    tk.ttk = mock.MagicMock()
    tk.messagebox = mock.MagicMock()
    sys.modules["tkinter"] = tk
    sys.modules["tkinter.ttk"] = tk.ttk
    sys.modules["tkinter.messagebox"] = tk.messagebox
    import importlib
    import axil_gui
    importlib.reload(axil_gui)

    fb = FakeBoard()
    with mock.patch.object(axil_gui, "AxilBridge", lambda port: AxilBridge(port, serial_obj=fb)):
        app = axil_gui.App(mock.MagicMock(), "COM9")
        assert app.bridge is not None
        app.addr_var.set("0x10")
        app.data_var.set("0xDEADBEEF")
        app.do_write()
        assert fb.reg[4] == 0xDEADBEEF
        for j, v in app.strb_vars:                          # byte 3 and byte 1 off -> WSTRB = 0101
            v.set(0 if j in (3, 1) else 1)
        assert app.strobe() == 0b0101
        app.order_var.set("W_FIRST")
        app.data_var.set("0x11223344")
        app.do_write()
        last_write = [p for p in fb.sent if p[1] & 1][-1]
        assert last_write[1] == 0x05 and last_write[2] == 0x05    # write, W first (2<<1 | 1), strb 0101
        assert fb.reg[4] == 0xDE22BE44, hex(fb.reg[4])      # bytes 2 and 0 replaced
        app.do_read()
        app.do_selftest()
        app.do_verify()
        assert fb.reg[4] == 0x11EE33EE
        app.addr_var.set("zzz")
        app.do_read()                                       # bad number: shows an error box, no crash
        tk.messagebox.showerror.assert_called()
    print("gui wiring tests OK")


if __name__ == "__main__":
    test_bridge()
    test_gui()
    print("ALL PYTHON TESTS PASSED")
