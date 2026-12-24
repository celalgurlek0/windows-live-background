#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "platform/DesktopHost.hpp"

#include <windows.h>
#include <dwmapi.h>
#include <shellapi.h>

#include <cwchar>
#include <iostream>
#include <vector>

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

struct MonitorOcclusionInfo {
    RECT monitorRect{};
    RECT workRect{};
    bool covered = false;
};

struct OcclusionScanContext {
    HWND ownWindow = nullptr;
    DWORD ownPid = 0;
    std::vector<MonitorOcclusionInfo> monitors;
    bool fullscreenDetected = false;
};

BOOL CALLBACK collectMonitorsCallback(HMONITOR hMonitor, HDC, LPRECT, LPARAM lParam) {
    auto* monitors = reinterpret_cast<std::vector<MonitorOcclusionInfo>*>(lParam);
    MONITORINFO mi{ sizeof(MONITORINFO) };
    if (GetMonitorInfoW(hMonitor, &mi)) {
        MonitorOcclusionInfo entry{};
        entry.monitorRect = mi.rcMonitor;
        entry.workRect = mi.rcWork;
        monitors->push_back(entry);
    }
    return TRUE;
}

bool isShellDesktopClass(const wchar_t* className) {
    return std::wcscmp(className, L"Progman") == 0
        || std::wcscmp(className, L"WorkerW") == 0
        || std::wcscmp(className, L"Shell_TrayWnd") == 0
        || std::wcscmp(className, L"Shell_SecondaryTrayWnd") == 0
        || std::wcscmp(className, L"NotifyIconOverflowWindow") == 0
        || std::wcscmp(className, L"TopLevelWindowForOverflowXamlIsland") == 0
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

BOOL CALLBACK scanOcclusionCallback(HWND hwnd, LPARAM lParam) {
    auto* ctx = reinterpret_cast<OcclusionScanContext*>(lParam);
    if (!hwnd || hwnd == ctx->ownWindow) {
        return TRUE;
    }

    if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) {
        return TRUE;
    }

    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == ctx->ownPid) {
        return TRUE;
    }

    const LONG_PTR exStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if ((exStyle & WS_EX_TOOLWINDOW) != 0) {
        return TRUE;
    }

    // Ignore fully transparent overlay windows.
    if ((exStyle & WS_EX_LAYERED) != 0) {
        BYTE alpha = 255;
        DWORD flags = 0;
        if (GetLayeredWindowAttributes(hwnd, nullptr, &alpha, &flags) &&
            (flags & LWA_ALPHA) != 0 && alpha < 220) {
            return TRUE;
        }
    }

    if (isWindowCloaked(hwnd)) {
        return TRUE;
    }

    wchar_t className[64] = {};
    if (GetClassNameW(hwnd, className, ARRAYSIZE(className)) > 0 && isShellDesktopClass(className)) {
        return TRUE;
    }

    RECT winRect{};
    if (!getVisualWindowRect(hwnd, winRect)) {
        return TRUE;
    }

    if (winRect.right <= winRect.left || winRect.bottom <= winRect.top) {
        return TRUE;
    }

    bool allCovered = true;
    for (auto& mon : ctx->monitors) {
        // Fullscreen app or borderless game on any monitor -> pause immediately for GPU/FPS.
        if (rectCoversTarget(winRect, mon.monitorRect, 4)) {
            ctx->fullscreenDetected = true;
            return FALSE;
        }

        // Maximized / full-work-area window covering this monitor.
        if (rectCoversTarget(winRect, mon.workRect, 8)) {
            mon.covered = true;
        }

        if (!mon.covered) {
            allCovered = false;
        }
    }

    return allCovered ? FALSE : TRUE;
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

    // Request Explorer to spawn the wallpaper WorkerW layer if not already present.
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

    // Save current preview window state so we can restore it cleanly later.
    state.savedStyle = GetWindowLongPtrW(hwnd, GWL_STYLE);
    state.savedExStyle = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);

    RECT currentRect{};
    if (GetWindowRect(hwnd, &currentRect)) {
        state.savedX = currentRect.left;
        state.savedY = currentRect.top;
        state.savedWidth = currentRect.right - currentRect.left;
        state.savedHeight = currentRect.bottom - currentRect.top;
    }

    // Map full virtual desktop screen coordinates into the parent's client coordinates.
    RECT desktopRect{
        probe.virtualX,
        probe.virtualY,
        probe.virtualX + probe.virtualWidth,
        probe.virtualY + probe.virtualHeight
    };
    MapWindowPoints(nullptr, targetParent, reinterpret_cast<LPPOINT>(&desktopRect), 2);

    const int width = desktopRect.right - desktopRect.left;
    const int height = desktopRect.bottom - desktopRect.top;

    // Strip caption/borders, make it a non-activating child window hidden from Alt+Tab & taskbar.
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

    // Repaint Explorer desktop layers so the original Windows wallpaper reappears cleanly.
    const DesktopProbeResult probe = probeDesktopLayers();
    refreshDesktopWindows(probe);

    std::cout << "[DesktopHost] Detached cleanly from desktop.\n";
}

bool shouldAutoPauseDesktop(std::uintptr_t ownWindowHandle) {
    // 1. Fast OS-level check for exclusive fullscreen Direct3D games, screen saver, or lock screen.
    QUERY_USER_NOTIFICATION_STATE notifyState = QUNS_ACCEPTS_NOTIFICATIONS;
    if (SUCCEEDED(SHQueryUserNotificationState(&notifyState))) {
        if (notifyState == QUNS_NOT_PRESENT
            || notifyState == QUNS_BUSY
            || notifyState == QUNS_RUNNING_D3D_FULL_SCREEN) {
            return true;
        }
    }

    // 2. Check monitor coverage by visible, non-cloaked app windows (borderless fullscreen / maximized).
    OcclusionScanContext ctx{};
    ctx.ownWindow = reinterpret_cast<HWND>(ownWindowHandle);
    ctx.ownPid = GetCurrentProcessId();

    EnumDisplayMonitors(nullptr, nullptr, collectMonitorsCallback, reinterpret_cast<LPARAM>(&ctx.monitors));
    if (ctx.monitors.empty()) {
        return false;
    }

    EnumWindows(scanOcclusionCallback, reinterpret_cast<LPARAM>(&ctx));

    if (ctx.fullscreenDetected) {
        return true;
    }

    for (const auto& mon : ctx.monitors) {
        if (!mon.covered) {
            return false;
        }
    }

    return true;
}

} // namespace platform
