/* bnclick.exe – presses Play in the Battle.net window (WoW Forever Launcher).
   Usage: bnclick.exe [enter|click]   Runs inside the Battle.net Wine prefix. */
typedef void *HWND; typedef int BOOL; typedef unsigned short WCHAR; typedef unsigned long DWORD;
typedef unsigned long long UINT_PTR; typedef long long LONG_PTR;
typedef struct { long left, top, right, bottom; } RECT;
typedef BOOL (__stdcall *ENUMPROC)(HWND, LONG_PTR);
__declspec(dllimport) BOOL __stdcall EnumWindows(ENUMPROC, LONG_PTR);
__declspec(dllimport) BOOL __stdcall EnumChildWindows(HWND, ENUMPROC, LONG_PTR);
__declspec(dllimport) int  __stdcall GetWindowTextW(HWND, WCHAR *, int);
__declspec(dllimport) int  __stdcall GetClassNameW(HWND, WCHAR *, int);
__declspec(dllimport) BOOL __stdcall IsWindowVisible(HWND);
__declspec(dllimport) BOOL __stdcall IsIconic(HWND);
__declspec(dllimport) BOOL __stdcall GetClientRect(HWND, RECT *);
__declspec(dllimport) BOOL __stdcall ShowWindow(HWND, int);
__declspec(dllimport) BOOL __stdcall SetForegroundWindow(HWND);
__declspec(dllimport) BOOL __stdcall BringWindowToTop(HWND);
__declspec(dllimport) void __stdcall keybd_event(unsigned char, unsigned char, DWORD, UINT_PTR);
__declspec(dllimport) BOOL __stdcall PostMessageW(HWND, unsigned, UINT_PTR, LONG_PTR);
__declspec(dllimport) void __stdcall Sleep(DWORD);
__declspec(dllimport) void __stdcall ExitProcess(unsigned);
__declspec(dllimport) WCHAR * __stdcall GetCommandLineW(void);
__declspec(dllimport) void * __stdcall GetStdHandle(DWORD);
__declspec(dllimport) BOOL __stdcall WriteFile(void *, const void *, DWORD, DWORD *, void *);

static void say(const char *s) { DWORD n = 0, l = 0; while (s[l]) l++;
    WriteFile(GetStdHandle((DWORD)-11), s, l, &n, 0); WriteFile(GetStdHandle((DWORD)-11), "\n", 1, &n, 0); }
static int eq(const WCHAR *a, const char *b) { while (*a && *b && *a == (WCHAR)*b) { a++; b++; } return *a == 0 && *b == 0; }
static int has(const WCHAR *a, const char *b) { for (; *a; a++) { const WCHAR *p = a; const char *q = b;
    while (*p && *q && *p == (WCHAR)*q) { p++; q++; } if (!*q) return 1; } return 0; }

static HWND found, render;
static BOOL __stdcall top(HWND h, LONG_PTR unused) {
    WCHAR t[128]; RECT r;
    if (!IsWindowVisible(h) || GetWindowTextW(h, t, 128) <= 0 || !eq(t, "Battle.net")) return 1;
    if (!GetClientRect(h, &r) || r.right < 600 || r.bottom < 400) return 1;   /* not the login splash */
    found = h; return 0;
}
static BOOL __stdcall child(HWND h, LONG_PTR unused) {
    WCHAR c[64]; if (GetClassNameW(h, c, 64) > 0 && has(c, "RenderWidgetHost")) { render = h; return 0; } return 1;
}

void start(void) {
    int click = has(GetCommandLineW(), "click"), i;
    for (i = 0; i < 90 && !found; i++) { EnumWindows(top, 0); if (!found) Sleep(1000); }
    if (!found) { say("bnclick: Battle.net window not found"); ExitProcess(1); }
    Sleep(4000);                                     /* let the game page settle */
    if (IsIconic(found)) ShowWindow(found, 9);       /* SW_RESTORE */
    SetForegroundWindow(found); BringWindowToTop(found); Sleep(800);
    if (!click) {
        keybd_event(0x0D, 0x1C, 0, 0); Sleep(60); keybd_event(0x0D, 0x1C, 2, 0);   /* Enter */
        say("bnclick: pressed Enter on Battle.net");
    } else {
        RECT r; HWND w; LONG_PTR xy;
        render = 0; EnumChildWindows(found, child, 0);
        w = render ? render : found; GetClientRect(w, &r);
        xy = (LONG_PTR)((175 & 0xffff) | (((r.bottom - 108) & 0xffff) << 16));     /* Play: bottom-left */
        PostMessageW(w, 0x0200, 0, xy); Sleep(80);                                 /* WM_MOUSEMOVE */
        PostMessageW(w, 0x0201, 1, xy); Sleep(80);                                 /* WM_LBUTTONDOWN */
        PostMessageW(w, 0x0202, 0, xy);                                            /* WM_LBUTTONUP */
        say(render ? "bnclick: clicked Play (render widget)" : "bnclick: clicked Play (main window)");
    }
    ExitProcess(0);
}
