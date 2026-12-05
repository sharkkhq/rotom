// src/win32_api.asm — Layer 1 (Windows ARM64): Unified PE32+ Imports (KERNEL32, USER32, GDI32)
// Target: aapcs64 (binary-identical calling convention to win64_a64 on Windows 11 ARM64).
// Dependencies: Layer 0 (abi.asm)
// Emits 0 bytes on import; caller emits .text, iat, idt, and rdata regions explicitly.

import "../abi.asm" as abi

// ============================================================================
// Win32 Constants & Structs (64-bit)
// ============================================================================

WIN_STD_OUTPUT_HANDLE = -11
WIN_STD_ERROR_HANDLE  = -12
WIN_INVALID_HANDLE    = -1

WIN_GENERIC_READ      = 0x80000000
WIN_GENERIC_WRITE     = 0x40000000
WIN_FILE_SHARE_READ   = 0x00000001
WIN_FILE_SHARE_WRITE  = 0x00000002
WIN_OPEN_EXISTING     = 3
WIN_FILE_ATTR_NORMAL  = 0x00000080

WIN_MEM_COMMIT        = 0x00001000
WIN_MEM_RESERVE       = 0x00002000
WIN_MEM_RELEASE       = 0x00008000
WIN_PAGE_READWRITE    = 0x04

WIN_WAIT_OBJECT_0     = 0
WIN_WAIT_TIMEOUT      = 258
WIN_QS_ALLINPUT       = 0x04FF

WIN_EXTENDED_STARTUPINFO_PRESENT      = 0x00080000
WIN_PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE = 0x00020016

// Window styles & extended styles
WIN_WS_POPUP          = 0x80000000
WIN_WS_VISIBLE        = 0x10000000
WIN_WS_SYSMENU        = 0x00080000
WIN_WS_MINIMIZEBOX    = 0x00020000
WIN_WS_MAXIMIZEBOX    = 0x00010000
WIN_WS_EX_LAYERED     = 0x00080000
WIN_WS_EX_APPWINDOW   = 0x00040000

WIN_CS_VREDRAW        = 0x0001
WIN_CS_HREDRAW        = 0x0002
WIN_CS_DBLCLKS        = 0x0008

WIN_SW_HIDE           = 0
WIN_SW_SHOWNORMAL     = 1
WIN_SW_MAXIMIZE       = 3
WIN_SW_SHOW           = 5
WIN_SW_MINIMIZE       = 6
WIN_SW_RESTORE        = 9

WIN_SWP_NOMOVE        = 0x0002
WIN_SWP_NOZORDER      = 0x0004
WIN_SWP_NOACTIVATE    = 0x0010

WIN_DPI_AWARENESS_CONTEXT_PM_V2 = -4
WIN_DEFAULT_DPI       = 96

WIN_GWLP_USERDATA     = -21
WIN_SM_CXSCREEN       = 0
WIN_SM_CYSCREEN       = 1

// Standard cursor IDs
WIN_IDC_ARROW         = 32512
WIN_IDC_IBEAM         = 32513
WIN_IDC_SIZENWSE      = 32642
WIN_IDC_SIZENESW      = 32643
WIN_IDC_SIZEWE        = 32644
WIN_IDC_SIZENS        = 32645
WIN_IDC_HAND          = 32649

