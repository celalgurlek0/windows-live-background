#pragma once

#include "graphics/Renderer.hpp"

#include <array>
#include <filesystem>
#include <string>
#include <vector>

namespace engine {

struct SceneManifest {
    std::string id;
    std::wstring name;
    std::wstring category;
    int order = 100;
    bool isDefault = false;

    std::filesystem::path manifestPath;
    std::filesystem::path shaderPath;
    std::array<std::filesystem::path, graphics::Renderer::kImageSlots> texturePaths{};
    std::array<bool, graphics::Renderer::kImageSlots> textureOptional{};

    // Optional C++ controller identifier (empty for pure shader/image wallpapers).
    std::string controllerId;
};

// Scans "<root>/scenes/*.ini" and "<root>/scenes/*/scene.ini" (checking cwd first,
// then exe directory as fallback) and returns scenes sorted by (order, name).
std::vector<SceneManifest> discoverScenes(
    const std::filesystem::path& primaryRoot,
    const std::filesystem::path& fallbackRoot
);

} // namespace engine
