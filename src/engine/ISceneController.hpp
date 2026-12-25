#pragma once

#include "graphics/Renderer.hpp"
#include "platform/DesktopInput.hpp"

namespace engine {

// Common interface for interactive wallpaper controllers and desktop mini-games.
// The core engine (main loop, renderer, desktop host, tray icon) interacts only
// through this interface and remains completely agnostic of specific scenes.
class ISceneController {
public:
    virtual ~ISceneController() = default;

    // Resets simulation state for a freshly loaded scene.
    virtual void reset(float imageAspect) = 0;

    // Advances simulation, consumes safe desktop/window input, and pushes uniforms/masks to renderer.
    virtual void update(
        float deltaSeconds,
        bool interactiveEnabled,
        const platform::DesktopInputState& input,
        graphics::Renderer& renderer
    ) = 0;

    // Called when D3D11 device resources are recreated (e.g. toggling desktop mode) or scene reloads.
    virtual void invalidateGpuResources() {}
};

} // namespace engine