// Window messages
WIN_WM_DESTROY        = 0x0002
WIN_WM_SIZE           = 0x0005
WIN_WM_SETFOCUS       = 0x0007
WIN_WM_KILLFOCUS      = 0x0008
WIN_WM_CLOSE          = 0x0010
WIN_WM_QUIT           = 0x0012
WIN_WM_SETCURSOR      = 0x0020
WIN_WM_NCCREATE       = 0x0081
WIN_WM_NCLBUTTONDOWN  = 0x00A1
WIN_WM_KEYDOWN        = 0x0100
WIN_WM_KEYUP          = 0x0101
WIN_WM_CHAR           = 0x0102
WIN_WM_SYSKEYDOWN     = 0x0104
WIN_WM_SYSKEYUP       = 0x0105
WIN_WM_MOUSEMOVE      = 0x0200
WIN_WM_LBUTTONDOWN    = 0x0201
WIN_WM_LBUTTONUP      = 0x0202
WIN_WM_LBUTTONDBLCLK  = 0x0203
WIN_WM_RBUTTONDOWN    = 0x0204
WIN_WM_RBUTTONUP      = 0x0205
WIN_WM_MBUTTONDOWN    = 0x0207
WIN_WM_MBUTTONUP      = 0x0208
WIN_WM_MOUSEWHEEL     = 0x020A
WIN_WM_DPICHANGED     = 0x02E0

WIN_HTCLIENT          = 1
WIN_HTCAPTION         = 2

WIN_PM_REMOVE         = 0x0001
WIN_ULW_ALPHA         = 0x00000002
WIN_DIB_RGB_COLORS    = 0
WIN_BI_RGB            = 0

// Virtual key codes for modifier probing
WIN_VK_SHIFT          = 0x10
WIN_VK_CONTROL        = 0x11
WIN_VK_MENU           = 0x12
WIN_VK_CAPITAL        = 0x14

// 64-bit Win32 structs
struct WinRect
    left:   i32
    top:    i32
    right:  i32
    bottom: i32
end
assert WinRect.SIZE == 16

struct WinPoint
    x: i32
    y: i32
end
assert WinPoint.SIZE == 8

struct WinSize
    cx: i32
    cy: i32
end
assert WinSize.SIZE == 8

struct WinMsg
    hwnd:    u64
    message: u32
    _pad0:   u32
    wParam:  u64
    lParam:  u64
    time:    u32
    pt_x:    i32
    pt_y:    i32
    _pad1:   u32
end
assert WinMsg.SIZE == 48

struct WinWndClassExA
    cbSize:        u32
    style:         u32
    lpfnWndProc:   u64
    cbClsExtra:    i32
    cbWndExtra:    i32
    hInstance:     u64
    hIcon:         u64
    hCursor:       u64
    hbrBackground: u64
    lpszMenuName:  u64
    lpszClassName: u64
    hIconSm:       u64
end
assert WinWndClassExA.SIZE == 80

struct WinBitmapInfoHeader
    biSize:          u32
    biWidth:         i32
    biHeight:        i32
    biPlanes:        u16
    biBitCount:      u16
    biCompression:   u32
    biSizeImage:     u32
    biXPelsPerMeter: i32
    biYPelsPerMeter: i32
    biClrUsed:       u32
    biClrImportant:  u32
end
assert WinBitmapInfoHeader.SIZE == 40

struct WinProcessInfo
    hProcess:    u64
    hThread:     u64
    dwProcessId: u32
    dwThreadId:  u32
end
assert WinProcessInfo.SIZE == 24

struct WinStartupInfoExA
    cb:              u32
    _pad0:           u32
    lpReserved:      u64
    lpDesktop:       u64
    lpTitle:         u64
    dwX:             u32
    dwY:             u32
    dwXSize:         u32
    dwYSize:         u32
    dwXCountChars:   u32
    dwYCountChars:   u32
    dwFillAttribute: u32
    dwFlags:         u32
    wShowWindow:     u16
    cbReserved2:     u16
    _pad1:           u32
    lpReserved2:     u64
    hStdInput:       u64
    hStdOutput:      u64
    hStdError:       u64
    lpAttributeList: u64
end
assert WinStartupInfoExA.SIZE == 112
assert WinStartupInfoExA.lpAttributeList == 104

// ============================================================================
// Trampoline Text Region (AArch64 PE32+ indirect IAT calls)
// ============================================================================

region text, align=16

