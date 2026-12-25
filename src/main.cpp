#include "engine/ISceneController.hpp"
#include "engine/SceneManifest.hpp"
#include "engine/SceneRegistry.hpp"
#include "graphics/Renderer.hpp"
#include "platform/DesktopHost.hpp"
#include "platform/DesktopInput.hpp"
#include "platform/TrayIcon.hpp"
#include "resource.h"

#include <windows.h>
#include <dwmapi.h>
#include <windowsx.h>

#include <atomic>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <iomanip>
#include <iostream>
#include <memory>
#include <string>
#include <vector>

namespace {

struct AppState {
    HWND hwnd = nullptr;
    graphics::Renderer* renderer = nullptr;
    engine::SceneRegistry* registry = nullptr;
    std::vector<engine::SceneManifest> scenes;
    std::size_t currentScene = 0;
    std::string activeControllerId;
    std::unique_ptr<engine::ISceneController> activeController;
    platform::DesktopAttachment desktop{};
    bool isMinimized = false;
    bool isPaused = false;
    bool autoPauseEnabled = true;
    bool isAutoPaused = false;
    bool interactiveEnabled = true;
};

std::atomic<HWND> g_mainWindow{ nullptr };
std::atomic<bool> g_shutdownDone{ false };

BOOL WINAPI consoleCtrlHandler(DWORD ctrlType) {
    switch (ctrlType) {
        case CTRL_C_EVENT:
        case CTRL_BREAK_EVENT:
        case CTRL_CLOSE_EVENT:
        case CTRL_SHUTDOWN_EVENT: {
            HWND hwnd = g_mainWindow.load();
            if (hwnd && IsWindow(hwnd)) {
                PostMessageW(hwnd, WM_CLOSE, 0, 0);
                for (int i = 0; i < 40 && !g_shutdownDone.load(); ++i) {
                    Sleep(25);
                }
            }
            return TRUE;
        }
        default:
            return FALSE;
    }
}

std::filesystem::path getExecutableDirectory() {
    std::wstring buffer(MAX_PATH, L'\0');
    DWORD len = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    while (len == buffer.size()) {
        buffer.resize(buffer.size() * 2);
        len = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    }
    buffer.resize(len);
    return std::filesystem::path(buffer).parent_path();
}

void applyDarkWindowChrome(HWND hwnd) {
    if (!hwnd || !IsWindow(hwnd)) {
        return;
    }

    const BOOL darkMode = TRUE;
    // Attribute 20 on Win10 2004+ / Win11; fallback to 19 on older Win10 builds.
    if (FAILED(DwmSetWindowAttribute(hwnd, 20, &darkMode, sizeof(darkMode)))) {
        DwmSetWindowAttribute(hwnd, 19, &darkMode, sizeof(darkMode));
    }

    // Win11 custom caption, text, border colors & rounded corners (safely ignored on Win10).
    const COLORREF captionColor = RGB(11, 16, 28);
    const COLORREF textColor    = RGB(228, 236, 248);
    const COLORREF borderColor  = RGB(30, 44, 70);
    const DWORD cornerPref      = 2; // DWMWCP_ROUND

    DwmSetWindowAttribute(hwnd, 35, &captionColor, sizeof(captionColor));
    DwmSetWindowAttribute(hwnd, 36, &textColor, sizeof(textColor));
    DwmSetWindowAttribute(hwnd, 34, &borderColor, sizeof(borderColor));
    DwmSetWindowAttribute(hwnd, 33, &cornerPref, sizeof(cornerPref));
}

void updateWindowTitle(HWND hwnd, const AppState& state) {
    std::wstring title = L"Background Engine";
    if (state.currentScene < state.scenes.size()) {
        title += L" — ";
        title += state.scenes[state.currentScene].name;
    }
    if (state.isPaused) {
        title += L" (Duraklatıldı)";
    }
    SetWindowTextW(hwnd, title.c_str());
}

bool applyScene(HWND hwnd, AppState& state, std::size_t sceneIndex, bool preserveControllerState = false) {
    if (!state.renderer || sceneIndex >= state.scenes.size()) {
        return false;
    }

    const auto& scene = state.scenes[sceneIndex];

    // Load shader first? No — load textures cleanly so shader gets fresh SRVs on next draw.
    state.renderer->clearImage();
    for (UINT slot = 0; slot < graphics::Renderer::kImageSlots; ++slot) {
        const auto& texPath = scene.texturePaths[slot];
        if (texPath.empty()) {
            continue;
        }
        if (!std::filesystem::exists(texPath)) {
            if (scene.textureOptional[slot]) {
                continue;
            }
            std::wcerr << L"[Scene] Missing required texture" << slot << L": "
                       << texPath.wstring() << L"\n";
            return false;
        }
        if (!state.renderer->loadImage(texPath.wstring(), slot)) {
            if (!scene.textureOptional[slot]) {
                return false;
            }
        }
    }

    if (!state.renderer->loadShader(scene.shaderPath.wstring())) {
        return false;
    }

    state.currentScene = sceneIndex;

    const bool sameController = preserveControllerState
                             && state.activeController
                             && state.activeControllerId == scene.controllerId;

    if (scene.controllerId.empty()) {
        state.activeController.reset();
        state.activeControllerId.clear();
        state.renderer->clearDynamicMask();
        state.renderer->resetInteractiveUniforms();
    } else if (sameController) {
        state.activeController->invalidateGpuResources();
    } else {
        state.renderer->clearDynamicMask();
        state.renderer->resetInteractiveUniforms();
        state.activeControllerId = scene.controllerId;
        state.activeController = state.registry ? state.registry->create(scene.controllerId) : nullptr;
        if (state.activeController) {
            state.activeController->reset(state.renderer->getImageAspect(0));
            state.activeController->invalidateGpuResources();
        }
    }

    updateWindowTitle(hwnd, state);
    std::wcout << L"[Scene] Loaded: " << scene.name
               << L" (" << scene.shaderPath.wstring() << L")\n";
    return true;
}

void reloadSceneCatalog(HWND hwnd, AppState& state, const std::string& preferredSceneId = {}) {
    const std::string previousId = (!preferredSceneId.empty())
        ? preferredSceneId
        : (state.currentScene < state.scenes.size() ? state.scenes[state.currentScene].id : std::string{});

    state.scenes = engine::discoverScenes(std::filesystem::current_path(), getExecutableDirectory());

    std::cout << "[Scenes] Discovered " << state.scenes.size() << " scene(s) from scenes/:\n";
    for (std::size_t i = 0; i < state.scenes.size(); ++i) {
        std::wcout << L"  [" << i << L"] " << state.scenes[i].name;
        if (!state.scenes[i].category.empty()) {
            std::wcout << L" (" << state.scenes[i].category << L")";
        }
        std::wcout << L"\n";
    }

    if (state.scenes.empty()) {
        return;
    }

    // Try preferred/previous scene first, then manifest marked default=true, then first working scene.
    std::size_t chosen = 0;
    bool foundPreferred = false;
    if (!previousId.empty()) {
        for (std::size_t i = 0; i < state.scenes.size(); ++i) {
            if (state.scenes[i].id == previousId) {
                chosen = i;
                foundPreferred = true;
                break;
            }
        }
    }
    if (!foundPreferred) {
        for (std::size_t i = 0; i < state.scenes.size(); ++i) {
            if (state.scenes[i].isDefault) {
                chosen = i;
                break;
            }
        }
    }

    if (!applyScene(hwnd, state, chosen, true)) {
        for (std::size_t i = 0; i < state.scenes.size(); ++i) {
            if (i != chosen && applyScene(hwnd, state, i, false)) {
                break;
            }
        }
    }
}

void toggleDesktopMode(HWND hwnd, AppState& state) {
    if (!state.desktop.attached) {
        if (platform::attachToDesktop(reinterpret_cast<std::uintptr_t>(hwnd), state.desktop)) {
            state.isMinimized = false;
            if (state.renderer) {
                if (state.renderer->initialize(hwnd)) {
                    applyScene(hwnd, state, state.currentScene, true);
                } else if (state.desktop.targetWidth > 0 && state.desktop.targetHeight > 0) {
                    state.renderer->resize(
                        static_cast<UINT>(state.desktop.targetWidth),
                        static_cast<UINT>(state.desktop.targetHeight)
                    );
                }
            }
        } else {
            MessageBoxW(
                hwnd,
                L"Masaüstü duvar kağıdı katmanı doğrulanamadı; güvenli modda pencere olarak devam ediliyor.",
                L"Background Engine",
                MB_OK | MB_ICONWARNING
            );
        }
    } else {
        platform::detachFromDesktop(
            reinterpret_cast<std::uintptr_t>(hwnd),
            state.desktop,
            true
        );
        state.isAutoPaused = false;
        applyDarkWindowChrome(hwnd);
        if (state.renderer && state.renderer->initialize(hwnd)) {
            applyScene(hwnd, state, state.currentScene, true);
        }
        updateWindowTitle(hwnd, state);
    }
}

LRESULT CALLBACK WindowProc(HWND hwnd, UINT uMsg, WPARAM wParam, LPARAM lParam) {
    auto* state = reinterpret_cast<AppState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));

    switch (uMsg) {
        case WM_NCCREATE: {
            const auto* createStruct = reinterpret_cast<const CREATESTRUCTW*>(lParam);
            SetWindowLongPtrW(
                hwnd,
                GWLP_USERDATA,
                reinterpret_cast<LONG_PTR>(createStruct->lpCreateParams)
            );
            return TRUE;
        }

        case WM_ERASEBKGND:
            return 1;

        case WM_SIZE: {
            if (state && state->renderer) {
                state->isMinimized = (!state->desktop.attached && wParam == SIZE_MINIMIZED);
                if (!state->isMinimized) {
                    const UINT width = LOWORD(lParam);
                    const UINT height = HIWORD(lParam);
                    state->renderer->resize(width, height);
                }
            }
            return 0;
        }

        case WM_MOUSEMOVE: {
            if (state && state->renderer && !state->desktop.attached) {
                RECT rect{};
                GetClientRect(hwnd, &rect);
                const float width = static_cast<float>(rect.right - rect.left);
                const float height = static_cast<float>(rect.bottom - rect.top);
                if (width > 0.0f && height > 0.0f) {
                    const float nx = static_cast<float>(GET_X_LPARAM(lParam)) / width;
                    const float ny = 1.0f - (static_cast<float>(GET_Y_LPARAM(lParam)) / height);
                    state->renderer->setMousePosition(nx, ny);
                }
            }
            return 0;
        }

        case WM_CLOSE: {
            if (state && state->desktop.attached) {
                platform::detachFromDesktop(
                    reinterpret_cast<std::uintptr_t>(hwnd),
                    state->desktop,
                    false
                );
            }
            DestroyWindow(hwnd);
            return 0;
        }

        case WM_PAINT: {
            PAINTSTRUCT ps{};
            BeginPaint(hwnd, &ps);
            EndPaint(hwnd, &ps);
            return 0;
        }

        case WM_DESTROY:
            PostQuitMessage(0);
            return 0;

        default:
            break;
    }

    return DefWindowProcW(hwnd, uMsg, wParam, lParam);
}

} // namespace

