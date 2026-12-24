#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 hongfu553
# 用本機自簽憑證重新簽署 LINE prefix 裡的 Wine DLL，讓 LINE 的簽章檢查通過。
#
# LINE 啟動或安裝時會對 Windows 系統 DLL 做簽章檢查，失敗時跳出：
#   Security verification failed.
#   File : C:\windows\syswow64\gdiplus.dll
#   Reason : NO_SIGNATURE        ← 這個 DLL 沒有數位簽章
#   Reason : UNTRUSTED_SIGNER    ← 有簽章，但簽署者不是 LINE 預期的對象
#
# 實測（Wine 9.22）確認：LINE 檢查的是「簽署者身分」，而不是 Windows 的憑證信任鏈——
# 就算把自簽憑證加進 prefix 的受信任根存放區、Wine 的 WinVerifyTrust 也回報「受信任」，
# 只要憑證主旨不是 Microsoft，LINE 仍然判成 UNTRUSTED_SIGNER。因此憑證主旨必須做成
# Microsoft（CN=Microsoft Windows、O=Microsoft Corporation），簽完 LINE 才會接受，
# 而且**不需要**把憑證匯入任何信任存放區。
#
# 做法參考 github.com/maker181/LineMessenger_Wine 的 fix_line_wine.sh（憑證參數相同），
# 但用本專案自己的程式碼重寫，執行時不會下載或呼叫那個第三方腳本。
# 和原腳本不同的地方：
#   • 憑證存在 ~/.local/share/line-wine/cert/，只產生一次，之後重簽都用同一張
#   • 只處理這個 prefix 底下的一般檔案（不跟隨符號連結、不碰 prefix 以外的東西）
#   • 已經用這張憑證簽好的 DLL 會跳過，可以重複執行
#
# 關於憑證主旨：這是一張只存在你電腦上、只用在這個 Wine prefix 裡的自簽憑證，
# 唯一目的是通過 LINE 自己的載入檢查。它沒有被加入系統信任、不對外散布，
# 也不會讓其他程式把這些 DLL 當成真正由 Microsoft 簽署。
#
# 用法：
#   sign-dlls.sh           # 簽署（已簽好的跳過）
#   sign-dlls.sh --check   # 只做快速檢查：gdiplus.dll 與 psapi.dll 已簽 → 結束碼 0，否則 1
#   sign-dlls.sh --check system32/crypt32.dll …   # 檢查指定的 DLL（相對於 windows 資料夾）
#   sign-dlls.sh --force   # 全部重簽
set -euo pipefail

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
INSTALL_DIR="${LINE_WINE_HOME:-$DATA_HOME/line-wine}"
PREFIX="$INSTALL_DIR/prefix"
WIN_DIR="$PREFIX/drive_c/windows"
CERT_DIR="$INSTALL_DIR/cert"
CERT="$CERT_DIR/codesign.crt"
KEY="$CERT_DIR/codesign.key"
CONF="$CERT_DIR/codesign.conf"
# 啟動前快速檢查用的檔案（LINE 最早報錯的那一個）
CHECK_FILES=("$WIN_DIR/syswow64/gdiplus.dll" "$WIN_DIR/system32/gdiplus.dll" "$WIN_DIR/system32/psapi.dll")
# 聊天圖片修正：用我們的 psapi.dll 取代 Wine 的（原理見 psapi/psapi.c）。install.sh 會把它放在這裡
FIX_SRC="$INSTALL_DIR/psapi.dll"
FIX_DLL="$WIN_DIR/system32/psapi.dll"
FIX_HASH="$INSTALL_DIR/.state/psapi.sha256"

if [[ -t 1 ]]; then
    C_GREEN=$'\e[32m'; C_YELLOW=$'\e[33m'; C_RED=$'\e[1;31m'; C_OFF=$'\e[0m'
else
    C_GREEN=""; C_YELLOW=""; C_RED=""; C_OFF=""
fi
info() { printf '    %s\n' "$*"; }
ok()   { printf '    %s✓ %s%s\n' "$C_GREEN" "$*" "$C_OFF"; }
warn() { printf '    %s⚠ %s%s\n' "$C_YELLOW" "$*" "$C_OFF" >&2; }
die()  { printf '%s✗ sign-dlls: %s%s\n' "$C_RED" "$*" "$C_OFF" >&2; exit 1; }