// ---- KERNEL32.dll ----
align 4
k32_GetModuleHandleA:
    addr x16, iat_GetModuleHandleA
    ldr  x16, [x16]
    br   x16

align 4
k32_GetCommandLineA:
    addr x16, iat_GetCommandLineA
    ldr  x16, [x16]
    br   x16

align 4
k32_GetTickCount64:
    addr x16, iat_GetTickCount64
    ldr  x16, [x16]
    br   x16

align 4
k32_VirtualAlloc:
    addr x16, iat_VirtualAlloc
    ldr  x16, [x16]
    br   x16

align 4
k32_VirtualFree:
    addr x16, iat_VirtualFree
    ldr  x16, [x16]
    br   x16

align 4
k32_CreateFileA:
    addr x16, iat_CreateFileA
    ldr  x16, [x16]
    br   x16

align 4
k32_GetFileSizeEx:
    addr x16, iat_GetFileSizeEx
    ldr  x16, [x16]
    br   x16

align 4
k32_ReadFile:
    addr x16, iat_ReadFile
    ldr  x16, [x16]
    br   x16

align 4
k32_WriteFile:
    addr x16, iat_WriteFile
    ldr  x16, [x16]
    br   x16

align 4
k32_CloseHandle:
    addr x16, iat_CloseHandle
    ldr  x16, [x16]
    br   x16

align 4
k32_CreatePipe:
    addr x16, iat_CreatePipe
    ldr  x16, [x16]
    br   x16

align 4
k32_PeekNamedPipe:
    addr x16, iat_PeekNamedPipe
    ldr  x16, [x16]
    br   x16

align 4
k32_InitializeProcThreadAttributeList:
    addr x16, iat_InitializeProcThreadAttributeList
    ldr  x16, [x16]
    br   x16

align 4
k32_UpdateProcThreadAttribute:
    addr x16, iat_UpdateProcThreadAttribute
    ldr  x16, [x16]
    br   x16

align 4
k32_DeleteProcThreadAttributeList:
    addr x16, iat_DeleteProcThreadAttributeList
    ldr  x16, [x16]
    br   x16

align 4
k32_CreatePseudoConsole:
    addr x16, iat_CreatePseudoConsole
    ldr  x16, [x16]
    br   x16

align 4
k32_ResizePseudoConsole:
    addr x16, iat_ResizePseudoConsole
    ldr  x16, [x16]
    br   x16

align 4
k32_ClosePseudoConsole:
    addr x16, iat_ClosePseudoConsole
    ldr  x16, [x16]
    br   x16

align 4
k32_CreateProcessA:
    addr x16, iat_CreateProcessA
    ldr  x16, [x16]
    br   x16

align 4
k32_WaitForSingleObject:
    addr x16, iat_WaitForSingleObject
    ldr  x16, [x16]
    br   x16

align 4
k32_TerminateProcess:
    addr x16, iat_TerminateProcess
    ldr  x16, [x16]
    br   x16

align 4
k32_ExitProcess:
    addr x16, iat_ExitProcess
    ldr  x16, [x16]
    br   x16

align 4
k32_GetStdHandle:
    addr x16, iat_GetStdHandle
    ldr  x16, [x16]
    br   x16

align 4
k32_Sleep:
    addr x16, iat_Sleep
    ldr  x16, [x16]
    br   x16

align 4
k32_GetEnvironmentVariableA:
    addr x16, iat_GetEnvironmentVariableA
    ldr  x16, [x16]
    br   x16

align 4
k32_SearchPathA:
    addr x16, iat_SearchPathA
    ldr  x16, [x16]
    br   x16

align 4
k32_GetFileAttributesA:
    addr x16, iat_GetFileAttributesA
    ldr  x16, [x16]
    br   x16

// ---- USER32.dll ----
align 4
u32_SetProcessDPIAware:
    addr x16, iat_SetProcessDPIAware
    ldr  x16, [x16]
    br   x16