int main(int argc, char* argv[]) {
    bool startOnDesktop = false;
    std::string requestedSceneId;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--desktop") == 0) {
            startOnDesktop = true;
        } else if (std::strcmp(argv[i], "--scene") == 0 && i + 1 < argc) {
            requestedSceneId = argv[++i];
        }
    }

    platform::setProcDpi();

    platform::SingleInstanceGuard singleInstance(L"Local\\BackgroundEngine_SingleInstance_Mutex");
    if (!singleInstance.isPrimaryInstance()) {
        std::cout << "[BackgroundEngine] Uygulama zaten arka planda calisiyor.\n";
        MessageBoxW(
            nullptr,
            L"Background Engine zaten çalışıyor.\nSağ alttaki ^ Sistem Tepsisi ikonundan yönetebilirsin.",
            L"Background Engine",
            MB_OK | MB_ICONINFORMATION
        );
        return 0;
    }

    const auto info = platform::probeDesktopLayers();

    auto printHex = [](const char* label, std::uintptr_t handle) {
        const auto prevFlags = std::cout.flags();
        std::cout << std::left << std::setw(18) << label
                  << ": 0x" << std::hex << std::uppercase << handle << '\n';
        std::cout.flags(prevFlags);
    };

    std::cout << "=== Desktop Layer Probe ===\n";
    std::cout << "Primary Monitor   : " << info.screenWidth << "x" << info.screenHeight << '\n';
    std::cout << "Virtual Desktop   : " << info.virtualWidth << "x" << info.virtualHeight
              << " (origin " << info.virtualX << ", " << info.virtualY << ")\n";
    std::cout << "Detected Layout   : " << platform::desktopLayoutName(info.layout) << "\n\n";

    printHex("Progman", info.progman);
    printHex("SHELLDLL_DefView", info.defView);
    printHex("DefView Parent", info.defViewParent);
    printHex("Sibling WorkerW", info.siblingWorkerW);
    printHex("Child WorkerW", info.childWorkerW);
    std::cout << "\n[Bilgi] Sag alttaki ^ Sistem Tepsisi (Tray) ikonundan masaustune uygulayabilir ve sahneleri yonetebilirsin.\n\n";

    HINSTANCE hInstance = GetModuleHandleW(nullptr);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = WindowProc;
    wc.hInstance = hInstance;
    wc.hIcon = static_cast<HICON>(LoadImageW(
        hInstance,
        MAKEINTRESOURCEW(IDI_APP_ICON),
        IMAGE_ICON,
        GetSystemMetrics(SM_CXICON),
        GetSystemMetrics(SM_CYICON),
        LR_DEFAULTCOLOR
    ));
    wc.hIconSm = static_cast<HICON>(LoadImageW(
        hInstance,
        MAKEINTRESOURCEW(IDI_APP_ICON),
        IMAGE_ICON,
        GetSystemMetrics(SM_CXSMICON),
        GetSystemMetrics(SM_CYSMICON),
        LR_DEFAULTCOLOR
    ));
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = nullptr;
    wc.lpszClassName = L"BackgroundEngineWindow";

    if (!RegisterClassExW(&wc)) {
        return 1;
    }

    graphics::Renderer renderer;
    engine::SceneRegistry registry;
    platform::DesktopInput desktopInput;

    AppState appState{};
    appState.renderer = &renderer;
    appState.registry = &registry;

    HWND hwnd = CreateWindowExW(
        0,
        wc.lpszClassName,
        L"Background Engine",
        WS_OVERLAPPEDWINDOW,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        1280,
        720,
        nullptr,
        nullptr,
        hInstance,
        &appState
    );

    if (!hwnd) {
        return 1;
    }

    applyDarkWindowChrome(hwnd);

    appState.hwnd = hwnd;
    g_mainWindow.store(hwnd);
    SetConsoleCtrlHandler(consoleCtrlHandler, TRUE);

    if (!renderer.initialize(hwnd)) {
        MessageBoxW(
            hwnd,
            L"Direct3D 11 başlatılamadı!",
            L"Background Engine",
            MB_OK | MB_ICONERROR
        );
        DestroyWindow(hwnd);
        return 1;
    }

    reloadSceneCatalog(hwnd, appState, requestedSceneId);
    if (appState.scenes.empty()) {
        MessageBoxW(
            hwnd,
            L"scenes/ klasöründe yüklenecek sahne (.ini) bulunamadı!",
            L"Background Engine",
            MB_OK | MB_ICONWARNING
        );
    }

    platform::TrayIcon trayIcon;
    trayIcon.create(
        [&](platform::TrayCommand cmd, std::size_t index) {
            switch (cmd) {
                case platform::TrayCommand::ToggleDesktop:
                    toggleDesktopMode(hwnd, appState);
                    break;
                case platform::TrayCommand::TogglePause:
                    appState.isPaused = !appState.isPaused;
                    if (appState.isPaused) {
                        appState.isAutoPaused = false;
                    }
                    updateWindowTitle(hwnd, appState);
                    break;
                case platform::TrayCommand::ToggleAutoPause:
                    appState.autoPauseEnabled = !appState.autoPauseEnabled;
                    if (!appState.autoPauseEnabled) {
                        appState.isAutoPaused = false;
                    }
                    std::cout << "[AutoPause] "
                              << (appState.autoPauseEnabled ? "Acildi." : "Kapatildi.") << '\n';
                    break;
                case platform::TrayCommand::ToggleInteractive:
                    appState.interactiveEnabled = !appState.interactiveEnabled;
                    desktopInput.reset();
                    std::cout << "[Etkilesim] "
                              << (appState.interactiveEnabled ? "Acildi." : "Kapatildi.") << '\n';
                    break;
                case platform::TrayCommand::SelectScene:
                    applyScene(hwnd, appState, index, false);
                    break;
                case platform::TrayCommand::ReloadScene:
                    applyScene(hwnd, appState, appState.currentScene, true);
                    break;
                case platform::TrayCommand::RescanScenes:
                    reloadSceneCatalog(hwnd, appState);
                    break;
                case platform::TrayCommand::Exit:
                    PostMessageW(hwnd, WM_CLOSE, 0, 0);
                    break;
            }
        },
        [&]() -> platform::TrayMenuState {
            platform::TrayMenuState menuState{};
            menuState.isAttachedToDesktop = appState.desktop.attached;
            menuState.isPaused = appState.isPaused;
            menuState.autoPauseEnabled = appState.autoPauseEnabled;
            menuState.isAutoPaused = appState.isAutoPaused;
            menuState.interactiveEnabled = appState.interactiveEnabled;
            menuState.activeSceneHasInteraction = (appState.activeController != nullptr);
            menuState.activeScene = appState.currentScene;
            menuState.scenes.reserve(appState.scenes.size());
            for (const auto& s : appState.scenes) {
                std::wstring label = s.name;
                if (!s.category.empty()) {
                    label += L"  [";
                    label += s.category;
                    label += L"]";
                }
                menuState.scenes.push_back({ std::move(label) });
            }
            return menuState;
        }
    );

    if (startOnDesktop) {
        toggleDesktopMode(hwnd, appState);
    } else {
        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);
    }

    using Clock = std::chrono::steady_clock;
    auto lastFrameTime = Clock::now();
    auto lastOcclusionCheck = Clock::now() - std::chrono::milliseconds(500);
    float elapsedSeconds = 0.0f;

    MSG msg{};
    bool running = true;

    while (running) {
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            if (msg.message == WM_QUIT) {
                running = false;
                break;
            }
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        if (!running) {
            break;
        }

        const auto loopNow = Clock::now();
        if (appState.desktop.attached && appState.autoPauseEnabled && !appState.isPaused) {
            if (loopNow - lastOcclusionCheck >= std::chrono::milliseconds(500)) {
                lastOcclusionCheck = loopNow;
                const bool shouldPause = platform::shouldAutoPauseDesktop(
                    reinterpret_cast<std::uintptr_t>(hwnd)
                );
                if (shouldPause != appState.isAutoPaused) {
                    appState.isAutoPaused = shouldPause;
                    std::cout << (shouldPause
                        ? "[AutoPause] Ekran kapandi, GPU tasarrufu icin duraklatildi.\n"
                        : "[AutoPause] Masaustu gorunur, devam ediliyor.\n");
                }
            }
        } else if (appState.isAutoPaused) {
            appState.isAutoPaused = false;
        }

        if (appState.isMinimized || appState.isPaused || appState.isAutoPaused) {
            desktopInput.reset();
            Sleep(50);
            lastFrameTime = Clock::now();
            continue;
        }

        const auto now = Clock::now();
        const float dt = std::chrono::duration<float>(now - lastFrameTime).count();
        lastFrameTime = now;
        elapsedSeconds += dt;

        const platform::DesktopInputState inputState = desktopInput.poll(
            reinterpret_cast<std::uintptr_t>(hwnd),
            appState.desktop,
            dt
        );

        if (inputState.hasPosition) {
            renderer.setMousePosition(inputState.normX, 1.0f - inputState.normY);
        }

        if (appState.activeController) {
            appState.activeController->update(dt, appState.interactiveEnabled, inputState, renderer);
        }

        renderer.render(elapsedSeconds, dt);
    }

    if (appState.desktop.attached) {
        platform::detachFromDesktop(
            reinterpret_cast<std::uintptr_t>(hwnd),
            appState.desktop,
            false
        );
    }

    appState.activeController.reset();
    trayIcon.destroy();
    renderer.shutdown();
    g_mainWindow.store(nullptr);
    g_shutdownDone.store(true);

    return static_cast<int>(msg.wParam);
}
