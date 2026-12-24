#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "platform/TrayIcon.hpp"

#include <windows.h>
#include <shellapi.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <iostream>

namespace platform {

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kWmTrayIcon = WM_APP + 1;

constexpr UINT kCmdToggleDesktop = 1001;
constexpr UINT kCmdTogglePause = 1002;
constexpr UINT kCmdToggleAutoPause = 1003;
constexpr UINT kCmdToggleInteractive = 1004;
constexpr UINT kCmdPreset0 = 1010;
constexpr UINT kCmdPreset1 = 1011;
constexpr UINT kCmdPreset2 = 1012;
constexpr UINT kCmdPreset3 = 1013;
constexpr UINT kCmdPreset4 = 1014;
constexpr UINT kCmdReloadShader = 1020;
constexpr UINT kCmdExit = 1099;

constexpr const wchar_t* kTrayClassName = L"DesktopEngineTrayOwner";

// Generates a crisp 32x32 aurora-colored circular icon in memory (no external .ico file needed).
HICON createAuroraIcon() {
    constexpr int size = 32;

    BITMAPV5HEADER bi{};
    bi.bV5Size = sizeof(BITMAPV5HEADER);
    bi.bV5Width = size;
    bi.bV5Height = -size; // top-down
    bi.bV5Planes = 1;
    bi.bV5BitCount = 32;
    bi.bV5Compression = BI_BITFIELDS;
    bi.bV5RedMask = 0x00FF0000;
    bi.bV5GreenMask = 0x0000FF00;
    bi.bV5BlueMask = 0x000000FF;
    bi.bV5AlphaMask = 0xFF000000;

    void* bits = nullptr;
    HDC screenDc = GetDC(nullptr);
    HBITMAP colorBmp = CreateDIBSection(
        screenDc,
        reinterpret_cast<BITMAPINFO*>(&bi),
        DIB_RGB_COLORS,
        &bits,
        nullptr,
        0
    );
    ReleaseDC(nullptr, screenDc);

    if (!colorBmp || !bits) {
        if (colorBmp) {
            DeleteObject(colorBmp);
        }
        return LoadIconW(nullptr, IDI_APPLICATION);
    }

    auto* pixels = static_cast<std::uint32_t*>(bits);
    for (int y = 0; y < size; ++y) {
        for (int x = 0; x < size; ++x) {
            const float fx = (static_cast<float>(x) + 0.5f) / static_cast<float>(size) * 2.0f - 1.0f;
            const float fy = (static_cast<float>(y) + 0.5f) / static_cast<float>(size) * 2.0f - 1.0f;
            const float dist = std::sqrt(fx * fx + fy * fy);

            if (dist > 0.96f) {
                pixels[y * size + x] = 0x00000000;
                continue;
            }

            const float edgeAlpha = std::clamp((0.96f - dist) / 0.12f, 0.0f, 1.0f);
            const float t = std::clamp((fx - fy) * 0.5f + 0.5f, 0.0f, 1.0f);
            const float glow = std::exp(-dist * dist * 2.2f);

            const float r = std::clamp(0.10f + t * 0.55f + glow * 0.18f, 0.0f, 1.0f);
            const float g = std::clamp(0.88f - t * 0.52f + glow * 0.18f, 0.0f, 1.0f);
            const float b = std::clamp(0.75f + t * 0.22f + glow * 0.12f, 0.0f, 1.0f);

            const auto aByte = static_cast<std::uint32_t>(edgeAlpha * 255.0f);
            const auto rByte = static_cast<std::uint32_t>(r * 255.0f);
            const auto gByte = static_cast<std::uint32_t>(g * 255.0f);
            const auto bByte = static_cast<std::uint32_t>(b * 255.0f);

            pixels[y * size + x] = (aByte << 24) | (rByte << 16) | (gByte << 8) | bByte;
        }
    }

    HBITMAP maskBmp = CreateBitmap(size, size, 1, 1, nullptr);

    ICONINFO ii{};
    ii.fIcon = TRUE;
    ii.hbmMask = maskBmp;
    ii.hbmColor = colorBmp;

    HICON icon = CreateIconIndirect(&ii);

    DeleteObject(colorBmp);
    if (maskBmp) {
        DeleteObject(maskBmp);
    }

    return icon ? icon : LoadIconW(nullptr, IDI_APPLICATION);
}

} // namespace

