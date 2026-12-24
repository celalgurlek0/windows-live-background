#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "platform/DesktopHost.hpp"

#include <windows.h>
#include <dwmapi.h>
#include <shellapi.h>

#include <cwchar>
#include <iostream>

namespace platform {

namespace {

struct EnumContext {
    HWND progman = nullptr;
    HWND defView = nullptr;
    HWND defViewParent = nullptr;
    HWND siblingWorkerW = nullptr;
};

BOOL CALLBACK findDefViewCallback(HWND topHandle, LPARAM lParam) {
    HWND defView = FindWindowExW(topHandle, nullptr, L"SHELLDLL_DefView", nullptr);
    if (defView != nullptr) {
        auto* ctx = reinterpret_cast<EnumContext*>(lParam);
        ctx->defView = defView;
        ctx->defViewParent = topHandle;

        if (topHandle != ctx->progman) {
            wchar_t className[64] = {};
            GetClassNameW(topHandle, className, 64);
            if (std::wcscmp(className, L"WorkerW") == 0) {
                ctx->siblingWorkerW = FindWindowExW(nullptr, topHandle, L"WorkerW", nullptr);
            }
        }
        return FALSE;
    }
    return TRUE;
}

void refreshDesktopWindows(const DesktopProbeResult& probe) {
    auto redraw = [](std::uintptr_t rawHandle) {
        HWND h = reinterpret_cast<HWND>(rawHandle);
        if (h && IsWindow(h)) {
            RedrawWindow(
                h,
                nullptr,
                nullptr,
                RDW_INVALIDATE | RDW_ERASE | RDW_ALLCHILDREN | RDW_UPDATENOW
            );
        }
    };

    redraw(probe.childWorkerW);
    redraw(probe.siblingWorkerW);
    redraw(probe.progman);
}

bool isShellDesktopClass(const wchar_t* className) {
    return std::wcscmp(className, L"Progman") == 0
        || std::wcscmp(className, L"WorkerW") == 0
        || std::wcscmp(className, L"Shell_TrayWnd") == 0
        || std::wcscmp(className, L"Shell_SecondaryTrayWnd") == 0
        || std::wcscmp(className, L"NotifyIconOverflowWindow") == 0
        || std::wcscmp(className, L"TopLevelWindowForOverflowXamlIsland") == 0
        || std::wcscmp(className, L"XamlExplorerHostIslandWindow") == 0
        || std::wcscmp(className, L"Windows.UI.Core.CoreWindow") == 0;
}

bool isWindowCloaked(HWND hwnd) {
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked)))) {
        return cloaked != 0;
    }
    return false;
}

bool getVisualWindowRect(HWND hwnd, RECT& outRect) {
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &outRect, sizeof(outRect)))) {
        return true;
    }
    return GetWindowRect(hwnd, &outRect) == TRUE;
}

bool rectCoversTarget(const RECT& outer, const RECT& target, int tolerancePx) {
    return outer.left <= target.left + tolerancePx
        && outer.top <= target.top + tolerancePx
        && outer.right >= target.right - tolerancePx
        && outer.bottom >= target.bottom - tolerancePx;
}

} // namespace

SingleInstanceGuard::SingleInstanceGuard(const wchar_t* mutexName) {
    HANDLE handle = CreateMutexW(nullptr, FALSE, mutexName);
    if (handle != nullptr) {
        mutexHandle = handle;
        primary = (GetLastError() != ERROR_ALREADY_EXISTS);
    }
}

SingleInstanceGuard::~SingleInstanceGuard() {
    if (mutexHandle != nullptr) {
        CloseHandle(static_cast<HANDLE>(mutexHandle));
        mutexHandle = nullptr;
    }
}

void setProcDpi() {
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
}

const char* desktopLayoutName(DesktopLayout layout) {
    switch (layout) {
        case DesktopLayout::ClassicSiblingWorkerW:
            return "Classic (Sibling WorkerW)";
        case DesktopLayout::RaisedDesktopChildWorkerW:
            return "Win11 24H2+ (Raised Desktop / Progman Child)";
        default:
            return "Unknown";
    }
}

