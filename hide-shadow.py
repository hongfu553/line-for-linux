#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
"""隱藏 LINE (Wine) 在 X11/XWayland 下殘留的陰影視窗。

LINE 主視窗四周有 8 個 override-redirect 的細視窗（四邊＋四角），它們同時是「陰影」和「拖曳縮放的把手」。
在 GNOME/XWayland 下它們永遠疊在最上層，LINE 被別的視窗蓋住時就會殘留在別人上面（Wine Bug #43030）。
但也不能一律藏掉，否則 LINE 就無法從邊緣縮放。所以依焦點切換：
  • LINE 視窗是使用中視窗 → 顯示（可以縮放）
  • 切到其他程式           → unmap（不留殘影）

判斷一個視窗是 LINE 陰影的條件（全部成立）：
  • override-redirect（視窗管理員不管的視窗）且目前是顯示中
  • WM_CLASS 是 line.exe，或圖片檢視器 linemediaplayer.exe
  • 最短邊 <= 40px（陰影只是細邊條/角落）
  • 沒有視窗標題（真正的 LINE 視窗有標題）
  • 有 WM_TRANSIENT_FOR（指向真正的 LINE 視窗）

辨識陰影視窗的條件參考 github.com/maker181/LineMessenger_Wine 的 setup-line-native 腳本。
另外順便清理 LINE 下載檔案時留下的「檔名:Zone.Identifier」（見 Markers），
並讓 LINE 的「開機時自動啟動」在 Linux 上有作用（見 Autostart）。
只靠 ctypes 呼叫 libX11，不需要額外的 Python 套件。
用法：hide-shadow.py [--daemon]
  預設：LINE 行程消失約 60 秒後自動結束（給 line.sh 搭配啟動用）。
  --daemon：一直常駐。
"""
import argparse
import ctypes
import fcntl
import glob
import os
import select
import signal
import stat
import sys
import time

# X11 常數
SubstructureNotifyMask = 1 << 19
PropertyChangeMask = 1 << 22
IsUnmapped = 0
IsViewable = 2
DestroyNotify = 17
MapNotify = 19
ConfigureNotify = 22
PropertyNotify = 28
AnyPropertyType = 0

# 陰影視窗判定門檻
MAX_SHORT_EDGE = 40   # 最短邊超過這個就不是陰影（是真的視窗）
MIN_LONG_EDGE = 8     # 太小的忽略
# 會畫這種陰影的 LINE 程式：主程式、圖片與影片檢視器
LINE_CLASSES = {"line.exe", "linemediaplayer.exe"}


class XWindowAttributes(ctypes.Structure):
    _fields_ = [
        ("x", ctypes.c_int), ("y", ctypes.c_int),
        ("width", ctypes.c_int), ("height", ctypes.c_int),
        ("border_width", ctypes.c_int), ("depth", ctypes.c_int),
        ("visual", ctypes.c_void_p), ("root", ctypes.c_ulong),
        ("c_class", ctypes.c_int), ("bit_gravity", ctypes.c_int),
        ("win_gravity", ctypes.c_int), ("backing_store", ctypes.c_int),
        ("backing_planes", ctypes.c_ulong), ("backing_pixel", ctypes.c_ulong),
        ("save_under", ctypes.c_int), ("colormap", ctypes.c_ulong),
        ("map_installed", ctypes.c_int), ("map_state", ctypes.c_int),
        ("all_event_masks", ctypes.c_long), ("your_event_mask", ctypes.c_long),
        ("do_not_propagate_mask", ctypes.c_long), ("override_redirect", ctypes.c_int),
        ("screen", ctypes.c_void_p),
    ]


class XClassHint(ctypes.Structure):
    _fields_ = [("res_name", ctypes.c_void_p), ("res_class", ctypes.c_void_p)]


class _XMapConfigureEvent(ctypes.Structure):
    _fields_ = [
        ("type", ctypes.c_int), ("serial", ctypes.c_ulong),
        ("send_event", ctypes.c_int), ("display", ctypes.c_void_p),
        ("event", ctypes.c_ulong), ("window", ctypes.c_ulong),
    ]


