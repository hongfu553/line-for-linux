#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# LINE (Windows 版) 啟動腳本：由 install.sh 複製到安裝目錄並填入路徑。
# 下面兩行的 @@...@@ 佔位字串會在安裝時被替換成實際值。
set -euo pipefail

INSTALL_DIR="@@INSTALL_DIR@@"
# LINE 執行檔在 prefix 內的 Unix 路徑（install.sh 用 find 找出來的）
LINE_EXE="@@LINE_EXE@@"

# 想改用 build-wine-portal.sh 編出來的 Wine，把下一行改成 "$INSTALL_DIR/wine-portal"
WINE_DIR="${LINE_WINE_DIR:-$INSTALL_DIR/wine}"

export WINEPREFIX="$INSTALL_DIR/prefix"
export WINEARCH=win64
export WINEDEBUG="${WINEDEBUG:--all}"
# LINE 介面語言：安裝時記錄（line-for-linux install --lang ja_JP.UTF-8 可以更改）
LINE_LANG="$(head -n1 "$INSTALL_DIR/.state/lang" 2>/dev/null || true)"
export LANG="${LINE_LANG:-zh_TW.UTF-8}"
unset LC_ALL LC_MESSAGES
# 不讓 Wine 在 Linux 選單裡產生 .desktop 捷徑（我們自己有一個）
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}winemenubuilder.exe=d"

# 強制走 XWayland：Wine 的 Wayland driver 目前會讓視窗無法調整大小
unset WAYLAND_DISPLAY
if [[ -z "${DISPLAY:-}" ]]; then
    echo "line.sh: 找不到 DISPLAY，XWayland 可能沒有啟動。" >&2
    exit 1
fi

# 輸入法：依實際在跑的輸入法框架設定 XMODIFIERS
if pgrep -u "$(id -u)" -x fcitx5 >/dev/null 2>&1; then
    export XMODIFIERS=@im=fcitx
elif pgrep -u "$(id -u)" -x ibus-daemon >/dev/null 2>&1; then
    export XMODIFIERS=@im=ibus
fi

if [[ ! -x "$WINE_DIR/bin/wine" ]]; then
    echo "line.sh: 找不到 $WINE_DIR/bin/wine，請重新執行 install.sh。" >&2
    exit 1
fi
if [[ ! -f "$LINE_EXE" ]]; then
    echo "line.sh: 找不到 LINE 執行檔：$LINE_EXE" >&2
    echo "         LINE 自動更新可能換了路徑，請重新執行 install.sh 讓它重新搜尋。" >&2
    exit 1
fi

# 已經在執行就不要再開第二個實例：
# 找 LINE 相關行程，並確認它屬於這個 prefix（看 /proc/<pid>/environ 的 WINEPREFIX）。
line_running() {
    local pid
    for pid in $(pgrep -u "$(id -u)" -i -f '[\\/]line(launcher)?\.exe' || true); do
        if grep -qxF "WINEPREFIX=$WINEPREFIX" < <(tr '\0' '\n' 2>/dev/null <"/proc/$pid/environ"); then
            return 0
        fi
    done
    return 1
}

# ---------------------------------------------------------------------------
# 陰影修正：LINE 在 XWayland 下會留下一堆 override-redirect 的小陰影視窗，
# 殘留在其他應用程式上面（Wine Bug #43030）。背景啟動 hide-shadow.py 把它們 unmap 掉，
# 它會在 LINE 關閉後自動結束。需要 python3 + libX11，缺了就略過（只是沒有陰影修正，不影響使用）。
# ---------------------------------------------------------------------------
SHADOW_HELPER="$INSTALL_DIR/hide-shadow.py"
if [[ -f "$SHADOW_HELPER" ]] && command -v python3 >/dev/null 2>&1 \
   && python3 -c 'import ctypes; ctypes.CDLL("libX11.so.6")' >/dev/null 2>&1; then
    # 拿掉 WINEPREFIX：否則 LINE 剛關閉時，簽署／備份／解除安裝會把這個小工具誤認成還在執行的 LINE
    env -u WINEPREFIX setsid python3 "$SHADOW_HELPER" >/dev/null 2>&1 < /dev/null &
fi

