#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
"""把 LINE 的系統匣圖示換成桌面原生的：單色圖示、由桌面繪製的選單。

用 StatusNotifierItem 和 com.canonical.dbusmenu 這兩個 D-Bus 介面，GNOME（AppIndicator 擴充）和 KDE 都支援。
hide-shadow.py 會在背景執行緒啟動它，LINE 結束時一起結束。桌面不支援時什麼都不做，LINE 繼續用 Wine 的圖示。
和 LINE 之間透過 LINE_TRAY_DIR 裡的檔案溝通，另一端在 psapi/psapi.c。
只靠 ctypes 呼叫 GIO（桌面環境一定有），不需要額外的 Python 套件。
"""
import ctypes
import os
import threading
import time

WATCHER = "org.kde.StatusNotifierWatcher"
ITEM_PATH, MENU_PATH = "/StatusNotifierItem", "/MenuBar"
ITEM, MENU = "org.kde.StatusNotifierItem", "com.canonical.dbusmenu"
XML = """<node>
<interface name="org.kde.StatusNotifierItem">
 <property name="Category" type="s" access="read"/><property name="Id" type="s" access="read"/>
 <property name="Title" type="s" access="read"/><property name="Status" type="s" access="read"/>
 <property name="IconName" type="s" access="read"/><property name="IconThemePath" type="s" access="read"/>
 <property name="Menu" type="o" access="read"/><property name="ItemIsMenu" type="b" access="read"/>
 <property name="ToolTip" type="(sa(iiay)ss)" access="read"/>
 <method name="Activate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
 <method name="SecondaryActivate"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
 <method name="ContextMenu"><arg type="i" direction="in"/><arg type="i" direction="in"/></method>
 <method name="Scroll"><arg type="i" direction="in"/><arg type="s" direction="in"/></method>
 <signal name="NewIcon"/><signal name="NewStatus"><arg type="s"/></signal><signal name="NewToolTip"/>
</interface>
<interface name="com.canonical.dbusmenu">
 <property name="Version" type="u" access="read"/><property name="Status" type="s" access="read"/>
 <property name="TextDirection" type="s" access="read"/><property name="IconThemePath" type="as" access="read"/>
 <method name="GetLayout"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="as" direction="in"/>
  <arg type="u" direction="out"/><arg type="(ia{sv}av)" direction="out"/></method>
 <method name="GetGroupProperties"><arg type="ai" direction="in"/><arg type="as" direction="in"/><arg type="a(ia{sv})" direction="out"/></method>
 <method name="GetProperty"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method>
 <method name="Event"><arg type="i" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/><arg type="u" direction="in"/></method>
 <method name="EventGroup"><arg type="a(isvu)" direction="in"/><arg type="ai" direction="out"/></method>
 <method name="AboutToShow"><arg type="i" direction="in"/><arg type="b" direction="out"/></method>
 <method name="AboutToShowGroup"><arg type="ai" direction="in"/><arg type="ai" direction="out"/><arg type="ai" direction="out"/></method>
 <signal name="LayoutUpdated"><arg type="u"/><arg type="i"/></signal>
</interface>
</node>"""

# 編號 → (給 psapi.dll 的指令, 中文, 英文, 日文)；文字和 LINE 自己的選單一致。None 是分隔線
ITEMS = {
    1: ("show", "開啟 LINE", "Open LINE", "LINE を開く"),
    2: None,
    3: ("friends", "好友名單", "Friends", "友だちリスト"),
    4: ("settings", "設定", "Settings", "設定"),
    5: ("keep", "Keep筆記", "Keep Memo", "Keepメモ"),
    6: ("about", "關於LINE", "About LINE", "LINEについて"),
    7: ("update", "確認有無最新版本", "Check for updates", "最新バージョンを確認"),
    8: None,
    9: ("logout", "登出", "Log out", "ログアウト"),
    10: ("quit", "結束應用程式", "Quit", "終了"),
    11: ("login", "登入", "Log in", "ログイン"),
}
SIGNED_IN = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
SIGNED_OUT = [1, 2, 11, 4, 6, 7, 8, 10]
ICONS = {"normal": "line-wine-symbolic", "unread": "line-wine-unread-symbolic", "offline": "line-wine-offline-symbolic"}

P, S, I, U = ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int, ctypes.c_uint
METHOD = ctypes.CFUNCTYPE(None, P, S, S, S, S, P, P, P)
GET = ctypes.CFUNCTYPE(P, P, S, S, S, S, P, P)
SOURCE = ctypes.CFUNCTYPE(I, P)
APPEARED = ctypes.CFUNCTYPE(None, P, S, S, P)
VANISHED = ctypes.CFUNCTYPE(None, P, S, P)
READY = ctypes.CFUNCTYPE(None, P, P, P)


class VTable(ctypes.Structure):
    _fields_ = [("method", METHOD), ("get", GET), ("set", P), ("padding", P * 8)]


