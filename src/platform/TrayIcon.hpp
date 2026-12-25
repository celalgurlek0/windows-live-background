#pragma once

#include <cstddef>
#include <functional>
#include <string>
#include <vector>

namespace platform {

enum class TrayCommand {
    ToggleDesktop,
    TogglePause,
    ToggleAutoPause,
    ToggleInteractive,
    SelectScene,
    ReloadScene,
    RescanScenes,
    Exit,
};

struct TraySceneItem {
    std::wstring label;
};

struct TrayMenuState {
    bool isAttachedToDesktop = false;
    bool isPaused = false;
    bool autoPauseEnabled = true;
    bool isAutoPaused = false;
    bool interactiveEnabled = true;
    bool activeSceneHasInteraction = false;
    std::vector<TraySceneItem> scenes;
    std::size_t activeScene = 0;
};

class TrayIcon {
public:
    using CommandCallback = std::function<void(TrayCommand, std::size_t)>;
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
