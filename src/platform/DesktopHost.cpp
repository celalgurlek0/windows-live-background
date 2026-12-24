#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include "platform/DesktopHost.hpp"
#include <windows.h>
#include <cwchar>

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

} // namespace

void setProcDpi(){
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
}

DesktopProbeResult probeDesktopLayers() {
    DesktopProbeResult info{};

    info.screenWidth = GetSystemMetrics(SM_CXSCREEN);
    info.screenHeight = GetSystemMetrics(SM_CYSCREEN);

    HWND progman = FindWindowW(L"Progman", nullptr);
    info.progman = reinterpret_cast<std::uintptr_t>(progman);
    if (!progman) {
        return info;
    }

    // send 0x052C message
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

    return info;
}

} // namespace platform