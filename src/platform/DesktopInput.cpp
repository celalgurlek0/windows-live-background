#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "platform/DesktopInput.hpp"

#include <windows.h>

#include <algorithm>
#include <cmath>
#include <cwchar>

namespace platform {

namespace {

bool isDesktopWindowClass(const wchar_t* className) {
    return std::wcscmp(className, L"SysListView32") == 0
        || std::wcscmp(className, L"SHELLDLL_DefView") == 0
        || std::wcscmp(className, L"Progman") == 0
        || std::wcscmp(className, L"WorkerW") == 0
        || std::wcscmp(className, L"FolderView") == 0;
}

bool isPointOnDesktopSurface(POINT pt, HWND ownHwnd) {
    HWND hit = WindowFromPoint(pt);
    if (!hit) {
        return false;
    }

    // Walk up the parent chain up to 4 levels: desktop icon surface is
    // SysListView32 -> SHELLDLL_DefView -> Progman/WorkerW, or our own wallpaper HWND.
    HWND cur = hit;
    for (int depth = 0; depth < 5 && cur != nullptr; ++depth) {
        if (cur == ownHwnd) {
            return true;
        }
        wchar_t className[64] = {};
        if (GetClassNameW(cur, className, 64) > 0) {
            if (isDesktopWindowClass(className)) {
                // Verify top-level root is actually Progman or WorkerW (not an Explorer folder window!).
                HWND root = GetAncestor(cur, GA_ROOT);
                if (root == ownHwnd) {
                    return true;
                }
                if (root) {
                    wchar_t rootClass[64] = {};
                    if (GetClassNameW(root, rootClass, 64) > 0) {
                        if (std::wcscmp(rootClass, L"Progman") == 0 ||
                            std::wcscmp(rootClass, L"WorkerW") == 0) {
                            return true;
                        }
                    }
                }
                return false;
            }
        }
        cur = GetParent(cur);
    }
    return false;
}

bool isPointOnPreviewWindow(POINT pt, HWND ownHwnd) {
    HWND hit = WindowFromPoint(pt);
    if (!hit) {
        return false;
    }
    return hit == ownHwnd || GetAncestor(hit, GA_ROOT) == ownHwnd;
}

} // namespace

void DesktopInput::reset() {
    initialized = false;
    prevLeftDown = false;
    prevRightDown = false;
    pressStartedOnSurface = false;
}

DesktopInputState DesktopInput::poll(
    std::uintptr_t ownWindowHandle,
    const DesktopAttachment& desktop,
    float deltaSeconds
) {
    DesktopInputState state{};
    HWND ownHwnd = reinterpret_cast<HWND>(ownWindowHandle);
    if (!ownHwnd || !IsWindow(ownHwnd)) {
        reset();
        return state;
    }

    POINT pt{};
    if (!GetCursorPos(&pt)) {
        return state;
    }

    float nx = 0.5f;
    float ny = 0.5f;
    bool validCoords = false;
    bool onSurface = false;

    if (desktop.attached) {
        if (desktop.targetWidth > 0 && desktop.targetHeight > 0) {
            nx = static_cast<float>(pt.x - desktop.virtualX)
               / static_cast<float>(desktop.targetWidth);
            ny = static_cast<float>(pt.y - desktop.virtualY)
               / static_cast<float>(desktop.targetHeight);
            validCoords = true;
            onSurface = isPointOnDesktopSurface(pt, ownHwnd)
                     && nx >= 0.0f && nx <= 1.0f
                     && ny >= 0.0f && ny <= 1.0f;
        }
    } else {
        POINT clientPt = pt;
        RECT clientRect{};
        if (ScreenToClient(ownHwnd, &clientPt) && GetClientRect(ownHwnd, &clientRect)) {
            const float w = static_cast<float>(clientRect.right - clientRect.left);
            const float h = static_cast<float>(clientRect.bottom - clientRect.top);
            if (w > 1.0f && h > 1.0f) {
                nx = static_cast<float>(clientPt.x) / w;
                ny = static_cast<float>(clientPt.y) / h;
                validCoords = true;
                onSurface = isPointOnPreviewWindow(pt, ownHwnd)
                         && nx >= 0.0f && nx <= 1.0f
                         && ny >= 0.0f && ny <= 1.0f;
            }
        }
    }

    state.onSurface = onSurface;
    state.hasPosition = validCoords;

    if (validCoords) {
        nx = std::clamp(nx, 0.0f, 1.0f);
        ny = std::clamp(ny, 0.0f, 1.0f);
        state.normX = nx;
        state.normY = ny;

        if (!initialized) {
            lastNormX = nx;
            lastNormY = ny;
            initialized = true;
        }

        state.prevNormX = lastNormX;
        state.prevNormY = lastNormY;
        state.deltaX = nx - lastNormX;
        state.deltaY = ny - lastNormY;

        const float safeDt = std::max(deltaSeconds, 1e-4f);
        state.speed = std::hypot(state.deltaX, state.deltaY) / safeDt;

        lastNormX = nx;
        lastNormY = ny;
    }

    const bool leftDownNow = (GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
    const bool rightDownNow = (GetAsyncKeyState(VK_RBUTTON) & 0x8000) != 0;

    state.leftDown = leftDownNow && onSurface;
    state.leftPressed = leftDownNow && !prevLeftDown && onSurface;
    state.leftReleased = !leftDownNow && prevLeftDown;
    state.rightPressed = rightDownNow && !prevRightDown && onSurface;

    if (state.leftPressed) {
        pressStartedOnSurface = true;
        pressStartX = state.normX;
        pressStartY = state.normY;
    }

    if (state.leftReleased) {
        if (pressStartedOnSurface && onSurface) {
            const float dragDist = std::hypot(state.normX - pressStartX, state.normY - pressStartY);
            // Treat release within ~1.8% of screen size as a clean tap/click.
            if (dragDist < 0.018f) {
                state.leftClicked = true;
            }
        }
        pressStartedOnSurface = false;
    } else if (!leftDownNow) {
        pressStartedOnSurface = false;
    }

    prevLeftDown = leftDownNow;
    prevRightDown = rightDownNow;

    return state;
}

} // namespace platform
