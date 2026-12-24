/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 hongfu553
 *
 * 在 LINE 的行程裡修正兩個 Wine 的問題：
 *
 * 1. 聊天圖片打不開：補上 Wine 還沒實作的 NtQueryInformationProcess(ProcessImageFileMapping)。
 *
 * LINE 的圖片檢視器、通話和更新程式是獨立的行程，用 named pipe 連回 LINE。LINE 26.7 會用這個查詢確認
 * 連進來的行程真的是那個執行檔；Wine 回答「不支援」，LINE 就中斷連線，點圖片完全沒有反應。
 * 見 https://bugs.winehq.org/show_bug.cgi?id=61040
 *
 * 2. 鎖定螢幕或睡眠之後，系統匣圖示點了沒反應，LINE 的視窗再也叫不出來。見 repair_wine_icon()。
 *
 * 也負責和 tray.py 合作，把系統匣圖示換成桌面原生的。
 *
 * LINE.exe 一啟動就會載入 psapi.dll，而它的函式全部只是 kernel32 的別名（見 psapi.def），所以拿它當載體最單純。
 * 這個 DLL 只放在 LINE 自己的 prefix 裡。Wine 本身支援這個查詢之後，會自動直接使用 Wine 的結果。
 *
 * 查詢的行為和 Windows 相同：傳入檔案 handle，是該行程的執行檔 → STATUS_SUCCESS，不是 → STATUS_UNSUCCESSFUL。
 */
#include <windows.h>
#include <winternl.h>
#include <shellapi.h>

#define CLASS_IMAGE_NAME_WIN32   43
#define CLASS_IMAGE_FILE_MAPPING 44
#define ST_UNSUCCESSFUL          ((NTSTATUS)0xC0000001)
#define ST_INVALID_INFO_CLASS    ((NTSTATUS)0xC0000003)
#define ST_LENGTH_MISMATCH       ((NTSTATUS)0xC0000004)
#define ST_ACCESS_VIOLATION      ((NTSTATUS)0xC0000005)

typedef NTSTATUS (WINAPI *query_fn)(HANDLE, ULONG, void *, ULONG, ULONG *);

#define STUB_SIZE 32
/* Wine 的 x86_64 系統呼叫 stub；-1 是呼叫編號（每個版本不同）。內容和所在位址無關，可以整段搬走 */
static const short stub_pattern[STUB_SIZE] = {
    0x4c, 0x8b, 0xd1, 0xb8, -1, -1, 0x00, 0x00, 0xf6, 0x04, 0x25, 0x08, 0x03, 0xfe, 0x7f, 0x01,
    0x75, 0x03, 0x0f, 0x05, 0xc3, 0xeb, 0x01, 0xc3, 0xff, 0x14, 0x25, 0x00, 0x10, 0xfe, 0x7f, 0xc3
};

static query_fn original;

static BOOL file_id(HANDLE file, BY_HANDLE_FILE_INFORMATION *id)
{
    return file != INVALID_HANDLE_VALUE && GetFileInformationByHandle(file, id);
}

static NTSTATUS check_image_file(HANDLE process, HANDLE file)
{
    struct { UNICODE_STRING name; WCHAR text[1024]; } image;   /* 整個函式要小於一頁（4 KB），因為沒有 CRT 幫忙檢查堆疊 */
    BY_HANDLE_FILE_INFORMATION a, b;
    NTSTATUS status;
    HANDLE exe;
    BOOL same;

    status = original(process, CLASS_IMAGE_NAME_WIN32, &image, sizeof(image) - sizeof(WCHAR), NULL);
    if (status) return status;
    if (!image.name.Buffer) return ST_UNSUCCESSFUL;
    image.name.Buffer[image.name.Length / sizeof(WCHAR)] = 0;

    exe = CreateFileW(image.name.Buffer, FILE_READ_ATTRIBUTES,
                      FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING, 0, NULL);
    same = file_id(exe, &a) && file_id(file, &b)
           && a.dwVolumeSerialNumber == b.dwVolumeSerialNumber
           && a.nFileIndexHigh == b.nFileIndexHigh && a.nFileIndexLow == b.nFileIndexLow;
    if (exe != INVALID_HANDLE_VALUE) CloseHandle(exe);
    return same ? 0 : ST_UNSUCCESSFUL;
}