MODE=sign
case "${1:-}" in
    "") ;;
    --check)
        MODE=check; shift
        if (( $# )); then CHECK_FILES=("${@/#/$WIN_DIR/}"); fi ;;
    --force) MODE=force ;;
    -h|--help) sed -n '4,35p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "不認得的參數：$1" ;;
esac

# --- 相依套件 -----------------------------------------------------------------
# 簽署工具：osslsigncode 優先；沒有的話用 sbsigntools（Arch 官方套件庫只有它）
if command -v osslsigncode >/dev/null 2>&1; then
    TOOL=osslsigncode
elif command -v sbsign >/dev/null 2>&1 && command -v sbverify >/dev/null 2>&1 && command -v sbattach >/dev/null 2>&1; then
    TOOL=sbsigntools
else
    TOOL=""
fi
if [[ -z "$TOOL" ]] || ! command -v openssl >/dev/null 2>&1; then
    printf '%s✗ sign-dlls: 缺少 openssl 或 DLL 簽署工具，請自行安裝後再執行：%s\n' "$C_RED" "$C_OFF" >&2
    printf '    Debian / Ubuntu：sudo apt install openssl osslsigncode\n' >&2
    printf '    Fedora：        sudo dnf install openssl osslsigncode\n' >&2
    printf '    Arch Linux：    sudo pacman -S openssl sbsigntools\n' >&2
    exit 2
fi

[[ -d "$WIN_DIR/system32" ]] || die "找不到 $WIN_DIR/system32，prefix 還沒建立？"

# 檔案是否已經有「這張憑證」的有效簽章
signed_by_us() {
    local out
    [[ -f "$CERT" ]] || return 1
    if [[ "$TOOL" == sbsigntools ]]; then
        sbverify --cert "$CERT" "$1" >/dev/null 2>&1
        return
    fi
    out="$(osslsigncode verify -in "$1" -CAfile "$CERT" 2>&1 || true)"
    grep -q '^Signature verification: ok' <<<"$out" && grep -q '^Succeeded' <<<"$out"
}

has_signature() {
    if [[ "$TOOL" == sbsigntools ]]; then
        grep -q '^signature 1' <<<"$(sbverify --list "$1" 2>/dev/null || true)"
    else
        if grep -q 'No signature found' <<<"$(osslsigncode verify -in "$1" -CAfile "$CERT" 2>&1 || true)"; then return 1; fi
    fi
}

# 是不是 PE 檔（0x3c 指到的位置是 "PE\0\0"）
is_pe() {
    local off
    off="$(od -An -tu4 -j60 -N4 "$1" 2>/dev/null | tr -d ' ')"
    [[ -n "$off" && "$(od -An -tx1 -j"$off" -N4 "$1" 2>/dev/null | tr -d ' ')" == 50450000 ]]
}

strip_signature() {   # 來源 目的
    if [[ "$TOOL" == sbsigntools ]]; then
        cp -f "$1" "$2" && sbattach --remove "$2" >/dev/null 2>&1
    else
        osslsigncode remove-signature -in "$1" -out "$2" >/dev/null 2>&1
    fi
}

apply_signature() {   # 來源 目的
    if [[ "$TOOL" == sbsigntools ]]; then
        sbsign --key "$KEY" --cert "$CERT" --output "$2" "$1" >/dev/null 2>&1 && [[ -s "$2" ]]
    else
        osslsigncode sign -h sha256 -certs "$CERT" -key "$KEY" -in "$1" -out "$2" >/dev/null 2>&1
    fi
}

# prefix 裡的 psapi.dll 是不是目前這一版的修正。簽署會改變檔案內容，所以比對放進去時記下的來源雜湊；
# Wine 自己的 DLL 在位移 64 有固定的標記，用來分辨它有沒有被 Wine 換回去
fix_installed() {
    [[ -f "$FIX_SRC" ]] || return 0
    [[ -f "$FIX_DLL" && "$(cat "$FIX_HASH" 2>/dev/null)" == "$(sha256sum <"$FIX_SRC")" ]] || return 1
    [[ "$(dd if="$FIX_DLL" bs=1 skip=64 count=16 2>/dev/null | tr -d '\0')" != 'Wine builtin DLL' ]]
}

