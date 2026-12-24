#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
"""測試用：模擬桌面的 StatusNotifierWatcher（GNOME 的 AppIndicator 擴充、KDE）。
  fake-desktop.py serve 檔案          接受圖示註冊，把擁有者寫進檔案
  fake-desktop.py activate 檔案       雙擊圖示
  fake-desktop.py click 檔案 編號     點選單的某一項
  fake-desktop.py show 檔案           印出圖示狀態和選單
"""
import ctypes
import sys

sys.path.insert(0, "/usr/share/line-wine")
import tray  # noqa: E402

lib = tray._load()
P, S = ctypes.c_void_p, ctypes.c_char_p
for name, result, args in (
        ("g_bus_own_name_on_connection", ctypes.c_uint, [P, S, ctypes.c_int, P, P, P, P]),
        ("g_dbus_connection_call_sync", P, [P, S, S, S, S, P, P, ctypes.c_int, ctypes.c_int, P, P]),
        ("g_variant_print", S, [P, ctypes.c_int])):
    getattr(lib, name).restype, getattr(lib, name).argtypes = result, args
bus = lib.g_bus_get_sync(2, None, None) or sys.exit("no session bus")


def variant(text):
    return lib.g_variant_parse(None, text.encode(), None, None, None)


def call(path, interface, method, args):
    with open(sys.argv[2], encoding="ascii") as fp:
        owner = fp.read().strip()
    reply = lib.g_dbus_connection_call_sync(bus, owner.encode(), path.encode(), interface.encode(), method.encode(),
                                            variant(args), None, 0, 5000, None, None)
    if not reply:
        sys.exit(f"{method} failed")
    print(lib.g_variant_print(reply, 0).decode())


if sys.argv[1] == "serve":
    xml = ('<node><interface name="org.kde.StatusNotifierWatcher"><method name="RegisterStatusNotifierItem">'
           '<arg type="s" direction="in"/></method></interface></node>')

    def register(_bus, sender, _path, _interface, _method, _args, invocation, _data):
        with open(sys.argv[2], "w", encoding="ascii") as fp:
            fp.write(sender.decode())
        lib.g_dbus_method_invocation_return_value(invocation, None)
    table = tray.VTable(tray.METHOD(register), tray.GET(lambda *_: None), None)
    info = lib.g_dbus_node_info_lookup_interface(lib.g_dbus_node_info_new_for_xml(xml.encode(), None), tray.WATCHER.encode())
    lib.g_dbus_connection_register_object(bus, b"/StatusNotifierWatcher", info, ctypes.byref(table), None, None, None)
    lib.g_bus_own_name_on_connection(bus, tray.WATCHER.encode(), 0, None, None, None, None)
    lib.g_main_loop_run(lib.g_main_loop_new(None, 0))
elif sys.argv[1] == "activate":
    call(tray.ITEM_PATH, tray.ITEM, "Activate", "(0, 0)")
elif sys.argv[1] == "click":
    call(tray.MENU_PATH, tray.MENU, "Event", f"({int(sys.argv[3])}, 'clicked', <0>, uint32 0)")
else:
    call(tray.ITEM_PATH, "org.freedesktop.DBus.Properties", "GetAll", "('org.kde.StatusNotifierItem',)")
    call(tray.MENU_PATH, tray.MENU, "GetLayout", "(0, -1, @as [])")