static NTSTATUS WINAPI query_process(HANDLE process, ULONG class, void *info, ULONG size, ULONG *ret_len)
{
    NTSTATUS status = original(process, class, info, size, ret_len);
    DWORD error;

    if (class != CLASS_IMAGE_FILE_MAPPING || status != ST_INVALID_INFO_CLASS) return status;
    if (size != sizeof(HANDLE)) return ST_LENGTH_MISMATCH;
    if (!info) return ST_ACCESS_VIOLATION;

    error = GetLastError();   /* Nt* 函式不會動到 last error */
    status = check_image_file(process, *(HANDLE *)info);
    SetLastError(error);
    if (!status && ret_len) *ret_len = 0;
    return status;
}

static void install_hook(void)
{
    BYTE *target = (BYTE *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryInformationProcess");
    BYTE *copy;
    DWORD old;
    int i;

    if (!target) return;
    for (i = 0; i < STUB_SIZE; i++)   /* 不是預期的內容就不要動它 */
        if (stub_pattern[i] >= 0 && target[i] != stub_pattern[i]) return;

    copy = VirtualAlloc(NULL, STUB_SIZE, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!copy) return;
    for (i = 0; i < STUB_SIZE; i++) copy[i] = target[i];
    if (!VirtualProtect(copy, STUB_SIZE, PAGE_EXECUTE_READ, &old)) return;
    original = (query_fn)copy;

    if (!VirtualProtect(target, STUB_SIZE, PAGE_EXECUTE_READWRITE, &old)) return;
    target[0] = 0x48; target[1] = 0xb8;                 /* mov rax, query_process */
    for (i = 0; i < 8; i++) target[2 + i] = (BYTE)((ULONG_PTR)query_process >> (8 * i));
    target[10] = 0xff; target[11] = 0xe0;               /* jmp rax */
    VirtualProtect(target, STUB_SIZE, old, &old);
    FlushInstructionCache(GetCurrentProcess(), target, STUB_SIZE);
}

/* ---- 系統匣圖示 ------------------------------------------------------------------------------------------
 * tray.py 會向桌面註冊原生的圖示。它在執行時，LINE 的圖示不交給 Wine，只把狀態（未讀、是否登入）告訴它；
 * 它不在時（桌面不支援、程式停了），照舊由 Wine 顯示。兩邊用環境變數 LINE_TRAY_DIR 指定的資料夾溝通：
 *   alive    tray.py 每 2 秒更新一次；超過 8 秒沒更新就當作它不在了
 *   state    LINE 目前的狀態：normal / unread / offline
 *   command  tray.py 要 LINE 做的事：show，或選單項目的名稱 */
static struct
{
    typeof(&FindWindowExW) find;
    typeof(&GetWindowLongW) get_long;
    typeof(&PostMessageW) post;
    typeof(&RegisterWindowMessageW) reg;
    typeof(&ShowWindowAsync) show;
    typeof(&IsWindowVisible) visible;
    typeof(&GetWindowRect) rect;
    typeof(&GetClassNameW) class_name;
    typeof(&GetWindowThreadProcessId) get_pid;
    typeof(&GetIconInfo) icon_info;
    typeof(&GetDC) get_dc;
    typeof(&ReleaseDC) release_dc;
    typeof(&GetDIBits) bits;
    typeof(&DeleteObject) delete_object;
    typeof(&Shell_NotifyIconW) notify;   /* Wine 原本的函式 */
} api;

static WCHAR tray_dir[MAX_PATH];
static volatile LONG native_tray;    /* tray.py 正在顯示圖示 */

static HANDLE open_tray_file(const WCHAR *name, DWORD access, DWORD mode)
{
    WCHAR path[MAX_PATH + 16];

    lstrcpyW(path, tray_dir);
    lstrcatW(path, name);
    return CreateFileW(path, access, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, mode, 0, NULL);
}

static void write_state(const char *state)
{
    static const char *last;
    HANDLE file;
    DWORD done;

    if (state == last || !tray_dir[0]) return;
    if ((file = open_tray_file(L"\\state", GENERIC_WRITE, CREATE_ALWAYS)) == INVALID_HANDLE_VALUE) return;
    if (WriteFile(file, state, lstrlenA(state), &done, NULL)) last = state;
    CloseHandle(file);
}

/* 從圖示的顏色判斷狀態：未讀時右下角有紅色標記，沒有登入時是灰色 */
static const char *icon_state(HICON icon)
{
    static BYTE pixels[64 * 64 * 4];
    BITMAPINFO info;
    ICONINFO ii;
    HDC dc;
    int i, lines, red = 0, green = 0;

    if (!api.icon_info(icon, &ii)) return NULL;
    info.bmiHeader.biSize = sizeof(info.bmiHeader);
    info.bmiHeader.biWidth = 64;
    info.bmiHeader.biHeight = 64;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    info.bmiHeader.biSizeImage = 0;
    for (i = 0; i < (int)sizeof(pixels); i++) ((volatile BYTE *)pixels)[i] = 0;
    dc = api.get_dc(NULL);
    lines = ii.hbmColor ? api.bits(dc, ii.hbmColor, 0, 64, pixels, &info, DIB_RGB_COLORS) : 0;
    api.release_dc(NULL, dc);
    if (ii.hbmColor) api.delete_object(ii.hbmColor);
    if (ii.hbmMask) api.delete_object(ii.hbmMask);
    if (!lines) return NULL;
    for (i = 0; i < (int)sizeof(pixels); i += 4)
    {
        int b = pixels[i], g = pixels[i + 1], r = pixels[i + 2];
        if (r > 150 && g < 100 && b < 100) red++;
        if (g > 120 && r < 100 && b < 140) green++;
    }
    return red >= 4 ? "unread" : green >= 4 ? "normal" : "offline";
}

static BOOL WINAPI notify_hook(DWORD message, NOTIFYICONDATAW *data)
{
    if ((message == NIM_ADD || message == NIM_MODIFY) && (data->uFlags & NIF_ICON) && data->hIcon)
    {
        const char *state = icon_state(data->hIcon);
        if (state) write_state(state);
    }
    return native_tray ? TRUE : api.notify(message, data);
}

/* LINE 只有 Qt 的 qwindows.dll 會更新圖示：把它匯入的 Shell_NotifyIconW 換成我們的 */
static BOOL hook_notify(void)
{
    BYTE *base = (BYTE *)GetModuleHandleW(L"qwindows.dll");
    IMAGE_NT_HEADERS *nt;
    IMAGE_IMPORT_DESCRIPTOR *import;

    if (!base) return FALSE;
    nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
    import = (IMAGE_IMPORT_DESCRIPTOR *)(base + nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT].VirtualAddress);
    for (; import->Name; import++)
    {
        void **entry;
        if (lstrcmpiA((char *)base + import->Name, "shell32.dll")) continue;
        for (entry = (void **)(base + import->FirstThunk); *entry; entry++)
        {
            DWORD old;
            if (*entry != (void *)api.notify) continue;
            if (!VirtualProtect(entry, sizeof(*entry), PAGE_READWRITE, &old)) return FALSE;
            *entry = (void *)notify_hook;
            VirtualProtect(entry, sizeof(*entry), old, &old);
            return TRUE;
        }
    }
    return FALSE;
}

