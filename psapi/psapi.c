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
 * 2. 鎖定螢幕或睡眠之後，系統匣圖示點了沒反應，LINE 的視窗再也叫不出來。見下面的 tray_thread()。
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

/* 桌面的系統匣消失再出現時（GNOME 鎖定螢幕、睡眠），Wine 的 explorer.exe 會把圖示重新放進面板，但漏了把它
 * 從隱藏的 Shell_TrayWnd 移出來。圖示看得到，Wine 卻認為它不可見，點擊全部被丟掉。
 * 正常放進面板的圖示不會是 Shell_TrayWnd 的子視窗；沒有放進面板的則不會有 WS_EX_LAYERED。兩者同時成立就是壞掉了。
 * 修法是刪掉圖示，再送出 Windows 在工作列重新啟動時會送的 TaskbarCreated，LINE 用的 Qt 就會重新建立一個。 */
static DWORD WINAPI tray_thread(void *arg)
{
    static NOTIFYICONDATAW data;   /* uID = 0：Qt 固定用這個編號 */
    HMODULE user32 = LoadLibraryW(L"user32.dll"), shell32 = LoadLibraryW(L"shell32.dll");
    typeof(&FindWindowExW) find = (void *)GetProcAddress(user32, "FindWindowExW");
    typeof(&GetWindowLongW) get_long = (void *)GetProcAddress(user32, "GetWindowLongW");
    typeof(&PostMessageW) post = (void *)GetProcAddress(user32, "PostMessageW");
    typeof(&RegisterWindowMessageW) reg = (void *)GetProcAddress(user32, "RegisterWindowMessageW");
    typeof(&Shell_NotifyIconW) notify = (void *)GetProcAddress(shell32, "Shell_NotifyIconW");
    typeof(&ShowWindowAsync) show = (void *)GetProcAddress(user32, "ShowWindowAsync");
    HWND tray, icon;

    (void)arg;
    if (!find || !get_long || !show || !post || !reg || !notify) return 0;
    data.cbSize = sizeof(data);
    for (;;)
    {
        Sleep(2000);
        if (!(tray = find(NULL, NULL, L"Shell_TrayWnd", NULL))) continue;
        icon = NULL;
        while ((icon = find(tray, icon, L"__wine_tray_icon", NULL)))
            if (get_long(icon, GWL_EXSTYLE) & WS_EX_LAYERED) break;
        /* 同一個錯誤還會留下 Wine 自己的小系統匣視窗，裡面是空的 */
        if (!find(tray, NULL, L"__wine_tray_icon", NULL) && (get_long(tray, GWL_STYLE) & WS_VISIBLE))
            show(tray, SW_HIDE);
        if (!icon || !(data.hWnd = find(NULL, NULL, NULL, L"QTrayIconMessageWindow"))) continue;
        if (notify(NIM_DELETE, &data)) post(data.hWnd, reg(L"TaskbarCreated"), 0, 0);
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