class _XClientMessageEvent(ctypes.Structure):
    _fields_ = [
        ("type", ctypes.c_int), ("serial", ctypes.c_ulong),
        ("send_event", ctypes.c_int), ("display", ctypes.c_void_p),
        ("window", ctypes.c_ulong), ("message_type", ctypes.c_ulong),
        ("format", ctypes.c_int), ("data", ctypes.c_long * 5),
    ]


class XEvent(ctypes.Union):
    _fields_ = [
        ("type", ctypes.c_int),
        ("client", _XClientMessageEvent),
        ("xmap", _XMapConfigureEvent),
        ("_pad", ctypes.c_long * 24),
    ]


_ERROR_HANDLER = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p)


def _load_libx11():
    x = ctypes.CDLL("libX11.so.6")
    x.XOpenDisplay.argtypes = [ctypes.c_char_p]
    x.XOpenDisplay.restype = ctypes.c_void_p
    x.XCloseDisplay.argtypes = [ctypes.c_void_p]
    x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
    x.XDefaultRootWindow.restype = ctypes.c_ulong
    x.XConnectionNumber.argtypes = [ctypes.c_void_p]
    x.XConnectionNumber.restype = ctypes.c_int
    x.XSelectInput.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_long]
    x.XPending.argtypes = [ctypes.c_void_p]
    x.XPending.restype = ctypes.c_int
    x.XNextEvent.argtypes = [ctypes.c_void_p, ctypes.POINTER(XEvent)]
    x.XQueryTree.argtypes = [
        ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong),
        ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.POINTER(ctypes.c_ulong)),
        ctypes.POINTER(ctypes.c_uint),
    ]
    x.XGetWindowAttributes.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(XWindowAttributes)]
    x.XGetClassHint.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(XClassHint)]
    x.XFetchName.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_void_p)]
    x.XGetTransientForHint.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong)]
    x.XInternAtom.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_int]
    x.XInternAtom.restype = ctypes.c_ulong
    x.XGetWindowProperty.argtypes = [
        ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong, ctypes.c_long, ctypes.c_long,
        ctypes.c_int, ctypes.c_ulong, ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_int),
        ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_ulong), ctypes.POINTER(ctypes.c_void_p),
    ]
    x.XUnmapWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
    x.XMapWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
    x.XFlush.argtypes = [ctypes.c_void_p]
    x.XSendEvent.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int, ctypes.c_long, ctypes.c_void_p]
    x.XFree.argtypes = [ctypes.c_void_p]
    x.XSetErrorHandler.argtypes = [_ERROR_HANDLER]
    x.XSetErrorHandler.restype = ctypes.c_void_p
    return x


def _wm_class(x, dpy, wid):
    hint = XClassHint()
    if not x.XGetClassHint(dpy, wid, ctypes.byref(hint)):
        return "", ""
    name = ctypes.string_at(hint.res_name).decode("utf-8", "ignore") if hint.res_name else ""
    cls = ctypes.string_at(hint.res_class).decode("utf-8", "ignore") if hint.res_class else ""
    if hint.res_name:
        x.XFree(hint.res_name)
    if hint.res_class:
        x.XFree(hint.res_class)
    return name, cls


def _has_title(x, dpy, wid, net_wm_name):
    ptr = ctypes.c_void_p()
    if x.XFetchName(dpy, wid, ctypes.byref(ptr)) and ptr.value:
        title = ctypes.string_at(ptr.value).decode("utf-8", "ignore").strip()
        x.XFree(ptr.value)
        if title:
            return True
    atype = ctypes.c_ulong(); afmt = ctypes.c_int()
    nitems = ctypes.c_ulong(); rest = ctypes.c_ulong(); data = ctypes.c_void_p()
    rc = x.XGetWindowProperty(
        dpy, wid, net_wm_name, 0, 256, 0, AnyPropertyType,
        ctypes.byref(atype), ctypes.byref(afmt),
        ctypes.byref(nitems), ctypes.byref(rest), ctypes.byref(data),
    )
    if rc == 0 and data.value:
        title = ctypes.string_at(data.value, nitems.value).decode("utf-8", "ignore").strip() if nitems.value else ""
        x.XFree(data.value)
        if title:
            return True
    return False