static BOOL tray_alive(void)
{
    HANDLE file = open_tray_file(L"\\alive", FILE_READ_ATTRIBUTES, OPEN_EXISTING);
    ULARGE_INTEGER now, then;
    FILETIME written, current;
    BOOL ok;

    if (file == INVALID_HANDLE_VALUE) return FALSE;
    ok = GetFileTime(file, NULL, NULL, &written);
    CloseHandle(file);
    if (!ok) return FALSE;
    GetSystemTimeAsFileTime(&current);
    now.LowPart = current.dwLowDateTime; now.HighPart = current.dwHighDateTime;
    then.LowPart = written.dwLowDateTime; then.HighPart = written.dwHighDateTime;
    return now.QuadPart < then.QuadPart + 80000000;   /* 8 秒 */
}

static HWND find_popup(DWORD pid)
{
    HWND hwnd = NULL;

    while ((hwnd = api.find(NULL, hwnd, NULL, L"LINE")))
    {
        WCHAR name[64];
        DWORD owner = 0;
        int i;

        api.get_pid(hwnd, &owner);
        if (owner != pid || !api.visible(hwnd) || !api.class_name(hwnd, name, 64)) continue;
        for (i = 0; name[i]; i++)   /* 類別名稱含有 Qt 版本，例如 Qt663QWindowPopupSaveBits */
            if (name[i] == 'P' && name[i + 1] == 'o' && name[i + 2] == 'p' && name[i + 3] == 'u' && name[i + 4] == 'p') return hwnd;
    }
    return NULL;
}

