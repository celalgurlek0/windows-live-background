#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include "engine/SceneManifest.hpp"

#include <windows.h>

#include <algorithm>
#include <cctype>
#include <fstream>
#include <iostream>
#include <set>

namespace engine {

namespace {

std::string trimAscii(std::string s) {
    auto isSpace = [](unsigned char c) { return std::isspace(c) != 0; };
    while (!s.empty() && isSpace(static_cast<unsigned char>(s.front()))) {
        s.erase(s.begin());
    }
    while (!s.empty() && isSpace(static_cast<unsigned char>(s.back()))) {
        s.pop_back();
    }
    return s;
}

std::string toLowerAscii(std::string s) {
    for (char& ch : s) {
        ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
    }
    return s;
}

std::wstring utf8ToWide(const std::string& utf8) {
    if (utf8.empty()) {
        return {};
    }
    const int needed = MultiByteToWideChar(
        CP_UTF8,
        0,
        utf8.data(),
        static_cast<int>(utf8.size()),
        nullptr,
        0
    );
    if (needed <= 0) {
        return {};
    }
    std::wstring wide(static_cast<size_t>(needed), L'\0');
    MultiByteToWideChar(
        CP_UTF8,
        0,
        utf8.data(),
        static_cast<int>(utf8.size()),
        wide.data(),
        needed
    );
    return wide;
}

bool parseBool(const std::string& value) {
    const std::string v = toLowerAscii(trimAscii(value));
    return v == "1" || v == "true" || v == "yes" || v == "on";
}

std::filesystem::path resolveAssetPath(
    const std::string& rawUtf8,
    const std::filesystem::path& manifestDir,
    const std::filesystem::path& primaryRoot,
    const std::filesystem::path& fallbackRoot
) {
    namespace fs = std::filesystem;
    if (rawUtf8.empty()) {
        return {};
    }

    const fs::path rel(utf8ToWide(rawUtf8));
    if (rel.is_absolute()) {
        return rel;
    }

    // 1. Self-contained scene folder (next to scene.ini)
    const fs::path local = manifestDir / rel;
    if (fs::exists(local)) {
        return local;
    }

    // 2. Primary workspace root (e.g. working directory so live edits reload immediately)
    const fs::path inPrimary = primaryRoot / rel;
    if (fs::exists(inPrimary)) {
        return inPrimary;
    }

    // 3. Fallback executable directory
    const fs::path inFallback = fallbackRoot / rel;
    if (fs::exists(inFallback)) {
        return inFallback;
    }

    // Return primary candidate so caller can report a clear missing-file path if required.
    return inPrimary;
}

bool parseManifestFile(
    const std::filesystem::path& filePath,
    const std::filesystem::path& primaryRoot,
    const std::filesystem::path& fallbackRoot,
    SceneManifest& out
) {
    std::ifstream in(filePath, std::ios::binary);
    if (!in.is_open()) {
        return false;
    }

    out = SceneManifest{};
    out.manifestPath = filePath;
    out.id = filePath.stem().string();
    if (toLowerAscii(out.id) == "scene" && filePath.has_parent_path()) {
        out.id = filePath.parent_path().filename().string();
    }

    const std::filesystem::path manifestDir = filePath.parent_path();

    std::string line;
    bool firstLine = true;
    while (std::getline(in, line)) {
        if (firstLine) {
            firstLine = false;
            // Strip optional UTF-8 BOM.
            if (line.size() >= 3 &&
                static_cast<unsigned char>(line[0]) == 0xEF &&
                static_cast<unsigned char>(line[1]) == 0xBB &&
                static_cast<unsigned char>(line[2]) == 0xBF) {
                line.erase(0, 3);
            }
        }

        const std::string trimmed = trimAscii(line);
        if (trimmed.empty() || trimmed[0] == '#' || trimmed[0] == ';' || trimmed[0] == '[') {
            continue;
        }

        const size_t eq = trimmed.find('=');
        if (eq == std::string::npos) {
            continue;
        }

        const std::string key = toLowerAscii(trimAscii(trimmed.substr(0, eq)));
        const std::string val = trimAscii(trimmed.substr(eq + 1));

        if (key == "id" && !val.empty()) {
            out.id = val;
        } else if (key == "name") {
            out.name = utf8ToWide(val);
        } else if (key == "category") {
            out.category = utf8ToWide(val);
        } else if (key == "order") {
            try {
                out.order = std::stoi(val);
            } catch (...) {
                out.order = 100;
            }
        } else if (key == "default") {
            out.isDefault = parseBool(val);
        } else if (key == "shader") {
            out.shaderPath = resolveAssetPath(val, manifestDir, primaryRoot, fallbackRoot);
        } else if (key == "controller") {
            out.controllerId = toLowerAscii(val);
        } else if (key == "texture0") {
            out.texturePaths[0] = resolveAssetPath(val, manifestDir, primaryRoot, fallbackRoot);
        } else if (key == "texture1") {
            out.texturePaths[1] = resolveAssetPath(val, manifestDir, primaryRoot, fallbackRoot);
        } else if (key == "texture2") {
            out.texturePaths[2] = resolveAssetPath(val, manifestDir, primaryRoot, fallbackRoot);
        } else if (key == "texture0_optional") {
            out.textureOptional[0] = parseBool(val);
        } else if (key == "texture1_optional") {
            out.textureOptional[1] = parseBool(val);
        } else if (key == "texture2_optional") {
            out.textureOptional[2] = parseBool(val);
        }
    }

    if (out.name.empty()) {
        out.name = utf8ToWide(out.id);
    }

    if (out.shaderPath.empty()) {
        std::wcerr << L"[SceneManifest] Skipping manifest without 'shader=': "
                   << filePath.wstring() << L"\n";
        return false;
    }

    return true;
}

void collectManifestsFromRoot(
    const std::filesystem::path& scenesDir,
    const std::filesystem::path& primaryRoot,
    const std::filesystem::path& fallbackRoot,
    std::set<std::string>& seenIds,
    std::vector<SceneManifest>& results
) {
    namespace fs = std::filesystem;
    std::error_code ec;
    if (!fs::exists(scenesDir, ec) || !fs::is_directory(scenesDir, ec)) {
        return;
    }

    std::vector<fs::path> manifestFiles;
    for (const auto& entry : fs::directory_iterator(scenesDir, ec)) {
        if (entry.is_regular_file(ec)) {
            if (toLowerAscii(entry.path().extension().string()) == ".ini") {
                manifestFiles.push_back(entry.path());
            }
        } else if (entry.is_directory(ec)) {
            const fs::path nested = entry.path() / L"scene.ini";
            if (fs::is_regular_file(nested, ec)) {
                manifestFiles.push_back(nested);
            }
        }
    }

    std::sort(manifestFiles.begin(), manifestFiles.end());

    for (const auto& file : manifestFiles) {
        SceneManifest manifest{};
        if (!parseManifestFile(file, primaryRoot, fallbackRoot, manifest)) {
            continue;
        }
        const std::string key = toLowerAscii(manifest.id);
        if (seenIds.insert(key).second) {
            results.push_back(std::move(manifest));
        }
    }
}

} // namespace

std::vector<SceneManifest> discoverScenes(
    const std::filesystem::path& primaryRoot,
    const std::filesystem::path& fallbackRoot
) {
    std::vector<SceneManifest> scenes;
    std::set<std::string> seenIds;

    collectManifestsFromRoot(primaryRoot / L"scenes", primaryRoot, fallbackRoot, seenIds, scenes);
    if (fallbackRoot != primaryRoot) {
        collectManifestsFromRoot(fallbackRoot / L"scenes", primaryRoot, fallbackRoot, seenIds, scenes);
    }

    std::stable_sort(scenes.begin(), scenes.end(), [](const SceneManifest& a, const SceneManifest& b) {
        if (a.order != b.order) {
            return a.order < b.order;
        }
        return a.name < b.name;
    });

    return scenes;
}

} // namespace engine