DesktopProbeResult probeDesktopLayers() {
    DesktopProbeResult info{};

    info.screenWidth = GetSystemMetrics(SM_CXSCREEN);
    info.screenHeight = GetSystemMetrics(SM_CYSCREEN);
    info.virtualX = GetSystemMetrics(SM_XVIRTUALSCREEN);
    info.virtualY = GetSystemMetrics(SM_YVIRTUALSCREEN);
    info.virtualWidth = GetSystemMetrics(SM_CXVIRTUALSCREEN);
    info.virtualHeight = GetSystemMetrics(SM_CYVIRTUALSCREEN);

    if (info.virtualWidth <= 0 || info.virtualHeight <= 0) {
        info.virtualX = 0;
        info.virtualY = 0;
        info.virtualWidth = info.screenWidth;
        info.virtualHeight = info.screenHeight;
    }

    HWND progman = FindWindowW(L"Progman", nullptr);
    info.progman = reinterpret_cast<std::uintptr_t>(progman);
    if (!progman) {
        return info;
    }

    DWORD_PTR msgResult = 0;
    SendMessageTimeoutW(
        progman,
        0x052C,
        0xD,
        0x1,
        SMTO_NORMAL,
        1000,
        &msgResult
    );

    EnumContext ctx{};
    ctx.progman = progman;
    EnumWindows(findDefViewCallback, reinterpret_cast<LPARAM>(&ctx));

    info.defView = reinterpret_cast<std::uintptr_t>(ctx.defView);
    info.defViewParent = reinterpret_cast<std::uintptr_t>(ctx.defViewParent);
    info.siblingWorkerW = reinterpret_cast<std::uintptr_t>(ctx.siblingWorkerW);

    HWND childWorker = FindWindowExW(progman, nullptr, L"WorkerW", nullptr);
    info.childWorkerW = reinterpret_cast<std::uintptr_t>(childWorker);

    if (ctx.defViewParent == progman && childWorker != nullptr) {
        info.layout = DesktopLayout::RaisedDesktopChildWorkerW;
    } else if (ctx.siblingWorkerW != nullptr) {
        info.layout = DesktopLayout::ClassicSiblingWorkerW;
    } else if (ctx.defViewParent == progman && ctx.defView != nullptr) {
        info.layout = DesktopLayout::RaisedDesktopChildWorkerW;
    }

    return info;
}

bool attachToDesktop(std::uintptr_t windowHandle, DesktopAttachment& state) {
    HWND hwnd = reinterpret_cast<HWND>(windowHandle);
    if (!hwnd || !IsWindow(hwnd)) {
        return false;
    }
    if (state.attached) {
        return true;
    }

    const DesktopProbeResult probe = probeDesktopLayers();
    if (probe.layout == DesktopLayout::Unknown) {
        std::cerr << "[DesktopHost] Desktop wallpaper layer could not be verified safely.\n";
        return false;
    }

    HWND targetParent = nullptr;
    HWND insertAfter = HWND_TOP;
    bool needsLayered = false;

    if (probe.layout == DesktopLayout::RaisedDesktopChildWorkerW) {
        targetParent = reinterpret_cast<HWND>(probe.progman);
        insertAfter = reinterpret_cast<HWND>(probe.defView);
        needsLayered = true;
    } else if (probe.layout == DesktopLayout::ClassicSiblingWorkerW) {
        targetParent = reinterpret_cast<HWND>(probe.siblingWorkerW);
        insertAfter = HWND_TOP;
        needsLayered = false;
    }

    if (!targetParent || !IsWindow(targetParent)) {
        std::cerr << "[DesktopHost] Target host window is invalid.\n";
        return false;
    }

    state.savedStyle = GetWindowLongPtrW(hwnd, GWL_STYLE);
    state.savedExStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);

    RECT currentRect{};
    if (GetWindowRect(hwnd, &currentRect)) {
        state.savedX = currentRect.left;
        state.savedY = currentRect.top;
        state.savedWidth = currentRect.right - currentRect.left;
        state.savedHeight = currentRect.bottom - currentRect.top;
    }

    RECT desktopRect{
        probe.virtualX,
        probe.virtualY,
        probe.virtualX + probe.virtualWidth,
        probe.virtualY + probe.virtualHeight
    };
    MapWindowPoints(nullptr, targetParent, reinterpret_cast<LPPOINT>(&desktopRect), 2);

    const int width = desktopRect.right - desktopRect.left;
    const int height = desktopRect.bottom - desktopRect.top;

    LONG_PTR newStyle = state.savedStyle;
    newStyle &= ~(WS_OVERLAPPEDWINDOW | WS_POPUP | WS_BORDER | WS_DLGFRAME | WS_THICKFRAME);
    newStyle |= (WS_CHILD | WS_VISIBLE);

    LONG_PTR newExStyle = state.savedExStyle;
    newExStyle &= ~(WS_EX_APPWINDOW | WS_EX_WINDOWEDGE | WS_EX_CLIENTEDGE);
    newExStyle |= (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT);
    if (needsLayered) {
        newExStyle |= WS_EX_LAYERED;
    }

    ShowWindow(hwnd, SW_HIDE);
    SetWindowLongPtrW(hwnd, GWL_STYLE, newStyle);
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, newExStyle);

    if (needsLayered) {
        SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
    }

    SetLastError(0);
    if (SetParent(hwnd, targetParent) == nullptr && GetLastError() != 0) {
        SetWindowLongPtrW(hwnd, GWL_STYLE, state.savedStyle);
        SetWindowLongPtrW(hwnd, GWL_EXSTYLE, state.savedExStyle);
        ShowWindow(hwnd, SW_SHOW);
        std::cerr << "[DesktopHost] SetParent failed, error=" << GetLastError() << '\n';
        return false;
    }

    SetWindowPos(
        hwnd,
        (insertAfter && IsWindow(insertAfter)) ? insertAfter : HWND_BOTTOM,
        desktopRect.left,
        desktopRect.top,
        width,
        height,
        SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_FRAMECHANGED
    );

    state.attached = true;
    state.layout = probe.layout;
    state.hostWindow = reinterpret_cast<std::uintptr_t>(targetParent);
    state.targetWidth = width;
    state.targetHeight = height;
    state.virtualX = probe.virtualX;
    state.virtualY = probe.virtualY;

    std::cout << "[DesktopHost] Attached safely using: " << desktopLayoutName(probe.layout)
              << " (" << width << "x" << height << ")\n";
    return true;
}

