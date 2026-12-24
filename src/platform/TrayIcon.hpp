#pragma once

#include <cstddef>
#include <functional>

namespace platform {

enum class TrayCommand {
    ToggleDesktop,
    TogglePause,
    ToggleAutoPause,
    ToggleInteractive,
    SelectPreset0,
    SelectPreset1,
    SelectPreset2,
    SelectPreset3,
    SelectPreset4,
    ReloadShader,
    Exit,
};

struct TrayMenuState {
    bool isAttachedToDesktop = false;
    bool isPaused = false;
    bool autoPauseEnabled = true;
    bool isAutoPaused = false;
    bool interactiveEnabled = true;
    std::size_t activePreset = 0;
};

class TrayIcon {
public:
    using CommandCallback = std::function<void(TrayCommand)>;
    using StateProvider = std::function<TrayMenuState()>;

    TrayIcon() = default;
    ~TrayIcon();

    TrayIcon(const TrayIcon&) = delete;
    TrayIcon& operator=(const TrayIcon&) = delete;

    bool create(CommandCallback onCommand, StateProvider getState);
    void destroy();

private:
    struct Impl;
    Impl* impl = nullptr;
};

} // namespace platform