def _is_line_window(x, dpy, wid):
    return not LINE_CLASSES.isdisjoint(c.lower() for c in _wm_class(x, dpy, wid))


def _is_line_shadow(x, dpy, wid, net_wm_name, state=IsViewable):
    attr = XWindowAttributes()
    if not x.XGetWindowAttributes(dpy, wid, ctypes.byref(attr)):
        return False
    if attr.map_state != state or not attr.override_redirect:
        return False
    short_edge = min(attr.width, attr.height)
    long_edge = max(attr.width, attr.height)
    if short_edge > MAX_SHORT_EDGE or long_edge < MIN_LONG_EDGE:
        return False
    if not _is_line_window(x, dpy, wid):
        return False
    if _has_title(x, dpy, wid, net_wm_name):
        return False
    transient = ctypes.c_ulong(0)
    if not x.XGetTransientForHint(dpy, wid, ctypes.byref(transient)) or transient.value == 0:
        return False
    return True


def _line_running():
    try:
        for entry in os.scandir("/proc"):
            if not entry.name.isdigit():
                continue
            try:
                with open(f"/proc/{entry.name}/cmdline", "rb") as fp:
                    cmd = fp.read().lower()
            except OSError:
                continue
            if b"line.exe" in cmd or b"linelauncher.exe" in cmd:
                return True
    except OSError:
        return False
    return False


def _owner(x, dpy, wid):
    """細邊條所屬的 LINE 視窗（WM_TRANSIENT_FOR）。"""
    t = ctypes.c_ulong(0)
    return t.value if x.XGetTransientForHint(dpy, wid, ctypes.byref(t)) else 0


def _window_value(x, dpy, wid, atom):
    """讀出視窗屬性的第一個數值（視窗編號、PID…），沒有就是 0。"""
    atype = ctypes.c_ulong(); afmt = ctypes.c_int()
    n = ctypes.c_ulong(); rest = ctypes.c_ulong(); data = ctypes.c_void_p()
    rc = x.XGetWindowProperty(dpy, wid, atom, 0, 1, 0, AnyPropertyType,
                              ctypes.byref(atype), ctypes.byref(afmt),
                              ctypes.byref(n), ctypes.byref(rest), ctypes.byref(data))
    if rc != 0 or not data.value:
        return 0
    val = ctypes.cast(data, ctypes.POINTER(ctypes.c_ulong))[0] if n.value else 0
    x.XFree(data.value)
    return val


def _line_clients(x, dpy, root):
    """視窗管理員管理的視窗，由下往上排。"""
    atype = ctypes.c_ulong(); afmt = ctypes.c_int()
    n = ctypes.c_ulong(); rest = ctypes.c_ulong(); data = ctypes.c_void_p()
    if x.XGetWindowProperty(dpy, root, x.XInternAtom(dpy, b"_NET_CLIENT_LIST_STACKING", 0), 0, 4096, 0, AnyPropertyType,
                            ctypes.byref(atype), ctypes.byref(afmt), ctypes.byref(n), ctypes.byref(rest),
                            ctypes.byref(data)) != 0 or not data.value:
        return []
    result = ctypes.cast(data, ctypes.POINTER(ctypes.c_ulong))[:n.value]
    x.XFree(data.value)
    return result


def _viewable(x, dpy, wid):
    attr = XWindowAttributes()
    return bool(x.XGetWindowAttributes(dpy, wid, ctypes.byref(attr))) and attr.map_state == IsViewable


def _children(x, dpy, wid):
    r = ctypes.c_ulong(); p = ctypes.c_ulong()
    kids = ctypes.POINTER(ctypes.c_ulong)(); n = ctypes.c_uint(0)
    if not x.XQueryTree(dpy, wid, ctypes.byref(r), ctypes.byref(p), ctypes.byref(kids), ctypes.byref(n)):
        return []
    wids = [kids[i] for i in range(n.value)]
    if kids:
        x.XFree(kids)
    return wids