/* 打開 LINE 自己的選單並點其中一項。選單的高度可以分辨有沒有登入（項目不同）；
 * 高度不是預期的值時（LINE 改版了）不亂點，把選單留給使用者自己選。 */
static void run_menu(HWND qt, const char *name)
{
    static const struct { const char *name; short in, out; } rows[] = {   /* 縮放 100% 時的 y 座標；0 = 沒有這一項 */
        {"friends", 30, 0}, {"login", 0, 68}, {"settings", 68, 106}, {"keep", 95, 0}, {"about", 122, 160},
        {"update", 149, 187}, {"logout", 187, 0}, {"quit", 214, 225} };
    HWND popup = NULL;
    LPARAM pos;
    RECT r;
    int i, height, width, y = 0;

    api.post(qt, WM_APP + 101, 0, WM_CONTEXTMENU);
    for (i = 0; i < 200 && !(popup = find_popup(GetCurrentProcessId())); i++) Sleep(10);
    if (!popup || !api.rect(popup, &r)) return;
    height = r.bottom - r.top;
    width = r.right - r.left;
    for (i = 0; i < (int)(sizeof(rows) / sizeof(rows[0])); i++)
    {
        int dpi;
        if (lstrcmpA(name, rows[i].name)) continue;
        for (dpi = 96; dpi <= 480; dpi += 24)
        {
            int in = (243 * dpi + 48) / 96 - height, out = (254 * dpi + 48) / 96 - height;
            if (in >= -1 && in <= 1) y = rows[i].in * dpi / 96;
            else if (out >= -1 && out <= 1) y = rows[i].out * dpi / 96;
            else continue;
            break;
        }
    }
    if (!y) return;
    pos = MAKELPARAM(width / 2, y);
    api.post(popup, WM_MOUSEMOVE, 0, pos);
    api.post(popup, WM_LBUTTONDOWN, MK_LBUTTON, pos);
    api.post(popup, WM_LBUTTONUP, 0, pos);
}

static void run_command(HWND qt)
{
    HANDLE file = open_tray_file(L"\\command", GENERIC_READ | DELETE, OPEN_EXISTING);
    WCHAR path[MAX_PATH + 16];
    char name[16];
    DWORD size = 0;

    if (file == INVALID_HANDLE_VALUE) return;
    if (!ReadFile(file, name, sizeof(name) - 1, &size, NULL)) size = 0;
    CloseHandle(file);
    lstrcpyW(path, tray_dir);
    lstrcatW(path, L"\\command");
    DeleteFileW(path);
    name[size] = 0;
    if (!size || !qt) return;
    if (!lstrcmpA(name, "show")) api.post(qt, WM_APP + 101, 0, WM_LBUTTONDBLCLK);
    else run_menu(qt, name);
}