void detachFromDesktop(std::uintptr_t windowHandle, DesktopAttachment& state, bool restorePreviewWindow) {
    if (!state.attached) {
        return;
    }

    HWND hwnd = reinterpret_cast<HWND>(windowHandle);
    if (hwnd && IsWindow(hwnd)) {
        ShowWindow(hwnd, SW_HIDE);
        SetParent(hwnd, nullptr);

        if (restorePreviewWindow) {
            SetWindowLongPtrW(hwnd, GWL_STYLE, state.savedStyle);
            SetWindowLongPtrW(hwnd, GWL_EXSTYLE, state.savedExStyle);
            SetWindowPos(
                hwnd,
                HWND_TOP,
                state.savedX,
                state.savedY,
                state.savedWidth,
                state.savedHeight,
                SWP_SHOWWINDOW | SWP_FRAMECHANGED
            );
            SetForegroundWindow(hwnd);
        }
    }

    state.attached = false;
    state.hostWindow = 0;

    const DesktopProbeResult probe = probeDesktopLayers();
    refreshDesktopWindows(probe);

    std::cout << "[DesktopHost] Detached cleanly from desktop.\n";
}

bool shouldAutoPauseDesktop(std::uintptr_t ownWindowHandle) {
    // 1. Exclusive Direct3D fullscreen game, screen saver, or lock screen.
    QUERY_USER_NOTIFICATION_STATE notifyState = QUNS_ACCEPTS_NOTIFICATIONS;
    if (SUCCEEDED(SHQueryUserNotificationState(&notifyState))) {
        if (notifyState == QUNS_NOT_PRESENT || notifyState == QUNS_RUNNING_D3D_FULL_SCREEN) {
            return true;
        }
    }

    // 2. Fast O(1) check on ONLY the active foreground window (zero EnumWindows stutter, Win+D safe).
    HWND fg = GetForegroundWindow();
    HWND own = reinterpret_cast<HWND>(ownWindowHandle);
    if (!fg || fg == own || !IsWindowVisible(fg) || IsIconic(fg)) {
        return false;
    }

    DWORD fgPid = 0;
    GetWindowThreadProcessId(fg, &fgPid);
    if (fgPid == GetCurrentProcessId()) {
        return false;
    }

    wchar_t className[64] = {};
    if (GetClassNameW(fg, className, ARRAYSIZE(className)) > 0 && isShellDesktopClass(className)) {
        return false;
    }

    if (isWindowCloaked(fg)) {
        return false;
    }

    const LONG_PTR exStyle = GetWindowLongPtrW(fg, GWL_EXSTYLE);
    if ((exStyle & WS_EX_TOOLWINDOW) != 0) {
        return false;
    }

    RECT fgRect{};
    if (!getVisualWindowRect(fg, fgRect)) {
        return false;
    }

    HMONITOR mon = MonitorFromWindow(fg, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi{ sizeof(MONITORINFO) };
    if (!GetMonitorInfoW(mon, &mi)) {
        return false;
    }

    // Borderless fullscreen game or video on any monitor -> pause immediately.
    if (rectCoversTarget(fgRect, mi.rcMonitor, 4)) {
        return true;
    }

    // On single-monitor setups, pause when the active app is maximized across the work area.
    if (GetSystemMetrics(SM_CMONITORS) <= 1) {
        if (IsZoomed(fg) || rectCoversTarget(fgRect, mi.rcWork, 8)) {
            return true;
        }
    }

    return false;
}

} // namespace platform