align 4
u32_SetProcessDpiAwarenessContext:
    addr x16, iat_SetProcessDpiAwarenessContext
    ldr  x16, [x16]
    br   x16

align 4
u32_GetDpiForSystem:
    addr x16, iat_GetDpiForSystem
    ldr  x16, [x16]
    br   x16

align 4
u32_GetDpiForWindow:
    addr x16, iat_GetDpiForWindow
    ldr  x16, [x16]
    br   x16

align 4
u32_SetWindowPos:
    addr x16, iat_SetWindowPos
    ldr  x16, [x16]
    br   x16

align 4
u32_RegisterClassExA:
    addr x16, iat_RegisterClassExA
    ldr  x16, [x16]
    br   x16

align 4
u32_CreateWindowExA:
    addr x16, iat_CreateWindowExA
    ldr  x16, [x16]
    br   x16

align 4
u32_DestroyWindow:
    addr x16, iat_DestroyWindow
    ldr  x16, [x16]
    br   x16

align 4
u32_ShowWindow:
    addr x16, iat_ShowWindow
    ldr  x16, [x16]
    br   x16

align 4
u32_SetWindowTextA:
    addr x16, iat_SetWindowTextA
    ldr  x16, [x16]
    br   x16

align 4
u32_GetWindowRect:
    addr x16, iat_GetWindowRect
    ldr  x16, [x16]
    br   x16

align 4
u32_GetClientRect:
    addr x16, iat_GetClientRect
    ldr  x16, [x16]
    br   x16

align 4
u32_MoveWindow:
    addr x16, iat_MoveWindow
    ldr  x16, [x16]
    br   x16

align 4
u32_PeekMessageA:
    addr x16, iat_PeekMessageA
    ldr  x16, [x16]
    br   x16

align 4
u32_MsgWaitForMultipleObjects:
    addr x16, iat_MsgWaitForMultipleObjects
    ldr  x16, [x16]
    br   x16

align 4
u32_TranslateMessage:
    addr x16, iat_TranslateMessage
    ldr  x16, [x16]
    br   x16

align 4
u32_DispatchMessageA:
    addr x16, iat_DispatchMessageA
    ldr  x16, [x16]
    br   x16

align 4
u32_DefWindowProcA:
    addr x16, iat_DefWindowProcA
    ldr  x16, [x16]
    br   x16

align 4
u32_PostQuitMessage:
    addr x16, iat_PostQuitMessage
    ldr  x16, [x16]
    br   x16

align 4
u32_SendMessageA:
    addr x16, iat_SendMessageA
    ldr  x16, [x16]
    br   x16

align 4
u32_SetWindowLongPtrA:
    addr x16, iat_SetWindowLongPtrA
    ldr  x16, [x16]
    br   x16

align 4
u32_GetWindowLongPtrA:
    addr x16, iat_GetWindowLongPtrA
    ldr  x16, [x16]
    br   x16

align 4
u32_LoadCursorA:
    addr x16, iat_LoadCursorA
    ldr  x16, [x16]
    br   x16

align 4
u32_SetCursor:
    addr x16, iat_SetCursor
    ldr  x16, [x16]
    br   x16

align 4
u32_GetKeyState:
    addr x16, iat_GetKeyState
    ldr  x16, [x16]
    br   x16

align 4
u32_GetDC:
    addr x16, iat_GetDC
    ldr  x16, [x16]
    br   x16

align 4
u32_ReleaseDC:
    addr x16, iat_ReleaseDC
    ldr  x16, [x16]
    br   x16

align 4
u32_UpdateLayeredWindow:
    addr x16, iat_UpdateLayeredWindow
    ldr  x16, [x16]
    br   x16

align 4
u32_SetCapture:
    addr x16, iat_SetCapture
    ldr  x16, [x16]
    br   x16

align 4
u32_ReleaseCapture:
    addr x16, iat_ReleaseCapture
    ldr  x16, [x16]
    br   x16

