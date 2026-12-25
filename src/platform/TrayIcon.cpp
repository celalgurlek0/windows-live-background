#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "platform/TrayIcon.hpp"
#include "resource.h"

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
constexpr UINT kCmdToggleLanguage = 1005;
constexpr UINT kCmdToggleStartWithWindows = 1006;
constexpr UINT kCmdToggleStartOnDesktop = 1007;
constexpr UINT kCmdReloadScene = 1020;
constexpr UINT kCmdRescanScenes = 1021;
constexpr UINT kCmdExit = 1099;
constexpr UINT kCmdSceneBase = 2000;
constexpr UINT kCmdSceneMax = 2500;

constexpr const wchar_t* kTrayClassName = L"BackgroundEngineTrayOwner";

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
        lstrcpynW(nid.szTip, L"Background Engine", ARRAYSIZE(nid.szTip));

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

    void showBalloon(const wchar_t* title, const wchar_t* text) {
        if (!iconAdded || !ownerHwnd || !title || !text) {
            return;
        }
        NOTIFYICONDATAW nid{};
        nid.cbSize = sizeof(NOTIFYICONDATAW);
        nid.hWnd = ownerHwnd;
        nid.uID = kTrayIconId;
        nid.uFlags = NIF_INFO;
        nid.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND;
        lstrcpynW(nid.szInfoTitle, title, ARRAYSIZE(nid.szInfoTitle));
        lstrcpynW(nid.szInfo, text, ARRAYSIZE(nid.szInfo));
        Shell_NotifyIconW(NIM_MODIFY, &nid);
    }

    void showContextMenu() {
        HMENU menu = CreatePopupMenu();
        if (!menu) {
            return;
        }

        const TrayMenuState state = getState ? getState() : TrayMenuState{};
        const bool tr = (state.language == AppLanguage::Turkish);

        AppendMenuW(
            menu,
            MF_STRING,
            kCmdToggleDesktop,
            state.isAttachedToDesktop
                ? (tr ? L"Pencere Moduna Dön" : L"Return to Window")
                : (tr ? L"Masaüstüne Uygula" : L"Apply to Desktop")
        );
        AppendMenuW(
            menu,
            MF_STRING,
            kCmdTogglePause,
            state.isPaused
                ? (tr ? L"Devam Et" : L"Resume")
                : (tr ? L"Duraklat" : L"Pause")
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.autoPauseEnabled ? MF_CHECKED : MF_UNCHECKED),
            kCmdToggleAutoPause,
            tr ? L"Otomatik Duraklatma" : L"Auto-Pause"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.interactiveEnabled ? MF_CHECKED : MF_UNCHECKED),
            kCmdToggleInteractive,
            tr ? L"Etkileşimli Mod" : L"Interactive Mode"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.startOnDesktop ? MF_CHECKED : MF_UNCHECKED),
            kCmdToggleStartOnDesktop,
            tr ? L"Doğrudan Masaüstünde Başlat" : L"Start Directly on Desktop"
        );
        AppendMenuW(
            menu,
            MF_STRING | (state.startWithWindows ? MF_CHECKED : MF_UNCHECKED),
            kCmdToggleStartWithWindows,
            tr ? L"Windows ile Başlat" : L"Start with Windows"
        );
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

        const std::size_t maxScenes = std::min<std::size_t>(
            state.scenes.size(),
            static_cast<std::size_t>(kCmdSceneMax - kCmdSceneBase)
        );
        for (std::size_t i = 0; i < maxScenes; ++i) {
            const UINT flags = MF_STRING | (state.activeScene == i ? MF_CHECKED : MF_UNCHECKED);
            AppendMenuW(
                menu,
                flags,
                kCmdSceneBase + static_cast<UINT>(i),
                state.scenes[i].label.c_str()
            );
        }
        if (maxScenes == 0) {
            AppendMenuW(
                menu,
                MF_STRING | MF_GRAYED,
                0,
                tr ? L"Sahne bulunamadı" : L"No scenes found"
            );
        }

        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(
            menu,
            MF_STRING,
            kCmdReloadScene,
            tr ? L"Aktif Sahneyi Yeniden Yükle" : L"Reload Active Scene"
        );
        AppendMenuW(
            menu,
            MF_STRING,
            kCmdRescanScenes,
            tr ? L"Sahneleri Yeniden Tara" : L"Rescan Scenes"
        );
        AppendMenuW(
            menu,
            MF_STRING,
            kCmdToggleLanguage,
            tr ? L"Dil: Türkçe → English" : L"Language: English → Türkçe"
        );
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, kCmdExit, tr ? L"Çıkış" : L"Exit");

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

        if (selected >= kCmdSceneBase && selected < kCmdSceneBase + maxScenes) {
            onCommand(TrayCommand::SelectScene, static_cast<std::size_t>(selected - kCmdSceneBase));
            return;
        }

        switch (selected) {
            case kCmdToggleDesktop:
                onCommand(TrayCommand::ToggleDesktop, 0);
                break;
            case kCmdTogglePause:
                onCommand(TrayCommand::TogglePause, 0);
                break;
            case kCmdToggleAutoPause:
                onCommand(TrayCommand::ToggleAutoPause, 0);
                break;
            case kCmdToggleInteractive:
                onCommand(TrayCommand::ToggleInteractive, 0);
                break;
            case kCmdToggleStartOnDesktop:
                onCommand(TrayCommand::ToggleStartOnDesktop, 0);
                break;
            case kCmdToggleStartWithWindows:
                onCommand(TrayCommand::ToggleStartWithWindows, 0);
                break;
            case kCmdToggleLanguage:
                onCommand(TrayCommand::ToggleLanguage, 0);
                break;
            case kCmdReloadScene:
                onCommand(TrayCommand::ReloadScene, 0);
                break;
            case kCmdRescanScenes:
                onCommand(TrayCommand::RescanScenes, 0);
                break;
            case kCmdExit:
                onCommand(TrayCommand::Exit, 0);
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
    HINSTANCE hInstance = GetModuleHandleW(nullptr);
    impl->customIcon = static_cast<HICON>(LoadImageW(
        hInstance,
        MAKEINTRESOURCEW(IDI_APP_ICON),
        IMAGE_ICON,
        GetSystemMetrics(SM_CXSMICON),
        GetSystemMetrics(SM_CYSMICON),
        LR_DEFAULTCOLOR
    ));
    if (!impl->customIcon) {
        impl->customIcon = createAuroraIcon();
    }

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.lpfnWndProc = &Impl::trayWndProc;
    wc.hInstance = hInstance;
    wc.lpszClassName = kTrayClassName;
    RegisterClassExW(&wc);

    impl->ownerHwnd = CreateWindowExW(
        0,
        kTrayClassName,
        L"BackgroundEngineTray",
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

void TrayIcon::showMenu() {
    if (impl && impl->ownerHwnd && IsWindow(impl->ownerHwnd)) {
        impl->showContextMenu();
    }
}

void TrayIcon::showBalloon(const wchar_t* title, const wchar_t* text) {
    if (impl) {
        impl->showBalloon(title, text);
    }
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