class Strips:
    """管理細邊條。hidden 只記「我們藏起來的」，LINE 自己藏的（例如最大化時）不會被我們叫回來。"""

    def __init__(self, x, dpy, root):
        self.x, self.dpy, self.root = x, dpy, root
        self.net_wm_name = x.XInternAtom(dpy, b"_NET_WM_NAME", 0)
        self.net_active = x.XInternAtom(dpy, b"_NET_ACTIVE_WINDOW", 0)
        self.active = _window_value(x, dpy, root, self.net_active)
        self.hidden = {}   # 邊條 → 所屬視窗

    def check(self, wid):
        """一個視窗剛出現或變動：是邊條而且所屬視窗不在使用中，就藏起來。"""
        if not _is_line_shadow(self.x, self.dpy, wid, self.net_wm_name):
            return
        owner = _owner(self.x, self.dpy, wid)
        if owner != self.active:
            self.hidden[wid] = owner   # 先記錄再 unmap，才分得出是誰藏的
            self.x.XUnmapWindow(self.dpy, wid)
            self.x.XFlush(self.dpy)

    def adopt(self):
        """接手上一個 hide-shadow 藏起來的邊條（工具重啟時），否則 LINE 會一直無法縮放。"""
        for wid in self.windows():
            if _is_line_shadow(self.x, self.dpy, wid, self.net_wm_name, IsUnmapped):
                owner = _owner(self.x, self.dpy, wid)
                if _viewable(self.x, self.dpy, owner):
                    self.hidden[wid] = owner
        self.focus_changed()

    def focus_changed(self):
        self.active = _window_value(self.x, self.dpy, self.root, self.net_active)
        for wid, owner in list(self.hidden.items()):
            if owner == self.active and _viewable(self.x, self.dpy, owner):
                del self.hidden[wid]
                self.x.XMapWindow(self.dpy, wid)
        self.x.XFlush(self.dpy)
        self.sweep()

    def windows(self):
        """目前所有屬於 LINE 的頂層視窗。"""
        return [w for w in _children(self.x, self.dpy, self.root) if _is_line_window(self.x, self.dpy, w)]

    def sweep(self):
        """檢查所有視窗；回傳有沒有看到 LINE。"""
        wids = self.windows()
        for wid in wids:
            self.check(wid)
        return bool(wids)


class Markers:
    """清理 Windows 的「來自網際網路」標記檔。

    Windows 把標記藏在檔案的替代資料流，Linux 沒有這個功能，於是變成「原檔名:Zone.Identifier」這種獨立檔案。
    只看 prefix 的 Downloads（連到使用者的下載資料夾，不含子資料夾），只刪本工具啟動後才出現、
    而且內容確實是 [ZoneTransfer] 的一般檔案。資料夾沒有變動時只做一次 stat。
    """

    SUFFIX = ":Zone.Identifier"
    MAX_SIZE = 4096      # 標記檔通常不到 200 位元組
    RETRY_SECONDS = 60   # LINE 可能還沒寫完內容，這段時間內會再檢查

    def __init__(self, prefix):
        self.since = time.time()
        found = glob.glob(os.path.join(glob.escape(prefix), "drive_c", "users", "*", "Downloads"))
        self.folders = {os.path.realpath(p): None for p in found}   # 資料夾 → 上次看到的 mtime

    def clean(self):
        for folder, seen in self.folders.items():
            try:
                changed = os.stat(folder).st_mtime_ns
                if changed != seen:
                    # 還有沒寫完的就不記 mtime，下一輪再看一次
                    self.folders[folder] = None if self._clean_folder(folder) else changed
            except OSError:
                continue

    def _clean_folder(self, folder):
        pending = False
        with os.scandir(folder) as entries:
            names = [e.path for e in entries if e.name.endswith(self.SUFFIX) and e.name != self.SUFFIX]
        for path in names:
            try:
                info = os.lstat(path)
                if not stat.S_ISREG(info.st_mode) or info.st_size > self.MAX_SIZE or info.st_ctime < self.since:
                    continue
                with open(path, "rb") as fp:
                    content = fp.read(self.MAX_SIZE).replace(b"\0", b"")   # 可能是 UTF-16
                if b"[ZoneTransfer]" in content:
                    os.unlink(path)
                elif time.time() - info.st_ctime < self.RETRY_SECONDS:
                    pending = True
            except OSError:
                continue
        return pending


