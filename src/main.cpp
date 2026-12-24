#include "graphics/Renderer.hpp"
#include "platform/DesktopHost.hpp"
#include "platform/DesktopInput.hpp"
#include "platform/TrayIcon.hpp"
#include "scenes/CozyCabinController.hpp"

#include <windows.h>
#include <windowsx.h>

#include <array>
#include <atomic>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <iomanip>
#include <iostream>
#include <string>

namespace {

struct ShaderPreset {
    const wchar_t* displayName;
    const wchar_t* fileName;
    const wchar_t* imageFile = nullptr;  // optional background image in assets/ (t0)
    const wchar_t* effectFile = nullptr; // optional effect map in assets/ (t1)
};

constexpr std::array<ShaderPreset, 5> kShaderPresets = {{
    { L"Noel Gecesi", L"christmas.hlsl" },
    { L"Aurora",      L"aurora.hlsl" },
    { L"Nebula",      L"nebula.hlsl" },
    { L"Silk Waves",  L"waves.hlsl" },
    { L"Noel Kulübesi", L"cozy_cabin.hlsl", L"cozy_cabin.png", L"cozy_cabin_fx.png" },
}};

constexpr std::size_t kCozyCabinPresetIndex = 4;

struct AppState {
    HWND hwnd = nullptr;
    graphics::Renderer* renderer = nullptr;
    scenes::CozyCabinController* cabinController = nullptr;
    platform::DesktopAttachment desktop{};
    std::size_t currentPreset = 0;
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
                // Give the main thread a moment to cleanly detach from desktop before exit.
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

std::wstring getExecutableDirectory() {
    std::wstring buffer(MAX_PATH, L'\0');
    DWORD len = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    while (len == buffer.size()) {
        buffer.resize(buffer.size() * 2);
        len = GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
    }
    buffer.resize(len);
    return std::filesystem::path(buffer).parent_path().wstring();
}

std::wstring resolveDataPath(const wchar_t* folder, const wchar_t* fileName) {
    namespace fs = std::filesystem;

    // Check working directory first so edited shaders/images reload immediately.
    const fs::path cwdPath = fs::current_path() / folder / fileName;
    if (fs::exists(cwdPath)) {
        return cwdPath.wstring();
    }

    // Fallback to the copies next to the executable.
    const fs::path exePath = fs::path(getExecutableDirectory()) / folder / fileName;
    return exePath.wstring();
}

std::wstring resolveShaderPath(const wchar_t* fileName) {
    return resolveDataPath(L"shaders", fileName);
}

void updateWindowTitle(HWND hwnd, const AppState& state) {
    std::wstring title = L"Desktop Engine — ";
    title += kShaderPresets[state.currentPreset].displayName;
    if (state.isPaused) {
        title += L" (Duraklatıldı)";
    }
    SetWindowTextW(hwnd, title.c_str());
}

bool applyShaderPreset(HWND hwnd, AppState& state, std::size_t presetIndex) {
    if (!state.renderer || presetIndex >= kShaderPresets.size()) {
        return false;
    }

    const auto& preset = kShaderPresets[presetIndex];
    state.renderer->clearImage();
    if (preset.imageFile && !state.renderer->loadImage(resolveDataPath(L"assets", preset.imageFile), 0)) {
        return false;
    }
    if (preset.effectFile && !state.renderer->loadImage(resolveDataPath(L"assets", preset.effectFile), 1)) {
        return false;
    }

    const std::wstring path = resolveShaderPath(preset.fileName);
    if (state.renderer->loadShader(path)) {
        state.currentPreset = presetIndex;
        if (presetIndex == kCozyCabinPresetIndex && state.cabinController) {
            state.cabinController->invalidateGpuResources();
        } else {
            state.renderer->clearDynamicMask();
            state.renderer->resetInteractiveUniforms();
        }
        updateWindowTitle(hwnd, state);
        std::wcout << L"[Shader] Loaded: " << preset.displayName
                   << L" (" << path << L")\n";
        return true;
    }

    return false;
}

void toggleDesktopMode(HWND hwnd, AppState& state) {
    if (!state.desktop.attached) {
        if (platform::attachToDesktop(reinterpret_cast<std::uintptr_t>(hwnd), state.desktop)) {
            state.isMinimized = false;
            // Re-bind the D3D11 swap chain cleanly to the newly parented/layered desktop surface.
            if (state.renderer) {
                if (state.renderer->initialize(hwnd)) {
                    applyShaderPreset(hwnd, state, state.currentPreset);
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
                L"Desktop Engine",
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
        if (state.renderer && state.renderer->initialize(hwnd)) {
            applyShaderPreset(hwnd, state, state.currentPreset);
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
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--desktop") == 0) {
            startOnDesktop = true;
        }
    }

    platform::setProcDpi();

    platform::SingleInstanceGuard singleInstance(L"Local\\DesktopEngine_SingleInstance_Mutex");
    if (!singleInstance.isPrimaryInstance()) {
        std::cout << "[DesktopEngine] Uygulama zaten arka planda calisiyor.\n";
        MessageBoxW(
            nullptr,
            L"Desktop Engine zaten çalışıyor.\nSağ alttaki ^ Sistem Tepsisi ikonundan yönetebilirsin.",
            L"Desktop Engine",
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
    std::cout << "\n[Bilgi] Sag alttaki ^ Sistem Tepsisi (Tray) ikonundan masaustune uygulayabilir ve yonetebilirsin.\n\n";

    HINSTANCE hInstance = GetModuleHandleW(nullptr);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = WindowProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = nullptr;
    wc.lpszClassName = L"DesktopEngineWindow";

    if (!RegisterClassExW(&wc)) {
        return 1;
    }

    graphics::Renderer renderer;
    scenes::CozyCabinController cabinController;
    platform::DesktopInput desktopInput;
    AppState appState{};
    appState.renderer = &renderer;
    appState.cabinController = &cabinController;

    HWND hwnd = CreateWindowExW(
        0,
        wc.lpszClassName,
        L"Desktop Engine",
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

    appState.hwnd = hwnd;
    g_mainWindow.store(hwnd);
    SetConsoleCtrlHandler(consoleCtrlHandler, TRUE);

    if (!renderer.initialize(hwnd)) {
        MessageBoxW(
            hwnd,
            L"Direct3D 11 başlatılamadı!",
            L"Desktop Engine",
            MB_OK | MB_ICONERROR
        );
        DestroyWindow(hwnd);
        return 1;
    }

    // Start with the cabin image; fall back to the procedural scenes if it is missing.
    if (!applyShaderPreset(hwnd, appState, 4) && !applyShaderPreset(hwnd, appState, 0)) {
        if (!applyShaderPreset(hwnd, appState, 1)) {
            MessageBoxW(
                hwnd,
                L"Başlangıç shader dosyası yüklenemedi!",
                L"Desktop Engine",
                MB_OK | MB_ICONWARNING
            );
        }
    }

    platform::TrayIcon trayIcon;
    trayIcon.create(
        [&](platform::TrayCommand cmd) {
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
                case platform::TrayCommand::SelectPreset0:
                    applyShaderPreset(hwnd, appState, 0);
                    break;
                case platform::TrayCommand::SelectPreset1:
                    applyShaderPreset(hwnd, appState, 1);
                    break;
                case platform::TrayCommand::SelectPreset2:
                    applyShaderPreset(hwnd, appState, 2);
                    break;
                case platform::TrayCommand::SelectPreset4:
                    applyShaderPreset(hwnd, appState, 4);
                    break;
                case platform::TrayCommand::SelectPreset3:
                    applyShaderPreset(hwnd, appState, 3);
                    break;
                case platform::TrayCommand::ReloadShader:
                    applyShaderPreset(hwnd, appState, appState.currentPreset);
                    break;
                case platform::TrayCommand::Exit:
                    PostMessageW(hwnd, WM_CLOSE, 0, 0);
                    break;
            }
        },
        [&]() -> platform::TrayMenuState {
            return {
                appState.desktop.attached,
                appState.isPaused,
                appState.autoPauseEnabled,
                appState.isAutoPaused,
                appState.interactiveEnabled,
                appState.currentPreset
            };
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

        if (appState.currentPreset == kCozyCabinPresetIndex) {
            cabinController.update(dt, appState.interactiveEnabled, inputState, renderer);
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

    trayIcon.destroy();
    renderer.shutdown();
    g_mainWindow.store(nullptr);
    g_shutdownDone.store(true);

    return static_cast<int>(msg.wParam);
}
