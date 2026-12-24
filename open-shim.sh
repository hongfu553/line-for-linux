#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# LINE 裡的 xdg-open：line.sh 把它放在 PATH 最前面，LINE 開啟連結或檔案時會經過這裡。
# line.sh 為了 LINE 改過一些環境變數（強制 XWayland、語言、Wine 的設定）。這裡先還原，
# 否則從 LINE 開啟的瀏覽器或文件程式會模糊、語言不對，只支援 Wayland 的程式甚至打不開。
self_dir="$(dirname "$0")"
if [ "${LINE_HOST_ENV:-}" = 1 ]; then
    for name in WAYLAND_DISPLAY LANG LC_ALL LC_MESSAGES LC_CTYPE LOCPATH XMODIFIERS; do
        eval "value=\${LINE_HOST_$name-}"
        unset "$name" "LINE_HOST_$name"
        # shellcheck disable=SC2154
        [ -z "$value" ] || export "$name=$value"
    done
fi
unset LINE_HOST_ENV LINE_WINE_DIR WINEPREFIX WINEARCH WINEDEBUG WINEDLLOVERRIDES WINELOADERNOEXEC WINESERVERSOCKET \
      WINELOADER WINEDATADIR WINEUSERNAME WINEHOMEDIR WINECONFIGDIR WINEDLLPATH WINEDLLDIR0
# 把自己從 PATH 拿掉，再交給真正的 xdg-open
clean=""
old_ifs=$IFS; IFS=:
for dir in $PATH; do
    [ "$dir" = "$self_dir" ] || clean="${clean:+$clean:}$dir"
done
IFS=$old_ifs
PATH=$clean; export PATH
exec xdg-open "$@"
