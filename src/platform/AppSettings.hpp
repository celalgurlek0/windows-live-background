#pragma once

#include "platform/TrayIcon.hpp"

#include <string>

namespace platform {

struct AppSettings {
    std::string lastSceneId;
    bool hasSavedLanguage = false;
    AppLanguage language = AppLanguage::English;
    bool autoPauseEnabled = true;
    bool interactiveEnabled = true;
    bool startOnDesktop = false;
};

// Loads/saves user preferences cleanly under HKCU\Software\BackgroundEngine
// (never creates stray files in the repository or fails in read-only directories).
AppSettings loadAppSettings();
void saveAppSettings(const AppSettings& settings);

// Manages the per-user Windows startup entry (HKCU\...\CurrentVersion\Run).
// No admin privileges required; launches with "--desktop" when enabled.
bool isStartWithWindowsEnabled();
bool setStartWithWindowsEnabled(bool enable, const std::wstring& exePath);

} // namespace platform