class Autostart:
    """讓 LINE 的「開機時自動啟動」在 Linux 上有作用。

    LINE 只會寫 Windows 登錄檔的 Run，Linux 不會看。這裡依照那個設定，建立或刪除桌面的自動啟動項目。
    只動自己建立的檔案；登錄檔（user.reg）沒有變動時只做一次 stat。
    """

    MARK = "X-LineWine-Autostart=true"

    def __init__(self, prefix):
        self.registry = os.path.join(prefix, "user.reg")
        self.seen = None
        config = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
        self.entry = os.path.join(config, "autostart", "line-wine.desktop")
        data = os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")
        self.menu = os.path.join(data, "applications", "line-wine.desktop")

    def wanted(self):
        inside = False
        with open(self.registry, encoding="utf-8", errors="replace") as fp:
            for line in fp:
                if line.startswith("["):
                    inside = line.lower().startswith("[software\\\\microsoft\\\\windows\\\\currentversion\\\\run]")
                elif inside and line.startswith('"LINE"='):
                    return True
        return False

    def sync(self):
        try:
            changed = os.stat(self.registry).st_mtime_ns
            if changed == self.seen:
                return
            self.seen = changed
            exists = os.path.lexists(self.entry)
            if self.wanted():
                if exists or not os.path.exists(self.menu):
                    return
                with open(self.menu, encoding="utf-8") as fp:
                    keep = fp.read().split("\n[Desktop Action", 1)[0].splitlines()
                keep = [k for k in keep if not k.startswith(("Actions=", "MimeType="))]
                # --booting 是 LINE 自己開機啟動時用的參數
                keep = ["Exec=" + k[5:].replace(" %u", "") + " --booting" if k.startswith("Exec=") else k for k in keep]
                os.makedirs(os.path.dirname(self.entry), exist_ok=True)
                with open(self.entry, "w", encoding="utf-8") as fp:
                    fp.write("\n".join(keep + [self.MARK, ""]))
            elif exists:
                with open(self.entry, encoding="utf-8") as fp:
                    ours = self.MARK in fp.read()
                if ours:
                    os.unlink(self.entry)
        except OSError:
            return