align 4
u32_GetCursorPos:
    addr x16, iat_GetCursorPos
    ldr  x16, [x16]
    br   x16

align 4
u32_IsZoomed:
    addr x16, iat_IsZoomed
    ldr  x16, [x16]
    br   x16

align 4
u32_GetSystemMetrics:
    addr x16, iat_GetSystemMetrics
    ldr  x16, [x16]
    br   x16

// ---- GDI32.dll ----
align 4
gdi_CreateCompatibleDC:
    addr x16, iat_CreateCompatibleDC
    ldr  x16, [x16]
    br   x16

align 4
gdi_DeleteDC:
    addr x16, iat_DeleteDC
    ldr  x16, [x16]
    br   x16

align 4
gdi_CreateDIBSection:
    addr x16, iat_CreateDIBSection
    ldr  x16, [x16]
    br   x16

align 4
gdi_SelectObject:
    addr x16, iat_SelectObject
    ldr  x16, [x16]
    br   x16

align 4
gdi_DeleteObject:
    addr x16, iat_DeleteObject
    ldr  x16, [x16]
    br   x16

// ---- Thin Windows VirtualAlloc / VirtualFree / Tick wrappers for Rotom core ----
align 4
win_mmap_anon:
    stp  x29, x30, [sp, -16]!
    mov  x29, sp
    mov  x1, x0                         // dwSize
    mov  x0, 0                          // lpAddress = NULL
    mov  x2, WIN_MEM_COMMIT | WIN_MEM_RESERVE
    mov  x3, WIN_PAGE_READWRITE
    bl   k32_VirtualAlloc
    cbnz x0, .ok
    mov  x0, -abi.ENOMEM
.ok:
    ldp  x29, x30, [sp], 16
    ret

align 4
win_munmap:
    cbz  x0, .done
    mov  x1, 0                          // dwSize = 0 for MEM_RELEASE
    mov  x2, WIN_MEM_RELEASE
    b    k32_VirtualFree
.done:
    mov  x0, 0
    ret

align 4
win_now_mono_ms:
    b    k32_GetTickCount64

end

// ============================================================================
// PE32+ Import Address Table (IAT), Import Directory Table (IDT) & Hint/Names
// ============================================================================

region iat, align=8
iat_k32_start:
iat_GetModuleHandleA:                  qword hn_GetModuleHandleA
iat_GetCommandLineA:                   qword hn_GetCommandLineA
iat_GetTickCount64:                    qword hn_GetTickCount64
iat_VirtualAlloc:                      qword hn_VirtualAlloc
iat_VirtualFree:                       qword hn_VirtualFree
iat_CreateFileA:                       qword hn_CreateFileA
iat_GetFileSizeEx:                     qword hn_GetFileSizeEx
iat_ReadFile:                          qword hn_ReadFile
iat_WriteFile:                         qword hn_WriteFile
iat_CloseHandle:                       qword hn_CloseHandle
iat_CreatePipe:                        qword hn_CreatePipe
iat_PeekNamedPipe:                     qword hn_PeekNamedPipe
iat_InitializeProcThreadAttributeList: qword hn_InitializeProcThreadAttributeList
iat_UpdateProcThreadAttribute:         qword hn_UpdateProcThreadAttribute
iat_DeleteProcThreadAttributeList:     qword hn_DeleteProcThreadAttributeList
iat_CreatePseudoConsole:               qword hn_CreatePseudoConsole
iat_ResizePseudoConsole:               qword hn_ResizePseudoConsole
iat_ClosePseudoConsole:                qword hn_ClosePseudoConsole
iat_CreateProcessA:                    qword hn_CreateProcessA
iat_WaitForSingleObject:               qword hn_WaitForSingleObject
iat_TerminateProcess:                  qword hn_TerminateProcess
iat_ExitProcess:                       qword hn_ExitProcess
iat_GetStdHandle:                      qword hn_GetStdHandle
iat_Sleep:                             qword hn_Sleep
iat_GetEnvironmentVariableA:           qword hn_GetEnvironmentVariableA
iat_SearchPathA:                       qword hn_SearchPathA
iat_GetFileAttributesA:                qword hn_GetFileAttributesA
                                       qword 0

