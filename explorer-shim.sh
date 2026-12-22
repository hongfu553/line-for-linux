#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 假的 explorer.exe：讓 LINE 的「Open folder」改用系統（GNOME Files）的檔案管理員。
#
# LINE 按「Open folder」時會執行 `explorer /select, C:\路徑\檔案`（沒有給完整路徑，所以 Windows 會先在
# 程式自己的資料夾找 explorer.exe）。line.sh 把這個腳本以 explorer.exe 的名字放進 LINE 的資料夾，
# Wine 會把它當成程式執行（它是可執行的 Unix 腳本）。這裡把 Windows 路徑轉成 Unix 路徑，
# 再請系統檔案管理員開啟資料夾並選取該檔案。其他用法（例如 Wine 自己的 /desktop）一律轉交給真正的 explorer。
#
# 需要的環境變數由 line.sh 設定並經 Wine 傳進來：LINE_WINE_DIR、WINEPREFIX。

wine_dir="${LINE_WINE_DIR:-}"
# 舊版 line.sh 啟動的 LINE 沒有 LINE_WINE_DIR：退而求其次，用 prefix 旁邊的 wine/ 資料夾
if [ -z "$wine_dir" ] && [ -n "${WINEPREFIX:-}" ]; then
    wine_dir="$(dirname "$WINEPREFIX")/wine"
fi

real_explorer() {
    [ -n "$wine_dir" ] || exit 1
    exec "$wine_dir/bin/wine" 'C:\windows\system32\explorer.exe' "$@"
}

# 把所有參數接起來看（LINE 會寫成 "/select," 後面接一個或多個以空白分隔的路徑）
all="$*"
case "$all" in
    /select,*|/SELECT,*|/Select,*) ;;
    *) real_explorer "$@" ;;
esac

# 取出 /select, 後面的路徑（去掉前後空白與引號）
winpath="${all#*,}"
winpath="$(printf '%s' "$winpath" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e 's/^"//' -e 's/"$//')"
[ -n "$winpath" ] || real_explorer "$@"

unixpath="$("$wine_dir/bin/winepath" -u "$winpath" 2>/dev/null)"
[ -n "$unixpath" ] || real_explorer "$@"

# 要選取的目標不存在時，退而求其次只開它的上層資料夾
if [ ! -e "$unixpath" ]; then
    unixpath="$(dirname "$unixpath")"
fi

uri="$(python3 -c 'import sys,urllib.parse; print("file://" + urllib.parse.quote(sys.argv[1]))' "$unixpath" 2>/dev/null)"
[ -n "$uri" ] || real_explorer "$@"

if [ -d "$unixpath" ]; then
    method=ShowFolders
else
    method=ShowItems
fi

# 請 GNOME Files（或任何實作 FileManager1 的檔案管理員）開啟並選取
if gdbus call --session --dest org.freedesktop.FileManager1 \
        --object-path /org/freedesktop/FileManager1 \
        --method "org.freedesktop.FileManager1.$method" "['$uri']" "line-wine" >/dev/null 2>&1; then
    exit 0
fi

# 沒有 FileManager1：開它所在的資料夾
if [ -d "$unixpath" ]; then
    exec xdg-open "$unixpath"
fi
exec xdg-open "$(dirname "$unixpath")"