struct TrayIcon::Impl {
    HWND ownerHwnd = nullptr;
    HICON customIcon = nullptr;
    UINT taskbarCreatedMsg = 0;
    bool iconAdded = false;
    CommandCallback onCommand;
    StateProvider getState;

    bool addShellIcon() {
        NOTIFYICONDATAW nid{};
        nid.cbSize = sizeof(NOTIFYICONDATAW);
        nid.hWnd = ownerHwnd;
        nid.uID = kTrayIconId;
        nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
        nid.uCallbackMessage = kWmTrayIcon;
        nid.hIcon = customIcon ? customIcon : LoadIconW(nullptr, IDI_APPLICATION);
        lstrcpynW(nid.szTip, L"Desktop Engine (Canlı Duvar Kağıdı)", ARRAYSIZE(nid.szTip));

        iconAdded = (Shell_NotifyIconW(NIM_ADD, &nid) == TRUE);
        return iconAdded;
    }

    void removeShellIcon() {
        if (!iconAdded || !ownerHwnd) {
            return;
        }
        NOTIFYICONDATAW nid{};
        nid.cbSize = sizeof(NOTIFYICONDATAW);
        nid.hWnd = ownerHwnd;
        nid.uID = kTrayIconId;
        Shell_NotifyIconW(NIM_DELETE, &nid);
        iconAdded = false;
    }

