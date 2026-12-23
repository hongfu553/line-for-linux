/* SPDX-License-Identifier: GPL-3.0-or-later
 * 測試 psapi.dll：步驟同 Wine bug 61040。不需要 LINE，也不需要登入。結束碼 = 失敗的項目數 */
#include <windows.h>
#include <psapi.h>
#include <stdio.h>
typedef LONG (WINAPI *query_fn)(HANDLE, ULONG, void *, ULONG, ULONG *);
static int failed;
static void check(const char *what, LONG got, LONG want)
{
    printf("%s %s: %08lx\n", got == want ? "ok  " : "FAIL", what, (unsigned long)got);
    if (got != want) failed++;
}
static HANDLE image(const WCHAR *path)
{
    HANDLE f = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    HANDLE x = ReOpenFile(f, FILE_EXECUTE, FILE_SHARE_READ, 0);
    CloseHandle(f);
    return x;
}
int main(void)
{
    query_fn q = (query_fn)(void *)GetProcAddress(GetModuleHandleA("ntdll"), "NtQueryInformationProcess");
    const WCHAR *cmd = L"C:\\windows\\system32\\cmd.exe";
    STARTUPINFOW si = { sizeof(si) };
    PROCESS_INFORMATION pi;
    struct { void *p[6]; } basic;
    PROCESS_MEMORY_COUNTERS mem;
    WCHAR self[MAX_PATH], line[] = L"cmd.exe /c pause";
    HANDLE me, other, in, limited;
    ULONG n = 0xdeadbeef;

    GetModuleFileNameW(NULL, self, MAX_PATH);
    me = image(self); other = image(cmd);
    in = me;
    check("own image", q(GetCurrentProcess(), 44, &in, sizeof(in), &n), 0);
    check("handle untouched", in == me, 1);
    check("length zero", n, 0);
    in = other;
    check("other file", q(GetCurrentProcess(), 44, &in, sizeof(in), &n), 0xC0000001);
    check("bad size", q(GetCurrentProcess(), 44, &in, 4, &n), 0xC0000004);
    check("bad handle", (in = NULL, q(GetCurrentProcess(), 44, &in, sizeof(in), &n)), 0xC0000001);
    check("class 0 still works", q(GetCurrentProcess(), 0, &basic, sizeof(basic), &n), 0);
    check("bogus class", q(GetCurrentProcess(), 9999, &in, sizeof(in), &n), 0xC0000003);
    if (CreateProcessW(cmd, line, NULL, NULL, FALSE, CREATE_SUSPENDED, NULL, NULL, &si, &pi))
    {
        limited = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pi.dwProcessId);
        in = other; check("child image", q(pi.hProcess, 44, &in, sizeof(in), &n), 0);
        in = other; check("child image, limited handle", q(limited, 44, &in, sizeof(in), &n), 0);
        in = me;    check("child, wrong image", q(pi.hProcess, 44, &in, sizeof(in), &n), 0xC0000001);
        TerminateProcess(pi.hProcess, 0);
    }
    else check("start child", 0, 1);
    check("psapi forwarder", GetProcessMemoryInfo(GetCurrentProcess(), &mem, sizeof(mem)), 1);
    return failed;
}
