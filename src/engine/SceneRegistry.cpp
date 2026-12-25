#include "engine/SceneRegistry.hpp"

#ifdef DESKTOP_ENGINE_HAS_COZY_CABIN
#include "scenes/CozyCabinController.hpp"
#endif

#include <iostream>

namespace engine {

SceneRegistry::SceneRegistry() {
#ifdef DESKTOP_ENGINE_HAS_COZY_CABIN
    registerController("cozy_cabin", []() {
        return std::make_unique<scenes::CozyCabinController>();
    });
#endif
}

void SceneRegistry::registerController(const std::string& id, Factory factory) {
    factories[id] = std::move(factory);
}

std::unique_ptr<ISceneController> SceneRegistry::create(const std::string& id) const {
    if (id.empty()) {
        return nullptr;
    }
    const auto it = factories.find(id);
    if (it == factories.end()) {
        std::cerr << "[SceneRegistry] Unknown controller id: " << id << '\n';
        return nullptr;
    }
    return it->second();
}

} // namespace engine