iat_u32_start:
iat_SetProcessDPIAware:                qword hn_SetProcessDPIAware
iat_SetProcessDpiAwarenessContext:     qword hn_SetProcessDpiAwarenessContext
iat_GetDpiForSystem:                   qword hn_GetDpiForSystem
iat_GetDpiForWindow:                   qword hn_GetDpiForWindow
iat_SetWindowPos:                      qword hn_SetWindowPos
iat_RegisterClassExA:                  qword hn_RegisterClassExA
iat_CreateWindowExA:                   qword hn_CreateWindowExA
iat_DestroyWindow:                     qword hn_DestroyWindow
iat_ShowWindow:                        qword hn_ShowWindow
iat_SetWindowTextA:                    qword hn_SetWindowTextA
iat_GetWindowRect:                     qword hn_GetWindowRect
iat_GetClientRect:                     qword hn_GetClientRect
iat_MoveWindow:                        qword hn_MoveWindow
iat_PeekMessageA:                      qword hn_PeekMessageA
iat_MsgWaitForMultipleObjects:         qword hn_MsgWaitForMultipleObjects
iat_TranslateMessage:                  qword hn_TranslateMessage
iat_DispatchMessageA:                  qword hn_DispatchMessageA
iat_DefWindowProcA:                    qword hn_DefWindowProcA
iat_PostQuitMessage:                   qword hn_PostQuitMessage
iat_SendMessageA:                      qword hn_SendMessageA
iat_SetWindowLongPtrA:                 qword hn_SetWindowLongPtrA
iat_GetWindowLongPtrA:                 qword hn_GetWindowLongPtrA
iat_LoadCursorA:                       qword hn_LoadCursorA
iat_SetCursor:                         qword hn_SetCursor
iat_GetKeyState:                       qword hn_GetKeyState
iat_GetDC:                             qword hn_GetDC
iat_ReleaseDC:                         qword hn_ReleaseDC
iat_UpdateLayeredWindow:               qword hn_UpdateLayeredWindow
iat_SetCapture:                        qword hn_SetCapture
iat_ReleaseCapture:                    qword hn_ReleaseCapture
iat_GetCursorPos:                      qword hn_GetCursorPos
iat_IsZoomed:                          qword hn_IsZoomed
iat_GetSystemMetrics:                  qword hn_GetSystemMetrics
                                       qword 0

iat_gdi_start:
iat_CreateCompatibleDC:                qword hn_CreateCompatibleDC
iat_DeleteDC:                          qword hn_DeleteDC
iat_CreateDIBSection:                  qword hn_CreateDIBSection
iat_SelectObject:                      qword hn_SelectObject
iat_DeleteObject:                      qword hn_DeleteObject
                                       qword 0
end

region idt, align=4
    dword ilt_k32, 0, 0, dll_k32, iat_k32_start
    dword ilt_u32, 0, 0, dll_u32, iat_u32_start
    dword ilt_gdi, 0, 0, dll_gdi, iat_gdi_start
end

region rdata, align=8
ilt_k32:
    qword hn_GetModuleHandleA, hn_GetCommandLineA, hn_GetTickCount64
    qword hn_VirtualAlloc, hn_VirtualFree, hn_CreateFileA, hn_GetFileSizeEx
    qword hn_ReadFile, hn_WriteFile, hn_CloseHandle, hn_CreatePipe
    qword hn_PeekNamedPipe, hn_InitializeProcThreadAttributeList
    qword hn_UpdateProcThreadAttribute, hn_DeleteProcThreadAttributeList
    qword hn_CreatePseudoConsole, hn_ResizePseudoConsole, hn_ClosePseudoConsole
    qword hn_CreateProcessA, hn_WaitForSingleObject, hn_TerminateProcess
    qword hn_ExitProcess, hn_GetStdHandle, hn_Sleep, hn_GetEnvironmentVariableA
    qword hn_SearchPathA, hn_GetFileAttributesA
    qword 0