# ---------------------------------------------------------------------------
# 「Open folder」：LINE 會執行 `explorer /select, <檔案>`，而 Windows 會先在程式自己的資料夾找 explorer.exe。
# 把 explorer-shim.sh 以 explorer.exe 的名字放進 LINE 的資料夾（含各版本子資料夾），Wine 會把它當程式執行，
# 它再請 GNOME Files 開啟並選取該檔案。LINE 更新出新的版本資料夾時，下次啟動會自動補上。
# ---------------------------------------------------------------------------
export LINE_WINE_DIR="$WINE_DIR"
SHIM_SRC="$INSTALL_DIR/explorer-shim.sh"
if [[ -f "$SHIM_SRC" ]]; then
    for shim_dir in "$(dirname "$LINE_EXE")" "$(dirname "$LINE_EXE")"/*/; do
        [[ -d "$shim_dir" ]] || continue
        shim_dst="${shim_dir%/}/explorer.exe"
        if ! cmp -s "$SHIM_SRC" "$shim_dst" 2>/dev/null; then
            cp -f "$SHIM_SRC" "$shim_dst" 2>/dev/null && chmod 755 "$shim_dst" 2>/dev/null || true
        fi
    done
fi

SHOW_ONLY=0
if [[ "${1:-}" == "--show" ]]; then
    SHOW_ONLY=1
    shift
fi

if line_running; then
    if (( SHOW_ONLY )); then
        # LINE 是單一實例：再執行一次啟動器，會通知已在跑的那個把視窗叫出來，這個新行程隨即結束。
        cd "$(dirname "$LINE_EXE")"
        exec "$WINE_DIR/bin/wine" "$LINE_EXE" "$@"
    fi
    echo "LINE 已經在執行中，請點系統匣的 LINE 圖示。 / LINE is already running; click its tray icon. / LINE は起動中です。トレイアイコンをクリックしてください。" >&2
    exit 0
fi

# ---------------------------------------------------------------------------
# DLL 簽章：LINE 會拒絕沒有簽章的系統 DLL（NO_SIGNATURE）。
# Wine 換版本時 prefix 會被更新（wineboot -u），system32/syswow64 的 DLL 會被換回未簽的版本，
# 所以：版本變了 → 先讓 Wine 更新 prefix，再重簽；版本沒變 → 快速檢查 gdiplus.dll。
# ---------------------------------------------------------------------------
SIGN="$INSTALL_DIR/sign-dlls.sh"
VERSION_FILE="$WINEPREFIX/.line-wine-wine-version"

notify() {
    echo "line.sh: $*" >&2
    if [[ ! -t 2 ]] && command -v notify-send >/dev/null 2>&1; then
        notify-send -a LINE -i "$INSTALL_DIR/line.png" "LINE" "$*" 2>/dev/null || true
    fi
}

run_sign() {
    if [[ ! -x "$SIGN" ]]; then
        notify "找不到 $SIGN，請重新執行 install.sh。"
        exit 1
    fi
    notify "正在重新簽署 Wine DLL（約 30 秒）…"
    if ! LINE_WINE_HOME="$INSTALL_DIR" "$SIGN"; then
        notify "DLL 簽署失敗，請在終端機執行 $SIGN 查看原因。"
        exit 1
    fi
}

wine_version="$("$WINE_DIR/bin/wine" --version 2>/dev/null || echo unknown)"
recorded_version="$(cat "$VERSION_FILE" 2>/dev/null || true)"
if [[ "$wine_version" != "$recorded_version" ]]; then
    notify "Wine 版本變更（${recorded_version:-未記錄} → $wine_version），更新 prefix 後重新簽署 DLL。"
    "$WINE_DIR/bin/wineboot" -u >/dev/null 2>&1 || true
    "$WINE_DIR/bin/wineserver" -w || true
    run_sign
    printf '%s\n' "$wine_version" >"$VERSION_FILE"
elif ! LINE_WINE_HOME="$INSTALL_DIR" "$SIGN" --check >/dev/null 2>&1; then
    run_sign
fi

cd "$(dirname "$LINE_EXE")"
exec "$WINE_DIR/bin/wine" "$LINE_EXE" "$@"