def _load():
    lib = ctypes.CDLL("libgio-2.0.so.0")   # 會一併載入 glib 和 gobject
    for name, result, args in (
            ("g_bus_get_sync", P, [I, P, P]), ("g_dbus_connection_set_exit_on_close", None, [P, I]),
            ("g_dbus_node_info_new_for_xml", P, [S, P]), ("g_dbus_node_info_lookup_interface", P, [P, S]),
            ("g_dbus_connection_register_object", U, [P, S, P, P, P, P, P]),
            ("g_dbus_connection_emit_signal", I, [P, S, S, S, S, P, P]),
            ("g_dbus_connection_call", None, [P, S, S, S, S, P, P, I, I, P, P, P]),
            ("g_dbus_connection_call_finish", P, [P, P, P]),
            ("g_dbus_method_invocation_return_value", None, [P, P]),
            ("g_bus_watch_name_on_connection", U, [P, S, I, P, P, P, P]),
            ("g_variant_parse", P, [P, S, P, P, P]), ("g_variant_get_child_value", P, [P, ctypes.c_size_t]),
            ("g_variant_n_children", ctypes.c_size_t, [P]), ("g_variant_get_int32", ctypes.c_int32, [P]),
            ("g_variant_get_string", S, [P, P]), ("g_variant_unref", None, [P]), ("g_variant_ref_sink", P, [P]),
            ("g_timeout_add", U, [U, P, P]), ("g_main_loop_new", P, [P, I]), ("g_main_loop_run", None, [P])):
        function = getattr(lib, name)
        function.restype, function.argtypes = result, args
    return lib


def _text(value):
    return "'" + value.replace("\\", "\\\\").replace("'", "\\'") + "'"


