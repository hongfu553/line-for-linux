#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
"""測試用的最小系統匣（只用 libX11）：接受圖示嵌入，結束時和 GNOME 鎖定螢幕一樣讓系統匣消失。
結束再重新執行，就等於鎖定後解鎖。"""
import ctypes
import signal
import sys


class ClientMessage(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("serial", ctypes.c_ulong), ("send_event", ctypes.c_int), ("display", ctypes.c_void_p),
                ("window", ctypes.c_ulong), ("message_type", ctypes.c_ulong), ("format", ctypes.c_int), ("data", ctypes.c_long * 5)]


class Event(ctypes.Union):
    _fields_ = [("type", ctypes.c_int), ("client", ClientMessage), ("pad", ctypes.c_long * 24)]


x = ctypes.CDLL("libX11.so.6")
W, P = ctypes.c_ulong, ctypes.c_void_p
x.XOpenDisplay.restype = P
for name, args, result in (
        ("XDefaultRootWindow", [P], W), ("XInternAtom", [P, ctypes.c_char_p, ctypes.c_int], W),
        ("XCreateSimpleWindow", [P, W] + [ctypes.c_int] * 5 + [W, W], W), ("XMapWindow", [P, W], ctypes.c_int),
        ("XMoveResizeWindow", [P, W] + [ctypes.c_int] * 4, ctypes.c_int), ("XSetSelectionOwner", [P, W, W, W], ctypes.c_int), ("XReparentWindow", [P, W, W, ctypes.c_int, ctypes.c_int], ctypes.c_int),
        ("XSendEvent", [P, W, ctypes.c_int, ctypes.c_long, P], ctypes.c_int), ("XNextEvent", [P, P], ctypes.c_int)):
    getattr(x, name).argtypes, getattr(x, name).restype = args, result
handler = ctypes.CFUNCTYPE(ctypes.c_int, P, P)(lambda d, e: 0)
x.XSetErrorHandler(handler)
signal.signal(signal.SIGTERM, signal.SIG_DFL)
d = x.XOpenDisplay(None) or sys.exit("no display")
d = P(d)
root = x.XDefaultRootWindow(d)
selection = x.XInternAtom(d, b"_NET_SYSTEM_TRAY_S0", 0)
opcode = x.XInternAtom(d, b"_NET_SYSTEM_TRAY_OPCODE", 0)
xembed = x.XInternAtom(d, b"_XEMBED", 0)
panel = x.XCreateSimpleWindow(d, root, 600, 0, 200, 24, 0, 0, 0x336699)
x.XMapWindow(d, panel)
x.XSetSelectionOwner(d, selection, panel, 0)
event = Event()
event.client = ClientMessage(33, 0, 1, d, root, x.XInternAtom(d, b"MANAGER", 0), 32, (ctypes.c_long * 5)(0, selection, panel, 0, 0))
x.XSendEvent(d, root, 0, 1 << 17, ctypes.byref(event))
while True:
    x.XNextEvent(d, ctypes.byref(event))
    if event.type == 33 and event.client.message_type == opcode and event.client.data[1] == 0:
        icon = event.client.data[2]
        x.XReparentWindow(d, icon, panel, 4, 4)
        x.XMoveResizeWindow(d, icon, 2, 2, 20, 20)
        x.XMapWindow(d, icon)
        note = Event()   # XEMBED_EMBEDDED_NOTIFY：告訴圖示它已經嵌入
        note.client = ClientMessage(33, 0, 1, d, icon, xembed, 32, (ctypes.c_long * 5)(0, 0, 0, panel, 0))
        x.XSendEvent(d, icon, 0, 0, ctypes.byref(note))