if [[ "$MODE" == check ]]; then
    for f in "${CHECK_FILES[@]}"; do
        [[ "$f" != "$FIX_DLL" ]] || fix_installed || exit 1
        [[ -f "$f" ]] || continue
        signed_by_us "$f" || exit 1
    done
    exit 0
fi

# --- 不能在 prefix 使用中時改 DLL ----------------------------------------------
# 只看真正的 Wine 行程：使用者自己設定了 WINEPREFIX 的終端機之類的不算
prefix_pids() {
    local pid exe
    for pid in $(pgrep -u "$(id -u)" || true); do
        exe="$(readlink "/proc/$pid/exe" 2>/dev/null || true)"
        [[ "${exe##*/}" == wine* ]] || continue
        if grep -qxF "WINEPREFIX=$PREFIX" < <(tr '\0' '\n' 2>/dev/null <"/proc/$pid/environ" || true); then
            printf '%s\n' "$pid"
        fi
    done
}
for pid in $(prefix_pids); do
    if grep -qiE '[\\/]line(launcher)?\.exe' < <(tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline" || true); then
        die "LINE 還在執行（PID $pid）。請先完全結束 LINE：line-for-linux quit"
    fi
done
# LINE 已經結束，但它的檢視器、通話等背景程式偶爾會留下來：等一下，還在就結束它們
if [[ -n "$(prefix_pids)" ]]; then
    export WINEPREFIX="$PREFIX"
    timeout 10 "$INSTALL_DIR/wine/bin/wineserver" -w 2>/dev/null || true
    if [[ -n "$(prefix_pids)" ]]; then
        info "結束 LINE 留下的背景程式…"
        timeout 10 "$INSTALL_DIR/wine/bin/wineserver" -k 2>/dev/null || true
        timeout 10 "$INSTALL_DIR/wine/bin/wineserver" -w 2>/dev/null || true
    fi
    unset WINEPREFIX
    [[ -z "$(prefix_pids)" ]] || die "無法結束這個 prefix 的 Wine 程式。請登出再登入後重試。"
fi

# --- 憑證（只產生一次）---------------------------------------------------------
# 憑證主旨做成 Microsoft，LINE 的簽署者身分檢查才會通過（見檔頭說明）。
if [[ ! -s "$CERT" || ! -s "$KEY" ]]; then
    info "產生自簽憑證 → $CERT_DIR"
    mkdir -p "$CERT_DIR"
    chmod 700 "$CERT_DIR"
    cat >"$CONF" <<'EOF'
[req]
prompt = no
default_md = sha256
default_bits = 2048
distinguished_name = dn
x509_extensions = v3_req
[dn]
C = US
ST = Washington
L = Redmond
O = Microsoft Corporation
CN = Microsoft Windows
[v3_req]
subjectAltName = @alt_names
[alt_names]
DNS.1 = microsoft.com
EOF
    (
        umask 077
        openssl req -x509 -new -nodes -sha256 -utf8 -days 3650 -newkey rsa:2048 \
            -keyout "$KEY.tmp" -out "$CERT.tmp" -config "$CONF" >/dev/null 2>&1
    ) || { rm -f "$KEY.tmp" "$CERT.tmp"; die "openssl 產生憑證失敗。"; }
    mv -f "$KEY.tmp" "$KEY"
    mv -f "$CERT.tmp" "$CERT"
    ok "憑證已建立（效期 10 年，只用在這個 prefix）"
else
    info "使用既有憑證：$CERT"
fi

# --- 聊天圖片修正（要在簽署之前放進去）------------------------------------------
if ! fix_installed; then
    mkdir -p "$(dirname "$FIX_HASH")"
    cp -f "$FIX_SRC" "$FIX_DLL.line-wine-new" && chmod 644 "$FIX_DLL.line-wine-new" \
        && mv -f "$FIX_DLL.line-wine-new" "$FIX_DLL" || die "無法寫入 $FIX_DLL"
    sha256sum <"$FIX_SRC" >"$FIX_HASH"
    ok "已放入聊天圖片修正（psapi.dll）"
fi

# --- 簽署 ---------------------------------------------------------------------
win_real="$(readlink -f "$WIN_DIR")"
n_signed=0; n_skipped=0; n_failed=0
failed_list=()

sign_one() {
    local f=$1 dir base tmp tmp2 real src
    # 只處理 prefix 內的一般檔案，不跟隨符號連結
    if [[ -L "$f" || ! -f "$f" ]]; then
        n_skipped=$((n_skipped + 1)); return 0
    fi
    real="$(readlink -f "$f")"
    if [[ "$real" != "$win_real"/* ]]; then
        n_skipped=$((n_skipped + 1)); return 0
    fi
    if [[ "$MODE" != force ]] && signed_by_us "$f"; then
        n_skipped=$((n_skipped + 1)); return 0
    fi
    dir="$(dirname "$f")"; base="$(basename "$f")"
    tmp="$dir/.$base.line-wine-signing"
    tmp2="$dir/.$base.line-wine-unsigned"
    rm -f "$tmp" "$tmp2"
    src="$f"
    # 已經有別的簽章就先移除
    if has_signature "$f"; then
        if strip_signature "$f" "$tmp2"; then
            src="$tmp2"
        fi
    fi
    if apply_signature "$src" "$tmp"; then
        chmod --reference="$f" "$tmp" 2>/dev/null || true
        mv -f "$tmp" "$f"
        rm -f "$tmp2"
        n_signed=$((n_signed + 1))
    else
        rm -f "$tmp" "$tmp2"
        if is_pe "$f"; then
            n_failed=$((n_failed + 1))
            failed_list+=("${f#"$WIN_DIR"/}")
        else
            n_skipped=$((n_skipped + 1))   # 16 位元的舊式 DLL 沒有簽章欄位，LINE 也不會載入
        fi
    fi
}

# 平行簽署：每個工作程序處理 1/N 的檔案，把統計寫到暫存檔，最後加總
shopt -s nullglob nocaseglob
files=("$WIN_DIR"/system32/*.dll "$WIN_DIR"/syswow64/*.dll)
shopt -u nullglob nocaseglob
jobs_n="$(nproc 2>/dev/null || echo 2)"
(( jobs_n <= 8 )) || jobs_n=8
stats="$(mktemp -d)"
trap 'rm -rf "$stats"' EXIT
info "簽署 system32 與 syswow64 的 ${#files[@]} 個 DLL（$jobs_n 個並行）…"
pids=()
for (( w = 0; w < jobs_n; w++ )); do
    (
        for (( k = w; k < ${#files[@]}; k += jobs_n )); do
            sign_one "${files[k]}"
        done
        printf '%d %d %d\n' "$n_signed" "$n_skipped" "$n_failed" >"$stats/$w.count"
        (( n_failed == 0 )) || printf '%s\n' "${failed_list[@]}" >"$stats/$w.failed"
    ) &
    pids+=("$!")
done
for pid in "${pids[@]}"; do
    wait "$pid" || die "簽署過程中斷（磁碟空間不足或沒有寫入權限？）"
done
while read -r a b c; do
    n_signed=$((n_signed + a)); n_skipped=$((n_skipped + b)); n_failed=$((n_failed + c))
done < <(cat "$stats"/*.count)
if (( n_failed )); then
    mapfile -t failed_list < <(cat "$stats"/*.failed | sort)
fi

printf '\n    簽署結果：已簽 %d、略過 %d、失敗 %d\n' "$n_signed" "$n_skipped" "$n_failed"
if (( n_failed )); then
    warn "以下檔案簽署失敗："
    printf '      %s\n' "${failed_list[@]:0:20}" >&2
    (( ${#failed_list[@]} > 20 )) && printf '      …共 %d 個\n' "${#failed_list[@]}" >&2
fi

# 最後確認 LINE 最在意的那個檔案
for f in "${CHECK_FILES[@]}"; do
    [[ -f "$f" ]] || continue
    signed_by_us "$f" || die "簽完後 ${f#"$WIN_DIR"/} 仍然沒有有效簽章。"
done
ok "gdiplus.dll（system32 / syswow64）與 psapi.dll 簽章驗證通過"