def _single_instance():
    runtime = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
    fp = open(os.path.join(runtime, f"line-hide-shadow-{os.getuid()}.lock"), "w")
    # 更新後舊的那個可能正在結束（最多約 3 秒），稍等一下再判斷是不是真的有人在跑
    for attempt in range(12):
        try:
            fcntl.flock(fp.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            break
        except BlockingIOError:
            if attempt == 11:
                fp.close()
                return None
            time.sleep(0.5)
    fp.write(f"{os.getpid()}\n")
    fp.flush()
    return fp


def raise_line(delay=3.0):
    """把 LINE 最上層的視窗帶到前面並取得焦點。從原生圖示點擊時，桌面不會自動把焦點給 LINE。"""
    x = _load_libx11()
    dpy = x.XOpenDisplay(None)
    if not dpy:
        return
    root = x.XDefaultRootWindow(dpy)
    name = x.XInternAtom(dpy, b"_NET_WM_NAME", 0)
    deadline = time.monotonic() + delay
    before = None
    while time.monotonic() < deadline:
        time.sleep(0.15)
        found = 0
        for wid in _line_clients(x, dpy, root):
            if _is_line_window(x, dpy, wid) and _viewable(x, dpy, wid) and _has_title(x, dpy, wid, name):
                found = wid   # 清單由下往上排，最後一個在最上層
        if found and found != before:
            event = XEvent()
            event.client = _XClientMessageEvent(type=33, send_event=1, display=dpy, window=found, format=32,
                                                message_type=x.XInternAtom(dpy, b"_NET_ACTIVE_WINDOW", 0))
            event.client.data[0] = 2   # 來自工作列之類的工具：桌面會直接給焦點
            x.XSendEvent(dpy, root, 0, SubstructureNotifyMask | (1 << 20), ctypes.byref(event))
            x.XFlush(dpy)
            before = found
    x.XCloseDisplay(dpy)


def main():
    ap = argparse.ArgumentParser(description="隱藏 LINE (Wine) 的陰影殘留視窗")
    ap.add_argument("--daemon", action="store_true", help="一直常駐，不因 LINE 結束而離開")
    args = ap.parse_args()
    prefix = os.path.join(os.path.dirname(os.path.abspath(__file__)), "prefix")

    if not os.environ.get("DISPLAY"):
        return 0
    lock = _single_instance()
    if lock is None:
        return 0   # 已經有一個在跑了

    running = True

    def _stop(_s, _f):
        nonlocal running
        running = False
    signal.signal(signal.SIGTERM, _stop)
    signal.signal(signal.SIGINT, _stop)

    try:
        x = _load_libx11()
    except OSError:
        lock.close()
        return 0
    # 注意：回呼物件一定要留一個參照！否則會被 Python 回收，之後 Xlib 一回報錯誤
    # （例如查詢剛被關掉的視窗）就會呼叫到已釋放的記憶體而 segfault，整個工具悄悄消失。
    err_cb = _ERROR_HANDLER(lambda _d, _e: 0)
    x.XSetErrorHandler(err_cb)
    dpy = x.XOpenDisplay(None)
    if not dpy:
        lock.close()
        return 0
    root = x.XDefaultRootWindow(dpy)
    x.XSelectInput(dpy, root, SubstructureNotifyMask | PropertyChangeMask)
    x.XFlush(dpy)
    xfd = x.XConnectionNumber(dpy)
    ev = XEvent()

    tray = None
    if os.environ.get("LINE_TRAY_UNIX_DIR"):
        try:
            import tray as native_tray   # 同一個資料夾的 tray.py
            tray = native_tray.Tray(os.environ["LINE_TRAY_UNIX_DIR"], os.environ.get("LINE_UI_LANG", ""), raise_line)
            tray.start()
        except (ImportError, OSError) as error:
            print(f"hide-shadow.py: 原生圖示無法使用：{error}", flush=True)

    strips = Strips(x, dpy, root)
    strips.adopt()
    markers = Markers(prefix)
    autostart = Autostart(prefix)
    last_seen = time.monotonic()
    last_sweep = last_seen

    while running:
        try:
            if x.XPending(dpy) == 0:
                select.select([xfd], [], [], 3.0)
        except InterruptedError:
            continue
        while x.XPending(dpy) > 0:
            x.XNextEvent(dpy, ctypes.byref(ev))
            wid = ev.xmap.window
            if ev.type in (MapNotify, ConfigureNotify):
                strips.check(wid)
            elif ev.type == DestroyNotify:
                strips.hidden.pop(wid, None)
            elif ev.type == PropertyNotify and wid == strips.net_active:
                # XPropertyEvent 在這個位置放的是 atom
                strips.focus_changed()
        now = time.monotonic()
        if now - last_sweep >= 5.0:
            seen_line = strips.sweep()
            last_sweep = now
            markers.clean()
            autostart.sync()
            line_running = seen_line or _line_running()
            if tray:
                tray.running = line_running   # LINE 結束後隱藏圖示，自己更新重啟時會再出現
            if line_running:
                last_seen = now
            elif not args.daemon and now - last_seen >= 60.0:
                break   # LINE 關掉超過 60 秒，結束自己

    markers.clean()
    autostart.sync()
    x.XCloseDisplay(dpy)
    lock.close()
    del err_cb
    return 0


if __name__ == "__main__":
    sys.exit(main())
