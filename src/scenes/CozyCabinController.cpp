#include "scenes/CozyCabinController.hpp"

#include <algorithm>
#include <cmath>
#include <iostream>

namespace scenes {

namespace {

struct Vec3 {
    float x, y, z;
};

Vec3 operator-(Vec3 a, Vec3 b) { return { a.x - b.x, a.y - b.y, a.z - b.z }; }
float dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
Vec3 cross(Vec3 a, Vec3 b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
Vec3 normalize(Vec3 v) {
    const float len = std::sqrt(dot(v, v));
    return (len > 1e-6f) ? Vec3{ v.x / len, v.y / len, v.z / len } : Vec3{ 0, 0, -1 };
}

// Exact camera projection matching art/cozy_cabin/params.hlsl and shaders/cozy_cabin.hlsl.
void projectWorldToImageUV(Vec3 p, float imageAspect, float& outU, float& outV) {
    constexpr Vec3 camPos{ 0.10f, 1.30f, 5.30f };
    constexpr Vec3 camTarget{ -0.05f, 1.20f, 0.0f };
    constexpr float kDegToRad = 3.14159265358979f / 180.0f;
    const float tanH = std::tan(50.0f * 0.5f * kDegToRad);

    const Vec3 fw = normalize(camTarget - camPos);
    const Vec3 rt = normalize(cross(fw, { 0.0f, 1.0f, 0.0f }));
    const Vec3 up = cross(rt, fw);

    const Vec3 v = p - camPos;
    const float z = std::max(dot(v, fw), 1e-3f);
    const float qx = dot(v, rt) / (z * 2.0f * tanH);
    const float qy = dot(v, up) / (z * 2.0f * tanH);

    outU = qx / imageAspect + 0.5f;
    outV = 0.5f - qy;
}

float smoothstep(float edge0, float edge1, float x) {
    const float t = std::clamp((x - edge0) / (edge1 - edge0), 0.0f, 1.0f);
    return t * t * (3.0f - 2.0f * t);
}

float hash21(float x, float y) {
    float p3x = std::fmod(x * 0.1031f, 1.0f);
    float p3y = std::fmod(y * 0.1031f, 1.0f);
    float p3z = p3x;
    if (p3x < 0.0f) p3x += 1.0f;
    if (p3y < 0.0f) p3y += 1.0f;
    if (p3z < 0.0f) p3z += 1.0f;
    const float d = p3x * (p3y + 33.33f) + p3y * (p3z + 33.33f) + p3z * (p3x + 33.33f);
    p3x += d;
    p3y += d;
    p3z += d;
    float r = (p3x + p3y) * p3z;
    return r - std::floor(r);
}

float valueNoise(float x, float y) {
    const float ix = std::floor(x);
    const float iy = std::floor(y);
    const float fx = x - ix;
    const float fy = y - iy;
    const float ux = fx * fx * (3.0f - 2.0f * fx);
    const float uy = fy * fy * (3.0f - 2.0f * fy);
    const float a = hash21(ix, iy);
    const float b = hash21(ix + 1.0f, iy);
    const float c = hash21(ix, iy + 1.0f);
    const float d = hash21(ix + 1.0f, iy + 1.0f);
    return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy;
}

} // namespace

CozyCabinController::CozyCabinController()
    : frostGrid(static_cast<size_t>(kFrostSize) * kFrostSize, 0.0f)
    , baseFrostGrid(static_cast<size_t>(kFrostSize) * kFrostSize, 0.0f)
    , frostUpload(static_cast<size_t>(kFrostSize) * kFrostSize, 0) {
    reset(1.6f);
}

void CozyCabinController::reset(float imageAspect) {
    fireFuel = 1.02f;
    fireLevelSmooth = 1.02f;
    sparkBurstAge = 99.0f;
    camPanX = 0.0f;
    camPanY = 0.0f;

    treeMode = 0;
    treeBrightness = 1.0f;
    treePulseAge = 99.0f;

    leftCandleOn = true;
    rightCandleOn = true;
    leftCandleLit = 1.0f;
    rightCandleLit = 1.0f;
    leftSmokeAge = 99.0f;
    rightSmokeAge = 99.0f;

    hadPrevCursor = false;
    recomputeLayout(imageAspect);
    initFrostGrid();
    frostDirty = true;
    frostUploadTimer = 0.0f;
}

void CozyCabinController::invalidateGpuResources() {
    frostDirty = true;
    frostUploadTimer = 1.0f;
}

void CozyCabinController::recomputeLayout(float imageAspect) {
    cachedImageAspect = std::max(imageAspect, 0.5f);

    // Window glass inner bounds: WIN_C = (-0.20, 1.62, -0.20), WIN_H = (0.82, 0.74)
    float u0, v0, u1, v1;
    projectWorldToImageUV({ -0.20f - 0.80f, 1.62f + 0.72f, -0.20f }, cachedImageAspect, u0, v0);
    projectWorldToImageUV({ -0.20f + 0.80f, 1.62f - 0.72f, -0.20f }, cachedImageAspect, u1, v1);
    winMinU = std::min(u0, u1);
    winMaxU = std::max(u0, u1);
    winMinV = std::min(v0, v1);
    winMaxV = std::max(v0, v1);

    // Window sill candles (flame & upper wax center)
    projectWorldToImageUV({ -0.84f, 1.03f, 0.06f }, cachedImageAspect, leftCandleU, leftCandleV);
    projectWorldToImageUV({ 0.420f, 0.98f, 0.09f }, cachedImageAspect, rightCandleU, rightCandleV);

    // Fireplace hearth & stone arch opening
    projectWorldToImageUV({ 2.175f - 0.58f, 1.08f, 0.45f }, cachedImageAspect, u0, v0);
    projectWorldToImageUV({ 2.175f + 0.58f, 0.14f, 0.45f }, cachedImageAspect, u1, v1);
    fireMinU = std::min(u0, u1);
    fireMaxU = std::max(u0, u1);
    fireMinV = std::min(v0, v1);
    fireMaxV = std::max(v0, v1);

    // Christmas tree cone (including star topper)
    projectWorldToImageUV({ -2.30f, 0.20f, 1.25f }, cachedImageAspect, treeBaseU, treeBaseV);
    projectWorldToImageUV({ -2.30f, 2.58f, 1.25f }, cachedImageAspect, treeTopU, treeTopV);
    float edgeU, edgeV;
    projectWorldToImageUV({ -2.30f + 0.88f, 0.35f, 1.25f }, cachedImageAspect, edgeU, edgeV);
    treeHalfWidthU = std::abs(edgeU - treeBaseU);
}

void CozyCabinController::initFrostGrid() {
    // Build a realistic cold-glass equilibrium frost pattern:
    // thicker crystalline frost near the wooden sash edges and mullion crossbars,
    // lighter translucent condensation across the panes so wiping reveals crisp aurora & snow.
    for (int y = 0; y < kFrostSize; ++y) {
        const float ny = (static_cast<float>(y) + 0.5f) / static_cast<float>(kFrostSize);
        for (int x = 0; x < kFrostSize; ++x) {
            const float nx = (static_cast<float>(x) + 0.5f) / static_cast<float>(kFrostSize);

            const float edgeX = std::min(nx, 1.0f - nx);
            const float edgeY = std::min(ny, 1.0f - ny);
            const float outerBorder = smoothstep(0.24f, 0.0f, std::min(edgeX, edgeY));

            // Mullion bars sit at x=0.5, y=1/3, y=2/3
            const float mX = smoothstep(0.08f, 0.0f, std::abs(nx - 0.5f));
            const float mY1 = smoothstep(0.07f, 0.0f, std::abs(ny - 0.333f));
            const float mY2 = smoothstep(0.07f, 0.0f, std::abs(ny - 0.667f));
            const float mullions = std::max(mX, std::max(mY1, mY2)) * 0.45f;

            // Organic swirling frost patches
            const float n1 = valueNoise(nx * 6.5f + 1.3f, ny * 6.5f + 2.7f);
            const float n2 = valueNoise(nx * 14.0f + 7.1f, ny * 14.0f + 4.2f);
            const float organic = 0.65f * n1 + 0.35f * n2;

            // Clear, unmistakable winter condensation/frost across panes so no-click wiping feels dramatic
            float eq = 0.56f + 0.24f * organic + 0.28f * outerBorder + mullions * (0.45f + 0.55f * organic);
            // Slightly cooler/frostier near the bottom panes
            eq += 0.12f * smoothstep(0.45f, 1.0f, ny);
            eq = std::clamp(eq, 0.44f, 0.98f);

            const size_t idx = static_cast<size_t>(y) * kFrostSize + x;
            baseFrostGrid[idx] = eq;
            frostGrid[idx] = eq;
        }
    }

    // Apply initial candle-heat melted halos so lit candles start clear.
    stepFrostSimulation(12.0f);
}

void CozyCabinController::wipeSegment(float x0, float y0, float x1, float y1, float radius, float strength) {
    const float dx = x1 - x0;
    const float dy = y1 - y0;
    const float dist = std::hypot(dx, dy);
    const int steps = std::max(1, static_cast<int>(std::ceil(dist / std::max(radius * 0.30f, 0.005f))));

    const float rPx = radius * static_cast<float>(kFrostSize);
    const int rCeil = static_cast<int>(std::ceil(rPx)) + 1;

    for (int s = 0; s <= steps; ++s) {
        const float t = (steps > 0) ? (static_cast<float>(s) / static_cast<float>(steps)) : 1.0f;
        const float cx = (x0 + dx * t) * static_cast<float>(kFrostSize);
        const float cy = (y0 + dy * t) * static_cast<float>(kFrostSize);

        const int minX = std::max(0, static_cast<int>(std::floor(cx)) - rCeil);
        const int maxX = std::min(kFrostSize - 1, static_cast<int>(std::ceil(cx)) + rCeil);
        const int minY = std::max(0, static_cast<int>(std::floor(cy)) - rCeil);
        const int maxY = std::min(kFrostSize - 1, static_cast<int>(std::ceil(cy)) + rCeil);

        for (int y = minY; y <= maxY; ++y) {
            const float py = static_cast<float>(y) + 0.5f - cy;
            for (int x = minX; x <= maxX; ++x) {
                const float px = static_cast<float>(x) + 0.5f - cx;
                const float d = std::hypot(px, py) / std::max(rPx, 1.0f);
                if (d >= 1.0f) {
                    continue;
                }
                // Soft hand-wipe profile: clean center, softly feathered wet edge
                const float falloff = 1.0f - d * d;
                const float wipe = falloff * falloff * strength;
                float& cell = frostGrid[static_cast<size_t>(y) * kFrostSize + x];
                cell = std::max(0.0f, cell * (1.0f - wipe) - wipe * 0.14f);
            }
        }
    }
    frostDirty = true;
}

void CozyCabinController::stepFrostSimulation(float dt) {
    const float winW = std::max(winMaxU - winMinU, 1e-4f);
    const float winH = std::max(winMaxV - winMinV, 1e-4f);

    // Candle heat plume centers in local window (0..1) coordinates
    const float lcX = (leftCandleU - winMinU) / winW;
    const float lcY = (leftCandleV - winMinV) / winH - 0.04f;
    const float rcX = (rightCandleU - winMinU) / winW;
    const float rcY = (rightCandleV - winMinV) / winH - 0.04f;

    // Slow natural refreezing (~85 seconds to fog back up) + faster local melting above lit candles
    const float refreezeRate = 0.0115f * dt;
    const float meltRate = 0.16f * dt;

    bool anyChanged = false;
    for (int y = 0; y < kFrostSize; ++y) {
        const float ny = (static_cast<float>(y) + 0.5f) / static_cast<float>(kFrostSize);
        for (int x = 0; x < kFrostSize; ++x) {
            const float nx = (static_cast<float>(x) + 0.5f) / static_cast<float>(kFrostSize);
            const size_t idx = static_cast<size_t>(y) * kFrostSize + x;

            float target = baseFrostGrid[idx];

            // Rising thermal plumes above lit sill candles melt the frost naturally
            if (leftCandleLit > 0.02f) {
                const float dx = (nx - lcX) * 1.15f;
                const float dy = (ny - lcY) * (ny < lcY ? 0.65f : 1.35f);
                const float d = std::hypot(dx, dy);
                const float heat = (1.0f - smoothstep(0.06f, 0.24f, d)) * leftCandleLit;
                target *= (1.0f - heat * 0.96f);
            }
            if (rightCandleLit > 0.02f) {
                const float dx = (nx - rcX) * 1.15f;
                const float dy = (ny - rcY) * (ny < rcY ? 0.65f : 1.35f);
                const float d = std::hypot(dx, dy);
                const float heat = (1.0f - smoothstep(0.06f, 0.24f, d)) * rightCandleLit;
                target *= (1.0f - heat * 0.96f);
            }

            float cur = frostGrid[idx];
            if (cur < target - 0.001f) {
                // Colder edges refreeze slightly faster than the warm glass center
                const float edgeBoost = 1.0f + 0.65f * baseFrostGrid[idx];
                cur = std::min(target, cur + refreezeRate * edgeBoost);
                frostGrid[idx] = cur;
                anyChanged = true;
            } else if (cur > target + 0.001f) {
                cur = std::max(target, cur - meltRate);
                frostGrid[idx] = cur;
                anyChanged = true;
            }
        }
    }

    if (anyChanged) {
        frostDirty = true;
    }
}

void CozyCabinController::screenToImageUV(
    float sx,
    float sy,
    float screenAspect,
    float& outU,
    float& outV
) const {
    // Matches the exact cover-fit + subtle camera sway transform in shaders/cozy_cabin.hlsl.
    float u = (sx - 0.5f) / kCameraZoom;
    float v = (sy - 0.5f) / kCameraZoom;
    if (screenAspect > cachedImageAspect) {
        v *= cachedImageAspect / screenAspect;
    } else {
        u *= screenAspect / cachedImageAspect;
    }
    outU = u + 0.5f + camPanX;
    outV = v + 0.5f + camPanY;
}

void CozyCabinController::update(
    float deltaSeconds,
    bool interactiveEnabled,
    const platform::DesktopInputState& input,
    graphics::Renderer& renderer
) {
    const float dt = std::clamp(deltaSeconds, 0.0f, 0.1f);
    const float imgAspect = renderer.getImageAspect(0);
    if (std::abs(imgAspect - cachedImageAspect) > 0.005f) {
        recomputeLayout(imgAspect);
        frostDirty = true;
    }

    const float viewW = static_cast<float>(std::max<UINT>(renderer.getViewportWidth(), 1));
    const float viewH = static_cast<float>(std::max<UINT>(renderer.getViewportHeight(), 1));
    const float screenAspect = viewW / viewH;

    // Smooth cinematic camera sway following pointer position (settles to center when inactive)
    const float targetPanX = (interactiveEnabled && input.hasPosition)
        ? std::clamp((input.normX - 0.5f) * 2.0f, -1.0f, 1.0f) * kMaxPanX
        : 0.0f;
    const float targetPanY = (interactiveEnabled && input.hasPosition)
        ? std::clamp((input.normY - 0.5f) * 2.0f, -1.0f, 1.0f) * kMaxPanY
        : 0.0f;
    const float panLerp = 1.0f - std::exp(-dt * 3.0f);
    camPanX += (targetPanX - camPanX) * panLerp;
    camPanY += (targetPanY - camPanY) * panLerp;

    // ---- Process safe desktop/window interactions ----
    if (interactiveEnabled && input.onSurface && input.hasPosition) {
        float u = 0.5f;
        float v = 0.5f;
        screenToImageUV(input.normX, input.normY, screenAspect, u, v);

        // 1) Window frost wiping: effortless NO-CLICK wiping when moving cursor across the glass
        //    (no need to hold mouse button on Windows desktop, so no blue selection marquee!).
        const bool inWinNow = (u >= winMinU && u <= winMaxU && v >= winMinV && v <= winMaxV);
        const bool inWinPrev = hadPrevCursor &&
            (prevImageU >= winMinU && prevImageU <= winMaxU && prevImageV >= winMinV && prevImageV <= winMaxV);

        if (hadPrevCursor && (inWinNow || inWinPrev)) {
            const float moveDist = std::hypot(u - prevImageU, v - prevImageV);
            if (moveDist > 0.0004f && moveDist < 0.40f) {
                const float winW = std::max(winMaxU - winMinU, 1e-4f);
                const float winH = std::max(winMaxV - winMinV, 1e-4f);
                const float wx0 = (prevImageU - winMinU) / winW;
                const float wy0 = (prevImageV - winMinV) / winH;
                const float wx1 = (u - winMinU) / winW;
                const float wy1 = (v - winMinV) / winH;

                // Bold, clean single-pass wipe just by moving the mouse over the window!
                const float brushRadius = 0.095f;
                const float brushStrength = 0.90f;
                wipeSegment(wx0, wy0, wx1, wy1, brushRadius, brushStrength);
            }
        }

        // 2) Clean single clicks on interactive cabin objects
        if (input.leftClicked) {
            const float distLeftCandle = std::hypot((u - leftCandleU) * cachedImageAspect, v - leftCandleV);
            const float distRightCandle = std::hypot((u - rightCandleU) * cachedImageAspect, v - rightCandleV);

            if (distLeftCandle < 0.042f) {
                leftCandleOn = !leftCandleOn;
                if (!leftCandleOn) {
                    leftSmokeAge = 0.0f;
                } else {
                    leftSmokeAge = 99.0f;
                }
                std::cout << "[Kulube] Sol pencere mumu "
                          << (leftCandleOn ? "yakildi.\n" : "sonduruldu.\n");
            } else if (distRightCandle < 0.042f) {
                rightCandleOn = !rightCandleOn;
                if (!rightCandleOn) {
                    rightSmokeAge = 0.0f;
                } else {
                    rightSmokeAge = 99.0f;
                }
                std::cout << "[Kulube] Sag pencere mumu "
                          << (rightCandleOn ? "yakildi.\n" : "sonduruldu.\n");
            } else if (u >= fireMinU && u <= fireMaxU && v >= fireMinV && v <= fireMaxV) {
                fireFuel = std::min(fireFuel + 0.28f, 1.45f);
                sparkBurstAge = 0.0f;
                std::cout << "[Kulube] Somine harlandi! (Ates gucu: "
                          << static_cast<int>(fireFuel * 100.0f) << "%)\n";
            } else if (v >= treeTopV - 0.03f && v <= treeBaseV + 0.04f) {
                // Conical hit test around the Christmas tree + star topper
                const float heightFrac = std::clamp(
                    (v - treeTopV) / std::max(treeBaseV - treeTopV, 0.01f),
                    0.0f,
                    1.0f
                );
                const float halfW = 0.028f + treeHalfWidthU * (0.12f + 0.92f * heightFrac);
                if (std::abs(u - treeBaseU) <= halfW) {
                    treeMode = (treeMode + 1) % 4;
                    treePulseAge = 0.0f;
                    static constexpr const char* kModeNames[4] = {
                        "Sicak Klasik",
                        "Yavas Nefes",
                        "Senlikli Parilti",
                        "Kapali (Sadece Somine)"
                    };
                    std::cout << "[Kulube] Agac isik modu: " << kModeNames[treeMode] << '\n';
                }
            }
        }

        prevImageU = u;
        prevImageV = v;
        hadPrevCursor = true;
    } else {
        hadPrevCursor = false;
    }

    // ---- Advance smooth physical timers ----
    // Fire slowly relaxes toward a warm glowing baseline (0.82) so it stays cozy even unattended
    constexpr float kEmberBaseline = 0.82f;
    if (fireFuel > kEmberBaseline) {
        fireFuel = std::max(kEmberBaseline, fireFuel - dt * (0.0075f + 0.024f * (fireFuel > 1.0f ? (fireFuel - 1.0f) : 0.0f)));
    }
    const float fireLerp = 1.0f - std::exp(-dt * 4.5f);
    fireLevelSmooth += (fireFuel - fireLevelSmooth) * fireLerp;

    sparkBurstAge = std::min(sparkBurstAge + dt, 99.0f);

    const float targetTreeBright = (treeMode == 3) ? 0.0f : 1.0f;
    treeBrightness += (targetTreeBright - treeBrightness) * (1.0f - std::exp(-dt * 5.0f));
    treePulseAge = std::min(treePulseAge + dt, 99.0f);

    const float targetLeftLit = leftCandleOn ? 1.0f : 0.0f;
    const float targetRightLit = rightCandleOn ? 1.0f : 0.0f;
    leftCandleLit += (targetLeftLit - leftCandleLit) * (1.0f - std::exp(-dt * 8.0f));
    rightCandleLit += (targetRightLit - rightCandleLit) * (1.0f - std::exp(-dt * 8.0f));

    leftSmokeAge = std::min(leftSmokeAge + dt, 99.0f);
    rightSmokeAge = std::min(rightSmokeAge + dt, 99.0f);

    // ---- Advance & upload dynamic frost mask ----
    stepFrostSimulation(dt);

    frostUploadTimer += dt;
    if (frostDirty && frostUploadTimer >= 0.025f) {
        frostUploadTimer = 0.0f;
        frostDirty = false;
        const size_t total = frostGrid.size();
        for (size_t i = 0; i < total; ++i) {
            const float clamped = std::clamp(frostGrid[i], 0.0f, 1.0f);
            frostUpload[i] = static_cast<std::uint8_t>(clamped * 255.0f + 0.5f);
        }
        renderer.updateDynamicMask(
            static_cast<UINT>(kFrostSize),
            static_cast<UINT>(kFrostSize),
            frostUpload.data()
        );
    }

    // ---- Push interactive uniforms to shader ----
    graphics::InteractiveUniforms u{};
    u.slot0[0] = fireLevelSmooth;
    u.slot0[1] = camPanX;
    u.slot0[2] = sparkBurstAge;
    u.slot0[3] = static_cast<float>(treeMode);

    u.slot1[0] = treeBrightness;
    u.slot1[1] = treePulseAge;
    u.slot1[2] = leftCandleLit;
    u.slot1[3] = rightCandleLit;

    u.slot2[0] = leftSmokeAge;
    u.slot2[1] = rightSmokeAge;
    u.slot2[2] = winMinU;
    u.slot2[3] = winMinV;

    u.slot3[0] = winMaxU;
    u.slot3[1] = winMaxV;
    u.slot3[2] = camPanY;
    u.slot3[3] = interactiveEnabled ? 1.0f : 0.0f;

    renderer.setInteractiveUniforms(u);
}

} // namespace scenes
