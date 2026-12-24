
#include "platform/DesktopHost.hpp"
#include "graphics/Renderer.hpp"

#include <iomanip>
#include <iostream>
#include <windows.h>

// Windows mesajlarını karşılayacak fonksiyon
LRESULT CALLBACK WindowProc(
    HWND hwnd,
    UINT uMsg,
    WPARAM wParam,
    LPARAM lParam
) {
    switch (uMsg) {

        case WM_PAINT: {
            PAINTSTRUCT ps;
            HDC hdc = BeginPaint(hwnd, &ps);

            EndPaint(hwnd, &ps);
            return 0;
        }

        case WM_DESTROY:
            PostQuitMessage(0);
            return 0;
    }

    return DefWindowProcW(hwnd, uMsg, wParam, lParam);
}

int main() {

    platform::setProcDpi();
    const auto info = platform::probeDesktopLayers();

    auto printHex = [](const char* label, std::uintptr_t handle) {
        std::cout << std::left << std::setw(18) << label
                  << ": 0x" << std::hex << std::uppercase << handle
                  << std::dec << '\n';
    };

    std::cout << "=== Desktop Layer Probe ===\n";
    std::cout << "Monitor Resolution: "
              << info.screenWidth << "x" << info.screenHeight << "\n\n";

    printHex("Progman", info.progman);
    printHex("SHELLDLL_DefView", info.defView);
    printHex("DefView Parent", info.defViewParent);
    printHex("Sibling WorkerW", info.siblingWorkerW);
    printHex("Child WorkerW", info.childWorkerW);

    HINSTANCE hInstance = GetModuleHandleW(nullptr);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.lpfnWndProc = WindowProc;
    wc.hInstance = hInstance;
    wc.lpszClassName = L"DesktopEngineWindow";
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);

    if (!RegisterClassExW(&wc)) {
        return 1;
    }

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
        nullptr
    );

    if (!hwnd) {
        return 1;
    }

    graphics::Renderer renderer;

    if (!renderer.initialize(hwnd)) {
        MessageBoxW(
            hwnd,
            L"Direct3D can't start!",
            L"Desktop Engine",
            MB_OK | MB_ICONERROR
        );

        return 1;
    }

    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    MSG msg{};
    bool running = true;

    // base draw loop
    while (running) {

        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {

            if (msg.message == WM_QUIT) {
                running = false;
                break;
            }

            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }

        if (running) {
            renderer.render();
        }
    }

    renderer.shutdown();

    return static_cast<int>(msg.wParam);
}
