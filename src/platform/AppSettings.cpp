#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "platform/AppSettings.hpp"

#include <windows.h>

namespace platform {

namespace {

constexpr const wchar_t* kSettingsSubKey = L"Software\\BackgroundEngine";
constexpr const wchar_t* kRunSubKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t* kRunValueName = L"BackgroundEngine";

std::string wideToUtf8(const std::wstring& wide) {
    if (wide.empty()) {
        return {};
    }
    const int needed = WideCharToMultiByte(
        CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), nullptr, 0, nullptr, nullptr
    );
    if (needed <= 0) {
        return {};
    }
    std::string utf8(static_cast<size_t>(needed), '\0');
    WideCharToMultiByte(
        CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), utf8.data(), needed, nullptr, nullptr
    );
    return utf8;
}

std::wstring utf8ToWide(const std::string& utf8) {
    if (utf8.empty()) {
        return {};
    }
    const int needed = MultiByteToWideChar(
        CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0
    );
    if (needed <= 0) {
        return {};
    }
    std::wstring wide(static_cast<size_t>(needed), L'\0');
    MultiByteToWideChar(
        CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), wide.data(), needed
    );
    return wide;
}

bool readRegString(HKEY root, const wchar_t* subKey, const wchar_t* valueName, std::wstring& out) {
    DWORD type = 0;
    DWORD byteSize = 0;
    LONG status = RegGetValueW(root, subKey, valueName, RRF_RT_REG_SZ, &type, nullptr, &byteSize);
    if (status != ERROR_SUCCESS || byteSize < sizeof(wchar_t)) {
        return false;
    }
    std::wstring buf(byteSize / sizeof(wchar_t), L'\0');
    status = RegGetValueW(root, subKey, valueName, RRF_RT_REG_SZ, &type, buf.data(), &byteSize);
    if (status != ERROR_SUCCESS) {
        return false;
    }
    while (!buf.empty() && buf.back() == L'\0') {
        buf.pop_back();
    }
    out = std::move(buf);
    return true;
}

bool readRegDword(HKEY root, const wchar_t* subKey, const wchar_t* valueName, DWORD& out) {
    DWORD size = sizeof(DWORD);
    return RegGetValueW(root, subKey, valueName, RRF_RT_REG_DWORD, nullptr, &out, &size) == ERROR_SUCCESS;
}

void writeRegString(HKEY key, const wchar_t* valueName, const std::wstring& value) {
    const DWORD bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
    RegSetValueExW(key, valueName, 0, REG_SZ, reinterpret_cast<const BYTE*>(value.c_str()), bytes);
}

void writeRegDword(HKEY key, const wchar_t* valueName, DWORD value) {
    RegSetValueExW(key, valueName, 0, REG_DWORD, reinterpret_cast<const BYTE*>(&value), sizeof(DWORD));
}

} // namespace

AppSettings loadAppSettings() {
    AppSettings settings{};

    std::wstring sceneW;
    if (readRegString(HKEY_CURRENT_USER, kSettingsSubKey, L"LastScene", sceneW)) {
        settings.lastSceneId = wideToUtf8(sceneW);
    }

    std::wstring langW;
    if (readRegString(HKEY_CURRENT_USER, kSettingsSubKey, L"Language", langW)) {
        if (langW == L"tr") {
            settings.hasSavedLanguage = true;
            settings.language = AppLanguage::Turkish;
        } else if (langW == L"en") {
            settings.hasSavedLanguage = true;
            settings.language = AppLanguage::English;
        }
    }

    DWORD val = 0;
    if (readRegDword(HKEY_CURRENT_USER, kSettingsSubKey, L"AutoPause", val)) {
        settings.autoPauseEnabled = (val != 0);
    }
    if (readRegDword(HKEY_CURRENT_USER, kSettingsSubKey, L"Interactive", val)) {
        settings.interactiveEnabled = (val != 0);
    }
    if (readRegDword(HKEY_CURRENT_USER, kSettingsSubKey, L"StartOnDesktop", val)) {
        settings.startOnDesktop = (val != 0);
    }

    return settings;
}

void saveAppSettings(const AppSettings& settings) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(
            HKEY_CURRENT_USER,
            kSettingsSubKey,
            0,
            nullptr,
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE,
            nullptr,
            &key,
            nullptr) != ERROR_SUCCESS) {
        return;
    }

    if (!settings.lastSceneId.empty()) {
        writeRegString(key, L"LastScene", utf8ToWide(settings.lastSceneId));
    }
    if (settings.hasSavedLanguage) {
        writeRegString(key, L"Language", settings.language == AppLanguage::Turkish ? L"tr" : L"en");
    }
    writeRegDword(key, L"AutoPause", settings.autoPauseEnabled ? 1u : 0u);
    writeRegDword(key, L"Interactive", settings.interactiveEnabled ? 1u : 0u);
    writeRegDword(key, L"StartOnDesktop", settings.startOnDesktop ? 1u : 0u);

    RegCloseKey(key);
}

bool isStartWithWindowsEnabled() {
    std::wstring existing;
    return readRegString(HKEY_CURRENT_USER, kRunSubKey, kRunValueName, existing) && !existing.empty();
}

bool setStartWithWindowsEnabled(bool enable, const std::wstring& exePath) {
    HKEY key = nullptr;
    if (RegCreateKeyExW(
            HKEY_CURRENT_USER,
            kRunSubKey,
            0,
            nullptr,
            REG_OPTION_NON_VOLATILE,
            KEY_SET_VALUE,
            nullptr,
            &key,
            nullptr) != ERROR_SUCCESS) {
        return false;
    }

    bool ok = false;
    if (enable) {
        const std::wstring command = L"\"" + exePath + L"\" --desktop";
        const DWORD bytes = static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t));
        ok = (RegSetValueExW(
                  key,
                  kRunValueName,
                  0,
                  REG_SZ,
                  reinterpret_cast<const BYTE*>(command.c_str()),
                  bytes) == ERROR_SUCCESS);
    } else {
        const LONG status = RegDeleteValueW(key, kRunValueName);
        ok = (status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND);
    }

    RegCloseKey(key);
    return ok;
}

} // namespace platform