    void showContextMenu() {
        HMENU menu = CreatePopupMenu();
        if (!menu) {
            return;
        }

        const TrayMenuState state = getState ? getState() : TrayMenuState{};

        AppendMenuW(
            menu,
            MF_STRING,
            kCmdToggleDesktop,
            state.isAttachedToDesktop
                ? L"Pencere Moduna Dön"
                : L"Masaüstüne Uygula"
        );
        AppendMenuW(
            menu,
            MF_STRING,
            kCmdTogglePause,
            state.isPaused ? L"Devam Et" : L"Duraklat"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.autoPauseEnabled ? MF_CHECKED : MF_UNCHECKED),
            kCmdToggleAutoPause,
            state.isAutoPaused ? L"Otomatik Duraklatma (Şu An Duraklatıldı)" : L"Otomatik Duraklatma"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.interactiveEnabled ? MF_CHECKED : MF_UNCHECKED),
            kCmdToggleInteractive,
            L"Etkileşimli Mod (Pencere, Şömine, Ağaç, Mum)"
        );
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

        AppendMenuW(
            menu,
            MF_STRING | (state.activePreset == 0 ? MF_CHECKED : MF_UNCHECKED),
            kCmdPreset0,
            L"Efekt: Noel Gecesi"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.activePreset == 1 ? MF_CHECKED : MF_UNCHECKED),
            kCmdPreset1,
            L"Efekt: Aurora"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.activePreset == 2 ? MF_CHECKED : MF_UNCHECKED),
            kCmdPreset2,
            L"Efekt: Nebula"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.activePreset == 3 ? MF_CHECKED : MF_UNCHECKED),
            kCmdPreset3,
            L"Efekt: Silk Waves"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.activePreset == 4 ? MF_CHECKED : MF_UNCHECKED),
            kCmdPreset4,
            L"Efekt: Noel Kulübesi"
        );
        AppendMenuW(menu, MF_STRING, kCmdReloadShader, L"Shader'ı Yeniden Yükle");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, kCmdExit, L"Çıkış");

        POINT cursorPos{};
        GetCursorPos(&cursorPos);

        // Required by Win32 so clicking outside the popup menu dismisses it cleanly.
        SetForegroundWindow(ownerHwnd);
        const UINT selected = static_cast<UINT>(TrackPopupMenu(
            menu,
            TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_NONOTIFY,
            cursorPos.x,
            cursorPos.y,
            0,
            ownerHwnd,
            nullptr
        ));
        PostMessageW(ownerHwnd, WM_NULL, 0, 0);
        DestroyMenu(menu);

        if (!onCommand || selected == 0) {
            return;
        }

        switch (selected) {
            case kCmdToggleDesktop:
                onCommand(TrayCommand::ToggleDesktop);
                break;
            case kCmdTogglePause:
                onCommand(TrayCommand::TogglePause);
                break;
            case kCmdToggleAutoPause:
                onCommand(TrayCommand::ToggleAutoPause);
                break;
            case kCmdToggleInteractive:
                onCommand(TrayCommand::ToggleInteractive);
                break;
            case kCmdPreset0:
                onCommand(TrayCommand::SelectPreset0);
                break;
            case kCmdPreset1:
                onCommand(TrayCommand::SelectPreset1);
                break;
            case kCmdPreset2:
                onCommand(TrayCommand::SelectPreset2);
                break;
            case kCmdPreset4:
                onCommand(TrayCommand::SelectPreset4);
                break;
            case kCmdPreset3:
                onCommand(TrayCommand::SelectPreset3);
                break;
            case kCmdReloadShader:
                onCommand(TrayCommand::ReloadShader);
                break;
            case kCmdExit:
                onCommand(TrayCommand::Exit);
                break;
            default:
                break;
        }
    }

    static LRESULT CALLBACK trayWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
        auto* self = reinterpret_cast<Impl*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));

        if (msg == WM_NCCREATE) {
            const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lParam);
            SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
            return TRUE;
        }

        if (self) {
            if (msg == kWmTrayIcon) {
                const UINT mouseEvent = LOWORD(lParam);
                if (mouseEvent == WM_RBUTTONUP || mouseEvent == WM_LBUTTONUP || mouseEvent == WM_CONTEXTMENU) {
                    self->showContextMenu();
                }
                return 0;
            }

            if (self->taskbarCreatedMsg != 0 && msg == self->taskbarCreatedMsg) {
                self->addShellIcon();
                return 0;
            }
        }

        return DefWindowProcW(hwnd, msg, wParam, lParam);
    }
};

TrayIcon::~TrayIcon() {
    destroy();
}

bool TrayIcon::create(CommandCallback onCommand, StateProvider getState) {
    destroy();

    impl = new Impl();
    impl->onCommand = std::move(onCommand);
    impl->getState = std::move(getState);
    impl->taskbarCreatedMsg = RegisterWindowMessageW(L"TaskbarCreated");
    impl->customIcon = createAuroraIcon();

    HINSTANCE hInstance = GetModuleHandleW(nullptr);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.lpfnWndProc = &Impl::trayWndProc;
    wc.hInstance = hInstance;
    wc.lpszClassName = kTrayClassName;
    RegisterClassExW(&wc);

    impl->ownerHwnd = CreateWindowExW(
        0,
        kTrayClassName,
        L"DesktopEngineTray",
        WS_POPUP,
        0,
        0,
        0,
        0,
        nullptr,
        nullptr,
        hInstance,
        impl
    );

    if (!impl->ownerHwnd) {
        destroy();
        return false;
    }

    const bool added = impl->addShellIcon();
    if (added) {
        std::cout << "[Tray] Sistem tepsisi ikonu eklendi (gorev cubugundaki ^ okunun icinde gorebilirsin).\n";
    }

    return added;
}

void TrayIcon::destroy() {
    if (!impl) {
        return;
    }
    if (impl->ownerHwnd && IsWindow(impl->ownerHwnd)) {
        impl->removeShellIcon();
        DestroyWindow(impl->ownerHwnd);
    }
    if (impl->customIcon) {
        DestroyIcon(impl->customIcon);
        impl->customIcon = nullptr;
    }
    delete impl;
    impl = nullptr;
}

} // namespace platform
