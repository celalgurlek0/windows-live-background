#pragma once

#include "graphics/Renderer.hpp"
#include "platform/DesktopInput.hpp"

#include <cstdint>
#include <vector>

namespace scenes {

// Real-time interactive simulation for the Cozy Cabin live wallpaper:
//   - Wipeable interior window condensation / frost layer (with live refreezing & candle heat)
//   - Clickable fireplace to stoke flames, intensify room firelight, and burst sparks
//   - Clickable Christmas tree to cycle lighting moods (Classic / Wave / Festive / Off)
//   - Clickable left & right window sill candles (blow out with rising smoke / relight)
class CozyCabinController {
public:
    CozyCabinController();

    // Resets simulation to fresh cozy defaults and rebuilds the frost buffer.
    void reset(float imageAspect);

    // Advances simulation, processes safe desktop/window input, and pushes state + frost mask to renderer.
    void update(
        float deltaSeconds,
        bool interactiveEnabled,
        const platform::DesktopInputState& input,
        graphics::Renderer& renderer
    );

    // Forces the frost texture to re-upload (e.g. after D3D11 device re-initialization).
    void invalidateGpuResources();

private:
    static constexpr int kFrostSize = 192;

    void recomputeLayout(float imageAspect);
    void initFrostGrid();
    void wipeSegment(float x0, float y0, float x1, float y1, float radius, float strength);
    void stepFrostSimulation(float dt);
    void screenToImageUV(float sx, float sy, float screenAspect, float& outU, float& outV) const;

    float cachedImageAspect = 1.6f;

    // Projected image-UV coordinates (0..1, y down) derived from art/cozy_cabin/params.hlsl.
    float winMinU = 0.38f, winMinV = 0.27f;
    float winMaxU = 0.58f, winMaxV = 0.55f;
    float leftCandleU = 0.40f, leftCandleV = 0.53f;
    float rightCandleU = 0.56f, rightCandleV = 0.54f;
    float fireMinU = 0.72f, fireMinV = 0.51f;
    float fireMaxU = 0.88f, fireMaxV = 0.78f;
    float treeBaseU = 0.13f, treeBaseV = 0.76f;
    float treeTopU = 0.13f, treeTopV = 0.14f;
    float treeHalfWidthU = 0.14f;

    // Fireplace state
    float fireFuel = 1.02f;        // slowly settles toward cozy ember level ~0.82; stoking boosts up to 1.45
    float fireLevelSmooth = 1.02f;
    float sparkBurstAge = 99.0f;

    // Subtle smooth camera sway (synced 1-to-1 with cozy_cabin.hlsl)
    static constexpr float kCameraZoom = 1.045f;
    static constexpr float kMaxPanX = 0.017f;
    static constexpr float kMaxPanY = 0.010f;
    float camPanX = 0.0f;
    float camPanY = 0.0f;

    // Christmas tree lighting state
    int treeMode = 0;              // 0=classic, 1=wave, 2=festive, 3=off
    float treeBrightness = 1.0f;
    float treePulseAge = 99.0f;

    // Window sill candles
    bool leftCandleOn = true;
    bool rightCandleOn = true;
    float leftCandleLit = 1.0f;
    float rightCandleLit = 1.0f;
    float leftSmokeAge = 99.0f;
    float rightSmokeAge = 99.0f;

    // Live frost buffer (0 = clear wiped glass, 1 = frosted cold glass)
    std::vector<float> frostGrid;
    std::vector<float> baseFrostGrid;
    std::vector<std::uint8_t> frostUpload;
    bool frostDirty = true;
    float frostUploadTimer = 0.0f;
    bool hadPrevCursor = false;
    float prevImageU = 0.5f;
    float prevImageV = 0.5f;
};

} // namespace scenes