/* 桌面的系統匣消失再出現時（GNOME 鎖定螢幕、睡眠），Wine 的 explorer.exe 會把圖示重新放進面板，但漏了把它
 * 從隱藏的 Shell_TrayWnd 移出來。圖示看得到，Wine 卻認為它不可見，點擊全部被丟掉。
 * 正常放進面板的圖示不會是 Shell_TrayWnd 的子視窗；沒有放進面板的則不會有 WS_EX_LAYERED。兩者同時成立就是壞掉了。
 * 修法是刪掉圖示，再送出 Windows 在工作列重新啟動時會送的 TaskbarCreated，LINE 用的 Qt 就會重新建立一個。 */
static void repair_wine_icon(HWND qt, NOTIFYICONDATAW *data)
{
    HWND tray = api.find(NULL, NULL, L"Shell_TrayWnd", NULL), icon = NULL;

    if (!tray) return;
    while ((icon = api.find(tray, icon, L"__wine_tray_icon", NULL)))
        if (api.get_long(icon, GWL_EXSTYLE) & WS_EX_LAYERED) break;
    /* 同一個錯誤還會留下 Wine 自己的小系統匣視窗，裡面是空的 */
    if (!api.find(tray, NULL, L"__wine_tray_icon", NULL) && (api.get_long(tray, GWL_STYLE) & WS_VISIBLE))
        api.show(tray, SW_HIDE);
    if (icon && qt && api.notify(NIM_DELETE, data)) api.post(qt, api.reg(L"TaskbarCreated"), 0, 0);
}

static DWORD WINAPI tray_thread(void *arg)
{
    static NOTIFYICONDATAW data;   /* uID = 0：Qt 固定用這個編號 */
    HMODULE user32 = LoadLibraryW(L"user32.dll"), shell32 = LoadLibraryW(L"shell32.dll"), gdi32 = LoadLibraryW(L"gdi32.dll");
    HANDLE change = INVALID_HANDLE_VALUE;
    BOOL hooked = FALSE;
    int i;

    (void)arg;
#define GET(module, field, name) if (!(api.field = (void *)GetProcAddress(module, name))) return 0
    GET(user32, find, "FindWindowExW"); GET(user32, get_long, "GetWindowLongW"); GET(user32, post, "PostMessageW");
    GET(user32, reg, "RegisterWindowMessageW"); GET(user32, show, "ShowWindowAsync"); GET(user32, visible, "IsWindowVisible");
    GET(user32, rect, "GetWindowRect"); GET(user32, class_name, "GetClassNameW"); GET(user32, get_pid, "GetWindowThreadProcessId");
    GET(user32, icon_info, "GetIconInfo"); GET(user32, get_dc, "GetDC"); GET(user32, release_dc, "ReleaseDC");
    GET(gdi32, bits, "GetDIBits"); GET(gdi32, delete_object, "DeleteObject"); GET(shell32, notify, "Shell_NotifyIconW");
#undef GET
    data.cbSize = sizeof(data);

    if (GetEnvironmentVariableW(L"LINE_TRAY_DIR", tray_dir, MAX_PATH - 1) >= MAX_PATH - 1) tray_dir[0] = 0;
    if (tray_dir[0])
    {
        native_tray = tray_alive();
        for (i = 0; i < 1500 && !(hooked = hook_notify()); i++) Sleep(20);   /* 趕在 LINE 建立圖示之前 */
        if (!hooked) native_tray = FALSE;
        else change = FindFirstChangeNotificationW(tray_dir, FALSE, FILE_NOTIFY_CHANGE_FILE_NAME);
    }
    for (;;)
    {
        if (change == INVALID_HANDLE_VALUE) Sleep(2000);
        else if (WaitForSingleObject(change, 2000) == WAIT_OBJECT_0) FindNextChangeNotification(change);

        data.hWnd = api.find(NULL, NULL, NULL, L"QTrayIconMessageWindow");
        if (hooked)
        {
            BOOL alive = tray_alive();
            if (alive != native_tray && data.hWnd)
            {
                native_tray = alive;
                if (alive) api.notify(NIM_DELETE, &data);
                api.post(data.hWnd, api.reg(L"TaskbarCreated"), 0, 0);   /* 讓 Qt 重新送出圖示，也會更新狀態 */
            }
            run_command(data.hWnd);
        }
        if (!native_tray) repair_wine_icon(data.hWnd, &data);
    }
}