ilt_u32:
    qword hn_SetProcessDPIAware, hn_SetProcessDpiAwarenessContext
    qword hn_GetDpiForSystem, hn_GetDpiForWindow, hn_SetWindowPos
    qword hn_RegisterClassExA, hn_CreateWindowExA
    qword hn_DestroyWindow, hn_ShowWindow, hn_SetWindowTextA
    qword hn_GetWindowRect, hn_GetClientRect, hn_MoveWindow
    qword hn_PeekMessageA, hn_MsgWaitForMultipleObjects, hn_TranslateMessage
    qword hn_DispatchMessageA, hn_DefWindowProcA, hn_PostQuitMessage
    qword hn_SendMessageA, hn_SetWindowLongPtrA, hn_GetWindowLongPtrA
    qword hn_LoadCursorA, hn_SetCursor, hn_GetKeyState, hn_GetDC, hn_ReleaseDC
    qword hn_UpdateLayeredWindow, hn_SetCapture, hn_ReleaseCapture
    qword hn_GetCursorPos, hn_IsZoomed, hn_GetSystemMetrics
    qword 0

ilt_gdi:
    qword hn_CreateCompatibleDC, hn_DeleteDC, hn_CreateDIBSection
    qword hn_SelectObject, hn_DeleteObject
    qword 0

dll_k32: cstr "KERNEL32.dll"
dll_u32: cstr "USER32.dll"
dll_gdi: cstr "GDI32.dll"

align 2
hn_GetModuleHandleA:                  word 0
    cstr "GetModuleHandleA"
align 2
hn_GetCommandLineA:                   word 0
    cstr "GetCommandLineA"
align 2
hn_GetTickCount64:                    word 0
    cstr "GetTickCount64"
align 2
hn_VirtualAlloc:                      word 0
    cstr "VirtualAlloc"
align 2
hn_VirtualFree:                       word 0
    cstr "VirtualFree"
align 2
hn_CreateFileA:                       word 0
    cstr "CreateFileA"
align 2
hn_GetFileSizeEx:                     word 0
    cstr "GetFileSizeEx"
align 2
hn_ReadFile:                          word 0
    cstr "ReadFile"
align 2
hn_WriteFile:                         word 0
    cstr "WriteFile"
align 2
hn_CloseHandle:                       word 0
    cstr "CloseHandle"
align 2
hn_CreatePipe:                        word 0
    cstr "CreatePipe"
align 2
hn_PeekNamedPipe:                     word 0
    cstr "PeekNamedPipe"
align 2
hn_InitializeProcThreadAttributeList: word 0
    cstr "InitializeProcThreadAttributeList"
align 2
hn_UpdateProcThreadAttribute:         word 0
    cstr "UpdateProcThreadAttribute"
align 2
hn_DeleteProcThreadAttributeList:     word 0
    cstr "DeleteProcThreadAttributeList"
align 2
hn_CreatePseudoConsole:               word 0
    cstr "CreatePseudoConsole"
align 2
hn_ResizePseudoConsole:               word 0
    cstr "ResizePseudoConsole"
align 2
hn_ClosePseudoConsole:                word 0
    cstr "ClosePseudoConsole"
align 2
hn_CreateProcessA:                    word 0
    cstr "CreateProcessA"
align 2
hn_WaitForSingleObject:               word 0
    cstr "WaitForSingleObject"
align 2
hn_TerminateProcess:                  word 0
    cstr "TerminateProcess"
align 2
hn_ExitProcess:                       word 0
    cstr "ExitProcess"
align 2
hn_GetStdHandle:                      word 0
    cstr "GetStdHandle"