class Tray:
    def __init__(self, folder, language, activate=None):
        self.folder, self.activate = folder, activate
        self.column = {"zh": 1, "ja": 3}.get(language[:2], 2)
        self.state, self.seen, self.revision = "offline", None, 1
        self.shown = False   # 桌面接受過我們的圖示。鎖定螢幕時系統匣會暫時消失，這時不換回 Wine 的圖示
        self.lib = self.bus = self.loop = None
        self.running, self.active = True, False   # LINE 有沒有在執行（啟動 LINE 的同時才會執行本程式）；圖示現在是不是顯示中

    # --- 資料 ---
    def variant(self, text):
        return self.lib.g_variant_parse(None, text.encode(), None, None, None)

    def properties(self, item):
        if item == 0:
            return "{'children-display': <'submenu'>}"
        entry = ITEMS.get(item)
        return "{'type': <'separator'>}" if entry is None else "{'label': <%s>}" % _text(entry[self.column])

    def layout(self):
        order = SIGNED_OUT if self.state == "offline" else SIGNED_IN
        children = ", ".join("<(%d, @a{sv} %s, @av [])>" % (i, self.properties(i)) for i in order)
        return "(uint32 %d, (0, @a{sv} %s, [%s]))" % (self.revision, self.properties(0), children)

    # --- D-Bus 回呼 ---
    def get_property(self, _bus, _sender, _path, interface, name, _error, _data):
        name = name.decode()
        if interface.decode() == MENU:
            value = {"Version": "uint32 3", "Status": "'normal'", "TextDirection": "'ltr'"}.get(name, "@as []")
        else:
            value = {"Category": "'Communications'", "Id": "'line-for-linux'", "Title": "'LINE'", "Status": "'Active'" if self.active else "'Passive'",
                     "IconName": _text(ICONS[self.state]), "Menu": "objectpath '%s'" % MENU_PATH, "ItemIsMenu": "false",
                     "ToolTip": "('', @a(iiay) [], 'LINE', '')"}.get(name, "''")
        return self.variant(value)

    def method(self, _bus, _sender, _path, _interface, name, args, invocation, _data):
        name, reply = name.decode(), None
        try:
            if name in ("Activate", "SecondaryActivate"):
                self.command("show")
            elif name == "GetLayout":
                reply = self.layout()
            elif name == "GetGroupProperties":
                ids = self.integers(args) or [0] + list(ITEMS)
                reply = "([%s],)" % ", ".join("(%d, @a{sv} %s)" % (i, self.properties(i)) for i in ids if i == 0 or i in ITEMS)
                if reply == "([],)":
                    reply = "(@a(ia{sv}) [],)"
            elif name == "GetProperty":
                reply = "(<''>,)"
            elif name == "Event":
                self.event(args)
            elif name == "EventGroup":
                group = self.lib.g_variant_get_child_value(args, 0)
                for n in range(self.lib.g_variant_n_children(group)):
                    event = self.lib.g_variant_get_child_value(group, n)
                    self.event(event)
                    self.lib.g_variant_unref(event)
                self.lib.g_variant_unref(group)
                reply = "(@ai [],)"
            elif name == "AboutToShow":
                reply = "(false,)"
            elif name == "AboutToShowGroup":
                reply = "(@ai [], @ai [])"
        finally:
            self.lib.g_dbus_method_invocation_return_value(invocation, self.variant(reply) if reply else None)

    def integers(self, args):
        array = self.lib.g_variant_get_child_value(args, 0)
        result = []
        for n in range(self.lib.g_variant_n_children(array)):
            child = self.lib.g_variant_get_child_value(array, n)
            result.append(self.lib.g_variant_get_int32(child))
            self.lib.g_variant_unref(child)
        self.lib.g_variant_unref(array)
        return result

    def event(self, args):
        item, kind = self.lib.g_variant_get_child_value(args, 0), self.lib.g_variant_get_child_value(args, 1)
        if self.lib.g_variant_get_string(kind, None) == b"clicked" and ITEMS.get(self.lib.g_variant_get_int32(item)):
            self.command(ITEMS[self.lib.g_variant_get_int32(item)][0])
        self.lib.g_variant_unref(item)
        self.lib.g_variant_unref(kind)

    # --- 和 LINE 溝通 ---
    def command(self, name):
        temporary = os.path.join(self.folder, "command.new")
        with open(temporary, "w", encoding="ascii") as fp:
            fp.write(name)
        os.replace(temporary, os.path.join(self.folder, "command"))
        if self.activate and name not in ("quit", "logout"):
            threading.Thread(target=self.activate, daemon=True).start()

    def signal(self, path, interface, name, args=None):
        self.lib.g_dbus_connection_emit_signal(self.bus, None, path.encode(), interface.encode(), name.encode(),
                                               self.variant(args) if args else None, None)

    def tick(self, _data):
        """每秒一次：告訴 LINE 我們還在，並看 LINE 的狀態有沒有變。"""
        try:
            if self.shown:
                with open(os.path.join(self.folder, "alive"), "w", encoding="ascii"):
                    pass
            path = os.path.join(self.folder, "state")
            changed = os.stat(path).st_mtime_ns
            if changed != self.seen:
                with open(path, encoding="ascii") as fp:
                    state = fp.read().strip()
                if state in ICONS:
                    self.seen = changed
                    if state != self.state:
                        menu_changed = "offline" in (state, self.state)
                        self.state = state
                        self.signal(ITEM_PATH, ITEM, "NewIcon")
                        if menu_changed:
                            self.revision += 1
                            self.signal(MENU_PATH, MENU, "LayoutUpdated", "(uint32 %d, 0)" % self.revision)
        except OSError:
            pass
        if self.running != self.active:
            self.active = self.running
            self.signal(ITEM_PATH, ITEM, "NewStatus", "('Active',)" if self.active else "('Passive',)")
        return 1

    def registered(self, bus, result, _data):
        reply = self.lib.g_dbus_connection_call_finish(bus, result, None)
        if reply:
            self.lib.g_variant_unref(reply)
            self.shown = True

    def watcher_appeared(self, bus, _name, _owner, _data):
        self.lib.g_dbus_connection_call(bus, WATCHER.encode(), b"/StatusNotifierWatcher", WATCHER.encode(),
                                        b"RegisterStatusNotifierItem", self.variant("(%s,)" % _text(ITEM_PATH)),
                                        None, 0, 5000, None, self.callbacks[4], None)

    # --- 執行 ---
    def run(self):
        os.makedirs(self.folder, mode=0o700, exist_ok=True)
        for name in ("alive", "state", "command"):
            try:
                os.unlink(os.path.join(self.folder, name))
            except OSError:
                pass
        self.lib = lib = _load()
        self.bus = lib.g_bus_get_sync(2, None, None)
        if not self.bus:
            return
        lib.g_dbus_connection_set_exit_on_close(self.bus, 0)
        # 回呼物件要留著參照，否則會被 Python 回收
        self.vtable = VTable(METHOD(self.method), GET(self.get_property), None)
        self.callbacks = [SOURCE(self.tick), APPEARED(self.watcher_appeared), VANISHED(lambda *_: None), None, READY(self.registered)]
        node = lib.g_dbus_node_info_new_for_xml(XML.encode(), None)
        for path, interface in ((ITEM_PATH, ITEM), (MENU_PATH, MENU)):
            info = lib.g_dbus_node_info_lookup_interface(node, interface.encode())
            if not lib.g_dbus_connection_register_object(self.bus, path.encode(), info, ctypes.byref(self.vtable), None, None, None):
                return
        lib.g_bus_watch_name_on_connection(self.bus, WATCHER.encode(), 0, self.callbacks[1], self.callbacks[2], None, None)
        lib.g_timeout_add(1000, self.callbacks[0], None)
        self.loop = lib.g_main_loop_new(None, 0)
        lib.g_main_loop_run(self.loop)

    def start(self):
        def guarded():
            try:
                self.run()
            except (OSError, AttributeError) as error:   # 沒有 GIO 或版本太舊：用 Wine 的圖示
                print(f"tray.py: {error}", flush=True)
        threading.Thread(target=guarded, daemon=True).start()


if __name__ == "__main__":   # 單獨測試用
    import sys
    tray = Tray(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "zh")
    tray.running = True
    tray.start()
    while True:
        time.sleep(1)
