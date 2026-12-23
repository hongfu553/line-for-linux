/* SPDX-License-Identifier: GPL-3.0-or-later
 * Copyright (C) 2026 hongfu553
 *
 * 補上 Wine 還沒實作的 NtQueryInformationProcess(ProcessImageFileMapping)，讓 LINE 26.7 能打開聊天圖片。
 *
 * LINE 的圖片檢視器、通話和更新程式是獨立的行程，用 named pipe 連回 LINE。LINE 26.7 會用這個查詢確認
 * 連進來的行程真的是那個執行檔；Wine 回答「不支援」，LINE 就中斷連線，點圖片完全沒有反應。
 * 見 https://bugs.winehq.org/show_bug.cgi?id=61040
 *
 * LINE.exe 一啟動就會載入 psapi.dll，而它的函式全部只是 kernel32 的別名（見 psapi.def），所以拿它當載體最單純。
 * 這個 DLL 只放在 LINE 自己的 prefix 裡。Wine 本身支援這個查詢之後，會自動直接使用 Wine 的結果。
 *
 * 行為和 Windows 相同：傳入檔案 handle，是該行程的執行檔 → STATUS_SUCCESS，不是 → STATUS_UNSUCCESSFUL。
 */
#include <windows.h>
#include <winternl.h>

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

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, void *reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH)
    {
        DisableThreadLibraryCalls(instance);
        install_hook();
    }
    return TRUE;
}