align 2
hn_Sleep:                             word 0
    cstr "Sleep"
align 2
hn_GetEnvironmentVariableA:           word 0
    cstr "GetEnvironmentVariableA"
align 2
hn_SearchPathA:                       word 0
    cstr "SearchPathA"
align 2
hn_GetFileAttributesA:                word 0
    cstr "GetFileAttributesA"

align 2
hn_SetProcessDPIAware:                word 0
    cstr "SetProcessDPIAware"
align 2
hn_SetProcessDpiAwarenessContext:     word 0
    cstr "SetProcessDpiAwarenessContext"
align 2
hn_GetDpiForSystem:                   word 0
    cstr "GetDpiForSystem"
align 2
hn_GetDpiForWindow:                   word 0
    cstr "GetDpiForWindow"
align 2
hn_SetWindowPos:                      word 0
    cstr "SetWindowPos"
align 2
hn_RegisterClassExA:                  word 0
    cstr "RegisterClassExA"
align 2
hn_CreateWindowExA:                   word 0
    cstr "CreateWindowExA"
align 2
hn_DestroyWindow:                     word 0
    cstr "DestroyWindow"
align 2
hn_ShowWindow:                        word 0
    cstr "ShowWindow"
align 2
hn_SetWindowTextA:                    word 0
    cstr "SetWindowTextA"
align 2
hn_GetWindowRect:                     word 0
    cstr "GetWindowRect"
align 2
hn_GetClientRect:                     word 0
    cstr "GetClientRect"
align 2
hn_MoveWindow:                        word 0
    cstr "MoveWindow"
align 2
hn_PeekMessageA:                      word 0
    cstr "PeekMessageA"
align 2
hn_MsgWaitForMultipleObjects:         word 0
    cstr "MsgWaitForMultipleObjects"
align 2
hn_TranslateMessage:                  word 0
    cstr "TranslateMessage"
align 2
hn_DispatchMessageA:                  word 0
    cstr "DispatchMessageA"
align 2
hn_DefWindowProcA:                    word 0
    cstr "DefWindowProcA"
align 2
hn_PostQuitMessage:                   word 0
    cstr "PostQuitMessage"
align 2
hn_SendMessageA:                      word 0
    cstr "SendMessageA"
align 2
hn_SetWindowLongPtrA:                 word 0
    cstr "SetWindowLongPtrA"
align 2
hn_GetWindowLongPtrA:                 word 0
    cstr "GetWindowLongPtrA"
align 2
hn_LoadCursorA:                       word 0
    cstr "LoadCursorA"
align 2
hn_SetCursor:                         word 0
    cstr "SetCursor"
align 2
hn_GetKeyState:                       word 0
    cstr "GetKeyState"
align 2
hn_GetDC:                             word 0
    cstr "GetDC"
align 2
hn_ReleaseDC:                         word 0
    cstr "ReleaseDC"
align 2
hn_UpdateLayeredWindow:               word 0
    cstr "UpdateLayeredWindow"
align 2
hn_SetCapture:                        word 0
    cstr "SetCapture"
align 2
hn_ReleaseCapture:                    word 0
    cstr "ReleaseCapture"
align 2
hn_GetCursorPos:                      word 0
    cstr "GetCursorPos"
align 2
hn_IsZoomed:                          word 0
    cstr "IsZoomed"
align 2
hn_GetSystemMetrics:                  word 0
    cstr "GetSystemMetrics"

align 2
hn_CreateCompatibleDC:                word 0
    cstr "CreateCompatibleDC"
align 2
hn_DeleteDC:                          word 0
    cstr "DeleteDC"
align 2
hn_CreateDIBSection:                  word 0
    cstr "CreateDIBSection"
align 2
hn_SelectObject:                      word 0
    cstr "SelectObject"
align 2
hn_DeleteObject:                      word 0
    cstr "DeleteObject"
end
