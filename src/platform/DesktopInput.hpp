#pragma once

#include "platform/DesktopHost.hpp"

#include <cstdint>

namespace platform {

// Safe, read-only input snapshot for interactive wallpapers & desktop games.
// In desktop wallpaper mode, input is only marked active when the cursor is
// directly over the Windows desktop surface (never inside open apps, taskbar,
// Start menu, or popups), and uses zero global hooks.
struct DesktopInputState {
    bool onSurface = false;        // true when pointer is over our canvas (desktop or preview window)
    bool hasPosition = false;      // true once a valid normalized coordinate has been captured
    float normX = 0.5f;            // 0..1 left-to-right across the rendered surface
    float normY = 0.5f;            // 0..1 top-to-bottom across the rendered surface (matches image UV)
    float prevNormX = 0.5f;
    float prevNormY = 0.5f;
    float deltaX = 0.0f;
    float deltaY = 0.0f;
    float speed = 0.0f;            // normalized units per second

    bool leftDown = false;
    bool leftPressed = false;      // rising edge while onSurface
    bool leftReleased = false;
    bool leftClicked = false;      // clean click (press + release on surface without long drag)
    bool rightPressed = false;     // rising edge while onSurface
};

class DesktopInput {
public:
    void reset();

    // Polls pointer state once per frame. Works identically in preview window mode
    // and when attached behind desktop icons on Win10 / Win11 24H2+.
    DesktopInputState poll(
        std::uintptr_t ownWindowHandle,
        const DesktopAttachment& desktop,
        float deltaSeconds
    );

private:
    bool initialized = false;
    bool prevLeftDown = false;
    bool prevRightDown = false;
    bool pressStartedOnSurface = false;
    float pressStartX = 0.0f;
    float pressStartY = 0.0f;
    float lastNormX = 0.5f;
    float lastNormY = 0.5f;
};

} // namespace platform
