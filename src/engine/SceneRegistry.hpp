#pragma once

#include "engine/ISceneController.hpp"

#include <functional>
#include <memory>
#include <string>
#include <unordered_map>

namespace engine {

// Maps manifest `controller=<id>` strings to C++ interactive controller instances.
// Adding a new interactive game or scene only requires implementing ISceneController
// and registering its ID here; main.cpp, Renderer, and TrayIcon never need changes.
class SceneRegistry {
public:
    using Factory = std::function<std::unique_ptr<ISceneController>()>;

    SceneRegistry();

    void registerController(const std::string& id, Factory factory);
    std::unique_ptr<ISceneController> create(const std::string& id) const;

private:
    std::unordered_map<std::string, Factory> factories;
};

} // namespace engine
