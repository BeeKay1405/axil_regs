#!/usr/bin/env python3
"""
axil_gui.py - a small window for the demo: the 8 registers, a write/read form
(address, data, byte strobes, AW/W order), a self-test button and a log.

    pip install pyserial
    python axil_gui.py            # type the COM port in the box and press Connect
    python axil_gui.py COM5       # connects straight away

Tkinter ships with the normal Python installer (and Anaconda).
"""
import sys
import tkinter as tk
from tkinter import ttk, messagebox

from axil_bridge import AxilBridge, BridgeError, REG_NAMES, RESP_NAMES

ORDER_CHOICES = [("together", "TOGETHER"), ("AW first", "AW_FIRST"), ("W first", "W_FIRST")]


def parse_num(text):
    """'0x10', '16', '0b0101' -> int. Raises ValueError on rubbish."""
    return int(text.strip(), 0)


class App:
    def __init__(self, root, port=""):
        self.root = root
        self.bridge = None
        self.last = [None] * 8                    # last values shown, to flash changes
        root.title("AXI4-Lite demo")

        top = ttk.Frame(root, padding=8)
        top.grid(row=0, column=0, sticky="ew")
        ttk.Label(top, text="COM port").grid(row=0, column=0)
        self.port_var = tk.StringVar(value=port)
        ttk.Entry(top, textvariable=self.port_var, width=8).grid(row=0, column=1, padx=4)
        ttk.Button(top, text="Connect", command=self.connect).grid(row=0, column=2)
        self.state_var = tk.StringVar(value="not connected")
        ttk.Label(top, textvariable=self.state_var).grid(row=0, column=3, padx=10)

        regs = ttk.LabelFrame(root, text="Slave registers (read back from the board)", padding=8)
        regs.grid(row=1, column=0, sticky="ew", padx=8, pady=4)
        self.reg_vars, self.reg_labels = [], []
        for i in range(8):
            r, c = i % 4, i // 4
            ttk.Label(regs, text="%s  0x%02X" % (REG_NAMES[i], i * 4)).grid(row=r, column=c * 2, sticky="e", padx=4)
            v = tk.StringVar(value="--------")
            lab = tk.Label(regs, textvariable=v, font=("Courier New", 14), width=10, relief="sunken", bg="white")
            lab.grid(row=r, column=c * 2 + 1, padx=4, pady=2)
            self.reg_vars.append(v)
            self.reg_labels.append(lab)
        ttk.Button(regs, text="Refresh", command=self.refresh).grid(row=4, column=0, columnspan=2, pady=4)

        cmd = ttk.LabelFrame(root, text="Send a command to the master", padding=8)
        cmd.grid(row=2, column=0, sticky="ew", padx=8, pady=4)
        ttk.Label(cmd, text="Address").grid(row=0, column=0, sticky="e")
        self.addr_var = tk.StringVar(value="0x10")
        ttk.Entry(cmd, textvariable=self.addr_var, width=12).grid(row=0, column=1, padx=4)
        ttk.Label(cmd, text="Data").grid(row=0, column=2, sticky="e")
        self.data_var = tk.StringVar(value="0xDEADBEEF")
        ttk.Entry(cmd, textvariable=self.data_var, width=14).grid(row=0, column=3, padx=4)

        ttk.Label(cmd, text="Byte strobes").grid(row=1, column=0, sticky="e")
        sb = ttk.Frame(cmd)
        sb.grid(row=1, column=1, columnspan=3, sticky="w")
        self.strb_vars = []
        for j in (3, 2, 1, 0):                    # shown as WSTRB[3] ... WSTRB[0]
            v = tk.IntVar(value=1)
            ttk.Checkbutton(sb, text="byte %d" % j, variable=v).pack(side="left", padx=3)
            self.strb_vars.append((j, v))

        ttk.Label(cmd, text="AW / W order").grid(row=2, column=0, sticky="e")
        ob = ttk.Frame(cmd)
        ob.grid(row=2, column=1, columnspan=3, sticky="w")
        self.order_var = tk.StringVar(value="TOGETHER")
        for label, val in ORDER_CHOICES:
            ttk.Radiobutton(ob, text=label, value=val, variable=self.order_var).pack(side="left", padx=3)

        bb = ttk.Frame(cmd)
        bb.grid(row=3, column=0, columnspan=4, pady=6)
        ttk.Button(bb, text="Write", command=self.do_write).pack(side="left", padx=4)
        ttk.Button(bb, text="Read", command=self.do_read).pack(side="left", padx=4)
        ttk.Button(bb, text="Run self-test", command=self.do_selftest).pack(side="left", padx=4)
        ttk.Button(bb, text="Check scoreboard", command=self.do_verify).pack(side="left", padx=4)

        logf = ttk.LabelFrame(root, text="Log", padding=4)
        logf.grid(row=3, column=0, sticky="nsew", padx=8, pady=4)
        self.log = tk.Text(logf, height=10, width=78, font=("Courier New", 9))
        self.log.pack(fill="both", expand=True)
        root.rowconfigure(3, weight=1)

        if port:
            self.connect()

    # ---------------------------------------------------------------- helpers
    def say(self, text):
        self.log.insert("end", text + "\n")
        self.log.see("end")

    def need_bridge(self):
        if self.bridge is None:
            messagebox.showinfo("Not connected", "Enter the COM port and press Connect first.")
            return False
        return True

    def strobe(self):
        return sum(1 << j for j, v in self.strb_vars if v.get())

    def show_regs(self, values):
        for i, val in enumerate(values):
            self.reg_vars[i].set("%08X" % val)
            changed = self.last[i] is not None and self.last[i] != val
            self.reg_labels[i].config(bg="#fff3a0" if changed else "white")
            self.last[i] = val

    # ---------------------------------------------------------------- actions
    def connect(self):
        try:
            if self.bridge is not None:
                self.bridge.close()
            self.bridge = AxilBridge(self.port_var.get().strip())
            self.bridge.verbose = False
            self.bridge.sync()
            self.state_var.set("connected to %s" % self.port_var.get().strip())
            self.last = [None] * 8
            self.refresh()
            self.say("connected; registers copied into the Python scoreboard")
        except Exception as e:  # serial errors, wrong port, no reply
            self.bridge = None
            self.state_var.set("not connected")
            messagebox.showerror("Connect failed", str(e))

    def refresh(self):
        if not self.need_bridge():
            return
        try:
            self.show_regs([self.bridge.read(i * 4).data for i in range(8)])
        except BridgeError as e:
            messagebox.showerror("No reply", str(e))

    def do_write(self):
        if not self.need_bridge():
            return
        try:
            addr, data = parse_num(self.addr_var.get()), parse_num(self.data_var.get())
        except ValueError:
            messagebox.showerror("Bad number", "Use numbers like 0x10 or 16.")
            return
        try:
            strb, order = self.strobe(), self.order_var.get()
            res = self.bridge.write(addr, data, strb, order)
            self.say("write 0x%08X <- 0x%08X  strb=%s  %s  -> %s" % (
                addr, data & 0xFFFFFFFF, format(strb, "04b"), order, RESP_NAMES[res.resp]))
            self.refresh()
        except BridgeError as e:
            messagebox.showerror("No reply", str(e))

    def do_read(self):
        if not self.need_bridge():
            return
        try:
            addr = parse_num(self.addr_var.get())
        except ValueError:
            messagebox.showerror("Bad number", "Use numbers like 0x10 or 16.")
            return
        try:
            res = self.bridge.read(addr)
            self.say("read  0x%08X -> 0x%08X  %s" % (addr, res.data, RESP_NAMES[res.resp]))
        except BridgeError as e:
            messagebox.showerror("No reply", str(e))

    def do_selftest(self):
        if not self.need_bridge():
            return
        try:
            st = self.bridge.selftest()
            self.say("self-test: %s  err_count=%d" % ("PASS" if st.passed and not st.failed else "FAIL", st.err_count))
            self.refresh()
        except BridgeError as e:
            messagebox.showerror("Self-test", str(e))

    def do_verify(self):
        if not self.need_bridge():
            return
        try:
            bad = self.bridge.verify(show=False)
            self.say("scoreboard: %s" % ("all 8 registers match what Python expects" if not bad
                                         else "MISMATCH in " + ", ".join(REG_NAMES[i] for i in bad)))
        except BridgeError as e:
            messagebox.showerror("Scoreboard", str(e))


def main():
    root = tk.Tk()
    App(root, sys.argv[1] if len(sys.argv) > 1 else "")
    root.mainloop()


if __name__ == "__main__":
    main()
