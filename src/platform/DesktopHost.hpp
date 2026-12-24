#pragma once

#include <cstdint>

namespace platform {

enum class DesktopLayout {
    Unknown,
    ClassicSiblingWorkerW,      // Win10 / Win11 pre-24H2 (top-level sibling WorkerW)
    RaisedDesktopChildWorkerW,  // Win11 24H2+ (Progman -> SHELLDLL_DefView + child WorkerW)
};

struct DesktopProbeResult {
    int screenWidth = 0;
    int screenHeight = 0;
    int virtualX = 0;
    int virtualY = 0;
    int virtualWidth = 0;
    int virtualHeight = 0;
    std::uintptr_t progman = 0;
    std::uintptr_t defView = 0;
    std::uintptr_t defViewParent = 0;
    std::uintptr_t childWorkerW = 0;
    std::uintptr_t siblingWorkerW = 0;
    DesktopLayout layout = DesktopLayout::Unknown;
};

struct DesktopAttachment {
    bool attached = false;
    DesktopLayout layout = DesktopLayout::Unknown;
    std::uintptr_t hostWindow = 0;
    std::intptr_t savedStyle = 0;
    std::intptr_t savedExStyle = 0;
    int savedX = 100;
    int savedY = 100;
    int savedWidth = 1280;
    int savedHeight = 720;
    int targetWidth = 0;
    int targetHeight = 0;
    int virtualX = 0;
    int virtualY = 0;
};

// RAII guard ensuring only one instance of DesktopEngine runs per user session.
class SingleInstanceGuard {
public:
    explicit SingleInstanceGuard(const wchar_t* mutexName);
    ~SingleInstanceGuard();

    SingleInstanceGuard(const SingleInstanceGuard&) = delete;
    SingleInstanceGuard& operator=(const SingleInstanceGuard&) = delete;

    bool isPrimaryInstance() const { return primary; }

private:
    void* mutexHandle = nullptr;
    bool primary = false;
};

void setProcDpi();
DesktopProbeResult probeDesktopLayers();
const char* desktopLayoutName(DesktopLayout layout);

// Safely attaches a window behind desktop icons (supports both Win10/11 classic and Win11 24H2+).
bool attachToDesktop(std::uintptr_t windowHandle, DesktopAttachment& state);

// Cleanly detaches from desktop and refreshes Explorer wallpaper so no stale frame remains.
void detachFromDesktop(std::uintptr_t windowHandle, DesktopAttachment& state, bool restorePreviewWindow);

// Returns true when rendering should pause automatically (fullscreen game/app, all monitors
// occluded by maximized windows, or lock screen / display off).
bool shouldAutoPauseDesktop(std::uintptr_t ownWindowHandle);

} // namespace platform