/* line.sh 用 rundll32 psapi.dll,LineShow 叫出已在執行的 LINE 的視窗：直接送出「雙擊系統匣圖示」的通知，
 * 不需要桌面真的有系統匣。結束碼：0 = 視窗已出現，2 = LINE 沒有可以通知的視窗，3 = LINE 沒有回應，4 = 視窗沒有出現 */
struct search { typeof(&GetWindowThreadProcessId) get_pid; typeof(&IsWindowVisible) visible; typeof(&GetWindowLongW) get_long; DWORD pid; BOOL found; };

static BOOL CALLBACK find_window(HWND hwnd, LPARAM param)
{
    struct search *s = (struct search *)param;
    DWORD pid = 0;

    s->get_pid(hwnd, &pid);
    /* 陰影和選單沒有 WS_MINIMIZEBOX，只有真正的 LINE 視窗才有 */
    if (pid == s->pid && s->visible(hwnd) && (s->get_long(hwnd, GWL_STYLE) & WS_MINIMIZEBOX)) s->found = TRUE;
    return !s->found;
}

void CALLBACK LineShow(HWND hwnd, HINSTANCE instance, LPSTR args, int show)
{
    HMODULE user32 = LoadLibraryW(L"user32.dll");
    typeof(&FindWindowExW) find = (void *)GetProcAddress(user32, "FindWindowExW");
    typeof(&PostMessageW) post = (void *)GetProcAddress(user32, "PostMessageW");
    typeof(&SendMessageTimeoutW) send = (void *)GetProcAddress(user32, "SendMessageTimeoutW");
    typeof(&EnumWindows) enum_windows = (void *)GetProcAddress(user32, "EnumWindows");
    struct search s;
    DWORD_PTR result;
    HWND qt = NULL;
    int i;

    (void)hwnd; (void)instance; (void)args; (void)show;
    s.get_pid = (void *)GetProcAddress(user32, "GetWindowThreadProcessId");
    s.visible = (void *)GetProcAddress(user32, "IsWindowVisible");
    s.get_long = (void *)GetProcAddress(user32, "GetWindowLongW");
    s.found = FALSE;
    for (i = 0; i < 40 && !(qt = find(NULL, NULL, NULL, L"QTrayIconMessageWindow")); i++) Sleep(250);   /* 可能才剛啟動 */
    if (!qt) ExitProcess(2);
    if (!send(qt, WM_NULL, 0, 0, SMTO_ABORTIFHUNG, 8000, &result)) ExitProcess(3);
    s.get_pid(qt, &s.pid);
    post(qt, WM_APP + 101, 0, WM_LBUTTONDBLCLK);   /* WM_APP + 101 是 Qt 的系統匣通知訊息 */
    for (i = 0; i < 24 && !s.found; i++)
    {
        Sleep(250);
        enum_windows(find_window, (LPARAM)&s);
    }
    ExitProcess(s.found ? 0 : 4);
}

/* 只有 LINE 主程式有系統匣圖示 */
static BOOL is_line(void)
{
    WCHAR path[MAX_PATH];
    DWORD len = GetModuleFileNameW(NULL, path, MAX_PATH);

    return len >= 9 && len < MAX_PATH && !lstrcmpiW(path + len - 9, L"\\LINE.exe");
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, void *reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH)
    {
        DisableThreadLibraryCalls(instance);
        install_hook();
        if (is_line())
        {
            HANDLE thread = CreateThread(NULL, 0, tray_thread, NULL, 0, NULL);
            if (thread) CloseHandle(thread);
        }
    }
    return TRUE;
}
