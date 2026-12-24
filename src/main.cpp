#include "graphics/Renderer.hpp"
#include "platform/DesktopHost.hpp"

#include <windows.h>
#include <windowsx.h>

#include <array>
#include <chrono>
#include <filesystem>
#include <iomanip>
#include <iostream>
#include <string>

namespace {

struct ShaderPreset {
    const wchar_t* displayName;
    const wchar_t* fileName;
};

constexpr std::array<ShaderPreset, 3> kShaderPresets = {{
    { L"Aurora", L"aurora.hlsl" },
    { L"Nebula", L"nebula.hlsl" },
    { L"Silk Waves", L"waves.hlsl" },
}};

struct AppState {
    graphics::Renderer* renderer = nullptr;
    std::size_t currentPreset = 0;
    bool isMinimized = false;
    bool isFullscreen = false;
    WINDOWPLACEMENT savedPlacement{ sizeof(WINDOWPLACEMENT) };
};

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

std::wstring resolveShaderPath(const wchar_t* fileName) {
    namespace fs = std::filesystem;

    // Check working directory first so editing shaders/*.hlsl + pressing R hot-reloads immediately.
    const fs::path cwdPath = fs::current_path() / L"shaders" / fileName;
    if (fs::exists(cwdPath)) {
        return cwdPath.wstring();
    }

    // Fallback to shaders copied next to the executable.
    const fs::path exePath = fs::path(getExecutableDirectory()) / L"shaders" / fileName;
    return exePath.wstring();
}

void updateWindowTitle(HWND hwnd, std::size_t presetIndex) {
    std::wstring title = L"Desktop Engine — ";
    title += kShaderPresets[presetIndex].displayName;
    title += L"  [1-3: Efekt | Space: Sonraki | R: Yenile | F11: Tam Ekran | ESC: Çıkış]";
    SetWindowTextW(hwnd, title.c_str());
}

bool applyShaderPreset(HWND hwnd, AppState& state, std::size_t presetIndex) {
    if (!state.renderer || presetIndex >= kShaderPresets.size()) {
        return false;
    }

    const std::wstring path = resolveShaderPath(kShaderPresets[presetIndex].fileName);
    if (state.renderer->loadShader(path)) {
        state.currentPreset = presetIndex;
        updateWindowTitle(hwnd, presetIndex);
        std::wcout << L"[Shader] Loaded: " << kShaderPresets[presetIndex].displayName
                   << L" (" << path << L")\n";
        return true;
    }

    return false;
}

void toggleFullscreen(HWND hwnd, AppState& state) {
    const LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);

    if (!state.isFullscreen) {
        MONITORINFO mi{ sizeof(MONITORINFO) };
        if (GetWindowPlacement(hwnd, &state.savedPlacement) &&
            GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi)) {
            SetWindowLongPtrW(hwnd, GWL_STYLE, style & ~WS_OVERLAPPEDWINDOW);
            SetWindowPos(
                hwnd,
                HWND_TOP,
                mi.rcMonitor.left,
                mi.rcMonitor.top,
                mi.rcMonitor.right - mi.rcMonitor.left,
                mi.rcMonitor.bottom - mi.rcMonitor.top,
                SWP_NOOWNERZORDER | SWP_FRAMECHANGED
            );
            state.isFullscreen = true;
        }
    } else {
        SetWindowLongPtrW(hwnd, GWL_STYLE, style | WS_OVERLAPPEDWINDOW);
        SetWindowPlacement(hwnd, &state.savedPlacement);
        SetWindowPos(
            hwnd,
            nullptr,
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED
        );
        state.isFullscreen = false;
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
                state->isMinimized = (wParam == SIZE_MINIMIZED);
                if (!state->isMinimized) {
                    const UINT width = LOWORD(lParam);
                    const UINT height = HIWORD(lParam);
                    state->renderer->resize(width, height);
                }
            }
            return 0;
        }

        case WM_MOUSEMOVE: {
            if (state && state->renderer) {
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

        case WM_KEYDOWN: {
            if (state) {
                switch (wParam) {
                    case '1':
                        applyShaderPreset(hwnd, *state, 0);
                        return 0;
                    case '2':
                        applyShaderPreset(hwnd, *state, 1);
                        return 0;
                    case '3':
                        applyShaderPreset(hwnd, *state, 2);
                        return 0;
                    case VK_SPACE:
                        applyShaderPreset(hwnd, *state, (state->currentPreset + 1) % kShaderPresets.size());
                        return 0;
                    case 'R':
                        applyShaderPreset(hwnd, *state, state->currentPreset);
                        return 0;
                    case VK_F11:
                        toggleFullscreen(hwnd, *state);
                        return 0;
                    case VK_ESCAPE:
                        DestroyWindow(hwnd);
                        return 0;
                    default:
                        break;
                }
            }
            break;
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

int main() {
    platform::setProcDpi();
    const auto info = platform::probeDesktopLayers();

    auto printHex = [](const char* label, std::uintptr_t handle) {
        const auto prevFlags = std::cout.flags();
        std::cout << std::left << std::setw(18) << label
                  << ": 0x" << std::hex << std::uppercase << handle << '\n';
        std::cout.flags(prevFlags);
    };

    std::cout << "=== Desktop Layer Probe ===\n";
    std::cout << "Monitor Resolution: "
              << info.screenWidth << "x" << info.screenHeight << "\n\n";

    printHex("Progman", info.progman);
    printHex("SHELLDLL_DefView", info.defView);
    printHex("DefView Parent", info.defViewParent);
    printHex("Sibling WorkerW", info.siblingWorkerW);
    printHex("Child WorkerW", info.childWorkerW);
    std::cout << '\n';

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
    AppState appState{};
    appState.renderer = &renderer;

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

    if (!applyShaderPreset(hwnd, appState, 0)) {
        MessageBoxW(
            hwnd,
            L"Başlangıç shader dosyası (shaders/aurora.hlsl) yüklenemedi!",
            L"Desktop Engine",
            MB_OK | MB_ICONWARNING
        );
    }

    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    using Clock = std::chrono::steady_clock;
    const auto startTime = Clock::now();
    auto lastFrameTime = startTime;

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

        if (appState.isMinimized) {
            Sleep(16);
            lastFrameTime = Clock::now();
            continue;
        }

        const auto now = Clock::now();
        const float elapsed = std::chrono::duration<float>(now - startTime).count();
        const float dt = std::chrono::duration<float>(now - lastFrameTime).count();
        lastFrameTime = now;

        renderer.render(elapsed, dt);
    }

    renderer.shutdown();
    return static_cast<int>(msg.wParam);
}
