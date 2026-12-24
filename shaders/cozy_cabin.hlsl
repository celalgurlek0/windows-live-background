// Noel Kulubesi: the path traced still from art/cozy_cabin brought to life.
//
//   t0  assets/cozy_cabin.png      the image (rendered without snowfall)
//   t1  assets/cozy_cabin_fx.png   effect map from `scene_render --fx`:
//         R = outdoors seen through the glass, G = share of fire/candle light,
//         B = share of fairy light
//   t2  dynamic R8_UNORM mask      live wipeable interior window condensation/frost
//
// Interactive features (all 60 FPS real-time, zero offline re-render needed):
//   - Wipeable interior window condensation/frost with crystalline refraction,
//     gradual refreezing, and physical candle-heat melting plumes.
//   - Clickable fireplace: stokes flames, boosts whole-room 3D firelight bounce,
//     and bursts rising embers up the firebox.
//   - Clickable Christmas tree: cycles 4 lighting moods (Classic / Wave / Festive / Off).
//   - Clickable window sill candles: blow out (with curling smoke wisp) or relight.

cbuffer FrameConstants : register(b0) {
    float  time;
    float  deltaTime;
    float2 resolution;
    float2 mouse;
    float2 padding;

    // Interactive state slots (filled by CozyCabinController)
    float4 interactive0; // x=fireLevel, y=camPanX, z=sparkBurstAge, w=treeMode
    float4 interactive1; // x=treeBrightness, y=treePulseAge, z=leftCandleLit, w=rightCandleLit
    float4 interactive2; // x=leftSmokeAge, y=rightSmokeAge, zw=frostRectMin
    float4 interactive3; // xy=frostRectMax, z=camPanY, w=interactiveActive
};

Texture2D    sceneImage    : register(t0);
Texture2D    effectMap     : register(t1);
Texture2D    frostMask     : register(t2);
SamplerState linearSampler : register(s0);

// ---- Must match art/cozy_cabin/params.hlsl --------------------------------
static const float3 CAM_POS      = float3(0.10, 1.30, 5.30);
static const float3 CAM_TARGET   = float3(-0.05, 1.20, 0.0);
static const float  CAM_VFOV     = 50.0;
static const float  APERTURE     = 0.026;
static const float  FOCUS_DIST   = 4.80;
static const float  EXPOSURE     = 12.0;
static const float  OUTSIDE_Z    = -0.36;
static const float  OUTSIDE_MOON = 0.2;
static const float3 FIRE_BASE    = float3(2.175, 0.27, 0.36);
static const float  FIREBOX_TOP  = 0.92;   // sparks above this disappear up the chimney
static const float3 LEFT_CANDLE_FLAME  = float3(-0.84, 1.075, 0.06);
static const float3 RIGHT_CANDLE_FLAME = float3(0.420, 1.025, 0.09);

// ---- Effect strengths --------------------------------------------------------
static const float SNOW_DENSITY  = 0.22;
static const float SNOW_SIZE     = 0.0085;  // base flake radius in meters
static const float SNOW_SPEED    = 0.56;    // meters per second
static const float FIRE_FLICKER  = 0.16;    // brightness swing of the fire light
static const float FLAME_WARP    = 1.0;
static const int   SPARK_COUNT   = 18;
static const float TWINKLE       = 0.55;

struct VSOutput {
    float4 position : SV_POSITION;
    float2 uv       : TEXCOORD0;
};

VSOutput VSMain(uint vertexId : SV_VertexID) {
    VSOutput output;
    float2 uv = float2((vertexId << 1) & 2, vertexId & 2);
    output.uv = uv;
    output.position = float4(uv * float2(2.0f, -2.0f) + float2(-1.0f, 1.0f), 0.0f, 1.0f);
    return output;
}

// ---- Helpers -------------------------------------------------------------------
float hash11(float p) {
    p = frac(p * 0.1031f);
    p *= p + 33.33f;
    p *= p + p;
    return frac(p);
}

float2 hash22(float2 p) {
    float3 p3 = frac(p.xyx * float3(0.1031f, 0.1030f, 0.0973f));
    p3 += dot(p3, p3.yzx + 33.33f);
    return frac((p3.xx + p3.yz) * p3.zy);
}

float noise1(float x) {
    float i = floor(x);
    float f = frac(x);
    return lerp(hash11(i), hash11(i + 1.0f), f * f * (3.0f - 2.0f * f));
}

float noise2(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0f - 2.0f * f);
    float a = hash22(i).x;
    float b = hash22(i + float2(1, 0)).x;
    float c = hash22(i + float2(0, 1)).x;
    float d = hash22(i + float2(1, 1)).x;
    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

// same display transform as the renderer: ACES filmic, then sRGB
float3 toDisplay(float3 hdr) {
    float3 x = hdr * EXPOSURE;
    x = saturate((x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f));
    return lerp(12.92f * x, 1.055f * pow(max(x, 1e-6f), 1.0f / 2.4f) - 0.055f, step(0.0031308f, x));
}

struct Camera {
    float3 fw;
    float3 rt;
    float3 up;
    float tanH;
};

Camera makeCamera() {
    Camera c;
    c.fw = normalize(CAM_TARGET - CAM_POS);
    c.rt = normalize(cross(c.fw, float3(0.0f, 1.0f, 0.0f)));
    c.up = cross(c.rt, c.fw);
    c.tanH = tan(radians(CAM_VFOV) * 0.5f);
    return c;
}

// image uv (0..1, y down) -> view ray, matching the renderer's camera
float3 imageRay(Camera c, float2 uv, float imageAspect) {
    float2 q = float2((uv.x - 0.5f) * imageAspect, 0.5f - uv.y);
    return normalize(c.fw + (q.x * c.rt + q.y * c.up) * (2.0f * c.tanH));
}

// world point -> image uv
float2 projectToImage(Camera c, float3 p, float imageAspect) {
    float3 v = p - CAM_POS;
    float z = max(dot(v, c.fw), 1e-3f);
    float2 q = float2(dot(v, c.rt), dot(v, c.up)) / (z * 2.0f * c.tanH);
    return float2(q.x / imageAspect + 0.5f, 0.5f - q.y);
}

// Synchronous whole-room firelight flicker (zero spatial phase bands across the walls!).
float fireFlicker(float energy) {
    float n = 0.55f * noise1(time * 6.3f) + 0.30f * noise1(time * 13.1f + 4.0f) + 0.15f * noise1(time * 27.0f + 9.0f);
    float swing = FIRE_FLICKER * (0.90f + 0.20f * saturate(energy - 0.8f));
    return 1.0f + swing * (n - 0.5f) * 2.0f;
}

// ---- Cinematic 14-Layer 3D Depth-of-Field Snowfall -------------------------------
float4 snowfall(float3 camOrigin, float3 rd, float pixelAngle, float cabinWarmFlicker) {
    float3 acc = 0;
    float alpha = 0;

    float gustWave = 0.11f * sin(time * 0.38f) + 0.045f * cos(time * 0.87f);
    float wrappedT = fmod(time, 3600.0f);

    [loop] for (int k = 0; k < 14; ++k) {
        float fk = float(k);
        float depth = 0.14f * pow(1.42f, fk);
        float t = (OUTSIDE_Z - depth - camOrigin.z) / rd.z;
        if (t <= 0.0f) continue;

        float3 p = camOrigin + rd * t;
        float s = 0.068f + 0.032f * depth;

        float layerSpeed = SNOW_SPEED * (0.78f + 0.032f * fk);
        float layerWind  = 0.16f * wrappedT + gustWave * (0.85f + 0.25f * sin(fk * 1.7f));
        float2 sp = (p.xy + float2(layerWind, layerSpeed * wrappedT)) / s
                  + float2(19.3f * fk, 5.7f * fk);

        float2 cell = floor(sp);
        float2 fracP = frac(sp);

        float coc = APERTURE * abs(t - FOCUS_DIST) / max(FOCUS_DIST, 0.5f);
        float minPixR = t * pixelAngle * 1.15f;

        float2 stepDir = step(0.5f, fracP) * 2.0f - 1.0f;
        [unroll] for (int oy = 0; oy <= 1; ++oy) {
            [unroll] for (int ox = 0; ox <= 1; ++ox) {
                float2 off = float2(ox * stepDir.x, oy * stepDir.y);
                float2 cId = cell + off;
                float2 rnd = hash22(cId + fk * 13.7f);
                if (rnd.x > SNOW_DENSITY) continue;

                float2 jitter = hash22(cId + 5.3f + fk * 3.1f) - 0.5f;
                float swayX = 0.20f * sin(time * (1.0f + 1.1f * rnd.y) + rnd.y * 40.0f + fk);
                float swayY = 0.08f * cos(time * (0.8f + 0.9f * rnd.x) + rnd.x * 30.0f);
                float2 rel = (fracP - 0.5f - off - jitter * 0.52f - float2(swayX, swayY)) * s;
                rel.y *= 0.84f;

                float r = SNOW_SIZE * lerp(0.58f, 1.38f, rnd.y);
                float softR = max(r + coc * 0.55f, minPixR);

                float dist = length(rel);
                if (dist >= softR) continue;

                float areaScale = saturate((r * r) / max(softR * softR, 1e-6f));
                float a = smoothstep(softR, softR * 0.22f, dist) * (0.38f + 0.54f * sqrt(areaScale));

                float nearWindow = exp(-depth * 0.95f) * exp(-dot(p.x + 0.20f, p.x + 0.20f) * 1.4f);
                float3 moonLit = float3(0.20f, 0.26f, 0.42f) * OUTSIDE_MOON * (0.85f + 0.30f * rnd.y);
                float3 warmSpill = float3(1.0f, 0.54f, 0.20f) * 0.095f * nearWindow * cabinWarmFlicker;
                float3 flakeCol = toDisplay(moonLit + warmSpill);

                acc += (1.0f - alpha) * a * flakeCol;
                alpha += (1.0f - alpha) * a;
            }
        }
        if (alpha > 0.96f) break;
    }
    return float4(acc, alpha);
}

// Glowing sparks drifting up from the logs + dramatic burst when fireplace is stoked.
float3 sparks(Camera c, float2 uv, float imageAspect, float pixelsPerUv, float fireLevel, float burstAge) {
    float3 col = 0;
    float levelBoost = lerp(0.65f, 1.65f, saturate((fireLevel - 0.7f) / 1.15f));

    [loop] for (int i = 0; i < SPARK_COUNT; ++i) {
        float fi = float(i);
        float life = lerp(1.4f, 2.6f, hash11(fi * 7.1f));
        float cycle = (time + hash11(fi * 3.3f) * life) / life;
        float age = frac(cycle);
        float seed = floor(cycle) * 17.0f + fi;
        float3 start = FIRE_BASE + float3((hash11(seed * 1.7f) - 0.5f) * 0.45f, 0.05f, (hash11(seed * 2.9f) - 0.5f) * 0.12f);
        float rise = age * lerp(0.45f, 0.78f, hash11(seed * 5.3f)) * (0.85f + 0.22f * fireLevel);
        float3 p = start + float3(0.05f * sin(age * 9.0f + seed), rise, 0.03f * cos(age * 7.0f + seed));
        float vis = smoothstep(FIREBOX_TOP, FIREBOX_TOP - 0.08f, p.y) * smoothstep(0.0f, 0.1f, age) * (1.0f - age);
        if (vis <= 0.0f) continue;
        float2 d = (uv - projectToImage(c, p, imageAspect)) * float2(imageAspect, 1.0f) * pixelsPerUv;
        float glow = exp(-dot(d, d) / 2.2f) + 0.25f * exp(-dot(d, d) / 14.0f);
        float flash = 0.6f + 0.4f * noise1(time * 20.0f + fi * 3.0f);
        col += float3(1.0f, 0.55f, 0.18f) * glow * vis * flash * levelBoost;
    }

    // Extra celebratory burst of golden embers when the user clicks to stoke the fire
    if (burstAge < 2.8f) {
        [loop] for (int j = 0; j < 22; ++j) {
            float fj = float(j);
            float delay = hash11(fj * 11.3f) * 0.35f;
            float t = burstAge - delay;
            if (t <= 0.0f) continue;
            float life = lerp(1.1f, 2.3f, hash11(fj * 5.7f));
            float age = t / life;
            if (age >= 1.0f) continue;

            float spreadX = (hash11(fj * 2.3f) - 0.5f) * 0.52f;
            float spreadZ = (hash11(fj * 4.1f) - 0.5f) * 0.18f;
            float3 start = FIRE_BASE + float3(spreadX * 0.55f, 0.04f, spreadZ);
            float rise = pow(saturate(age), 0.78f) * lerp(0.55f, 0.92f, hash11(fj * 8.9f));
            float swirl = 0.075f * sin(age * 13.0f + fj * 2.1f);
            float3 p = start + float3(spreadX * age * 0.5f + swirl, rise, spreadZ * age);
            float vis = smoothstep(FIREBOX_TOP + 0.04f, FIREBOX_TOP - 0.08f, p.y)
                      * smoothstep(0.0f, 0.06f, age) * pow(saturate(1.0f - age), 1.2f);
            if (vis <= 0.0f) continue;

            float2 d = (uv - projectToImage(c, p, imageAspect)) * float2(imageAspect, 1.0f) * pixelsPerUv;
            float glow = exp(-dot(d, d) / 2.8f) + 0.35f * exp(-dot(d, d) / 18.0f);
            float flash = 0.75f + 0.25f * sin(time * 28.0f + fj * 4.0f);
            col += float3(1.0f, 0.68f, 0.24f) * glow * vis * flash * 1.45f;
        }
    }

    return col;
}

// Delicate rising wisp of smoke after blowing out a window sill candle.
float3 candleSmokeWisp(float2 uv, float2 flameUv, float smokeAge, float imageAspect) {
    if (smokeAge <= 0.0f || smokeAge > 5.8f) return 0;

    float2 rel = (uv - flameUv) * float2(imageAspect, 1.0f);
    // Smoke rises upward (negative v in image UV)
    float h = -rel.y;
    if (h < -0.004f || h > 0.145f) return 0;

    float maxRise = min(smokeAge * 0.045f, 0.135f);
    float riseHead = smoothstep(maxRise, maxRise - 0.025f, h);
    float fadeTail = smoothstep(0.0f, 0.012f, h);
    float lifeFade = smoothstep(5.8f, 1.4f, smokeAge) * smoothstep(0.0f, 0.18f, smokeAge);

    float curl = 0.0065f * sin(h * 68.0f - time * 2.9f + flameUv.x * 11.0f) * smoothstep(0.0f, 0.05f, h);
    float drift = 0.012f * h * sin(time * 0.7f + flameUv.x * 5.0f);
    float width = 0.0024f + h * 0.075f;
    float dist = abs(rel.x - curl - drift);

    float strand = exp(-(dist * dist) / max(width * width, 1e-6f));
    float wispTex = 0.55f + 0.45f * noise2(float2(rel.x * 80.0f, h * 55.0f - time * 1.4f));
    float density = strand * wispTex * riseHead * fadeTail * lifeFade * (1.0f - h / 0.145f);

    return float3(0.42f, 0.47f, 0.56f) * density * 0.65f;
}

// Extinguishes / restores a sill candle flame & its immediate warm glow halo smoothly.
float3 applyCandleState(float3 col, float2 uv, float2 flameUv, float litAmount, float smokeAge, float imageAspect) {
    float offAmount = 1.0f - saturate(litAmount);
    if (offAmount > 0.001f) {
        float2 rel = (uv - flameUv) * float2(imageAspect, 1.0f);
        float dFlame = length(rel * float2(1.45f, 0.92f));
        float dHalo = length(rel);

        // Dampen the bright yellow-white flame core & warm local spill when blown out
        float flameMask = exp(-(dFlame * dFlame) / (0.014f * 0.014f));
        float haloMask = exp(-(dHalo * dHalo) / (0.068f * 0.068f));
        float warmth = saturate((col.r + col.g * 0.6f) - col.b * 1.1f);

        col *= lerp(1.0f, 0.16f, flameMask * offAmount);
        col *= lerp(1.0f, 0.56f, haloMask * warmth * offAmount * 0.85f);

        // Tiny cooling red-orange ember at the wick right after blowing it out
        if (smokeAge < 1.8f) {
            float emberGlow = exp(-dot(rel - float2(0.0f, 0.005f), rel - float2(0.0f, 0.005f)) / (0.0032f * 0.0032f));
            float emberFade = smoothstep(1.8f, 0.15f, smokeAge);
            col += float3(1.0f, 0.34f, 0.08f) * emberGlow * emberFade * 0.85f;
        }
    }

    // Add rising smoke wisp
    col += candleSmokeWisp(uv, flameUv, smokeAge, imageAspect);
    return col;
}

float4 PSMain(VSOutput input) : SV_TARGET {
    uint imageW;
    uint imageH;
    sceneImage.GetDimensions(imageW, imageH);
    float imageAspect = float(imageW) / max(float(imageH), 1.0f);
    float screenAspect = resolution.x / max(resolution.y, 1.0f);

    // Interactive uniforms (with safe defaults if unbound)
    bool interactiveOn = interactive3.w > 0.5f;
    float fireLevel      = interactiveOn ? max(interactive0.x, 0.5f) : 1.0f;
    float2 camPan        = interactiveOn ? float2(interactive0.y, interactive3.z) : float2(0.0f, 0.0f);
    float sparkBurstAge  = interactiveOn ? interactive0.z : 99.0f;
    int   treeMode       = interactiveOn ? int(interactive0.w + 0.5f) : 0;
    float treeBrightness = interactiveOn ? saturate(interactive1.x) : 1.0f;
    float treePulseAge   = interactiveOn ? interactive1.y : 99.0f;
    float leftCandleLit  = interactiveOn ? saturate(interactive1.z) : 1.0f;
    float rightCandleLit = interactiveOn ? saturate(interactive1.w) : 1.0f;
    float leftSmokeAge   = interactiveOn ? interactive2.x : 99.0f;
    float rightSmokeAge  = interactiveOn ? interactive2.y : 99.0f;
    float2 frostMin      = interactive2.zw;
    float2 frostMax      = interactive3.xy;

    // Cover fit + subtle 1.045x overscan & smooth camera sway (matches CozyCabinController::screenToImageUV)
    static const float CAMERA_ZOOM = 1.045f;
    float zoom = interactiveOn ? CAMERA_ZOOM : 1.0f;
    float2 uv = (input.uv - 0.5f) / zoom;
    float pixelsPerUv = resolution.y * zoom;
    if (screenAspect > imageAspect) {
        uv.y *= imageAspect / screenAspect;
        pixelsPerUv = (resolution.x / imageAspect) * zoom;
    } else {
        uv.x *= screenAspect / imageAspect;
    }
    uv += 0.5f + camPan;

    float4 fx = effectMap.Sample(linearSampler, uv);
    float outside = fx.r;
    float fireShare = fx.g;
    float bulbShare = fx.b;

    // flames shimmer: bright fire-lit pixels sample from a gently rising, wobbling offset
    float3 base = sceneImage.Sample(linearSampler, uv).rgb;
    float flame = smoothstep(0.8f, 0.97f, fireShare) * smoothstep(0.55f, 0.9f, max(base.r, base.g));
    if (flame > 0.0f) {
        float flameSpeed = 0.9f + 0.35f * fireLevel;
        float2 flow = float2(noise2(uv * float2(90.0f, 55.0f) - float2(0.0f, time * 2.2f * flameSpeed)),
                             noise2(uv * float2(70.0f, 40.0f) - float2(3.0f, time * 3.1f * flameSpeed))) - 0.5f;
        float2 warp = flow * float2(0.0022f, 0.0035f) * FLAME_WARP * (0.85f + 0.35f * fireLevel) * flame;
        base = sceneImage.Sample(linearSampler, uv + warp).rgb;
        base *= 1.0f + 0.14f * (noise2(uv * 120.0f - float2(0.0f, time * 4.2f)) - 0.5f) * flame;
        // Stoking the fire adds a warm golden-amber surge in the hearth flames
        float stokeGlow = max(fireLevel - 1.0f, 0.0f);
        base += float3(0.32f, 0.16f, 0.04f) * flame * stokeGlow;
    }
    float3 col = base;

    // Fire and candle light flickers synchronously across the 3D cabin via fireShare
    float flickerLocal = fireFlicker(fireLevel);
    float fireScale = fireLevel * flickerLocal;
    col *= 1.0f + fireShare * (fireScale - 1.0f);
    // Warm amber enrichment when the hearth is roaring above 100%
    if (fireLevel > 1.02f) {
        col += float3(0.08f, 0.036f, 0.008f) * fireShare * (fireLevel - 1.0f) * flickerLocal;
    }

    // Christmas tree lighting modes (Classic / Gentle Breath / Festive Sparkle / Off)
    float bulbCore = bulbShare * bulbShare * bulbShare;
    float bulbPinpoint = bulbCore * bulbShare;
    float treeMod = 1.0f;
    float3 festiveTint = 0;

    if (treeMode == 0) {
        float twinkle = (noise2(uv * float2(75.0f, 60.0f) + time * 0.55f) - 0.5f) * TWINKLE;
        treeMod = 1.0f + bulbCore * twinkle + bulbShare * 0.05f * sin(time * 1.2f);
    } else if (treeMode == 1) {
        // Soothing organic whole-tree warm breathing glow (no horizontal stripes across walls!)
        float breath = 0.5f + 0.5f * sin(time * 1.35f);
        float twinkle = (noise2(uv * float2(60.0f, 50.0f) + time * 0.35f) - 0.5f) * 0.28f;
        treeMod = lerp(0.84f, 1.18f, breath) + bulbCore * twinkle;
    } else if (treeMode == 2) {
        // Lively festive jewel sparkle across the fairy lights
        float sp1 = noise2(uv * float2(95.0f, 80.0f) + time * 1.35f);
        float sp2 = noise2(uv * float2(140.0f, 110.0f) - time * 1.15f);
        float sparkle = pow(saturate(sp1 * sp2 * 2.2f), 2.0f);
        treeMod = 0.90f + bulbCore * (sparkle * 1.15f - 0.16f) + bulbShare * 0.08f * sin(time * 2.4f);
        float huePhase = hash22(floor(uv * float2(90.0f, 60.0f))).x * 6.283f + time * 0.9f;
        festiveTint = (0.5f + 0.5f * float3(sin(huePhase), sin(huePhase + 2.1f), sin(huePhase + 4.2f)))
                    * bulbPinpoint * sparkle * 0.32f;
    }

    // Smooth fade when switching tree lights OFF (mode 3) or back ON
    float treeFinalGain = lerp(0.14f, treeMod, treeBrightness);
    col *= 1.0f + bulbShare * (treeFinalGain - 1.0f);
    col += festiveTint * treeBrightness;

    // Natural brief bulb-core sparkle pop when switching tree modes (strictly on bulbs, no screen-wide band!)
    if (treePulseAge < 0.45f && bulbPinpoint > 0.02f) {
        float pop = exp(-treePulseAge * 7.5f);
        col += float3(0.45f, 0.32f, 0.14f) * bulbPinpoint * pop * (0.25f + 0.75f * treeBrightness);
    }

    Camera cam = makeCamera();

    // Living winter outdoors through the glass: aurora shimmer + 14-layer 3D DOF snowfall + wipeable frost
    if (outside > 0.002f) {
        float3 rd = imageRay(cam, uv, imageAspect);
        // True 3D depth parallax for the outdoor snowfall when the camera sways subtly
        float3 snowCamPos = CAM_POS + cam.rt * (camPan.x * 8.0f) - cam.up * (camPan.y * 5.5f);

        // Whisper-soft living shimmer on the northern aurora high in the upper window panes
        float skyHeight = smoothstep(0.08f, 0.16f, rd.y / max(-rd.z, 0.1f));
        if (skyHeight > 0.001f) {
            float ax = rd.x / max(-rd.z, 0.1f);
            float shimmer = 0.5f + 0.5f * sin(ax * 14.0f + time * 0.55f + noise2(float2(ax * 6.0f, time * 0.18f)) * 3.0f);
            col += float3(0.015f, 0.085f, 0.070f) * skyHeight * shimmer * outside * 0.35f;
        }

        float pixelAngle = 2.0f * cam.tanH / pixelsPerUv;
        float4 snow = snowfall(snowCamPos, rd, pixelAngle, fireScale);

        // Sample live wipeable interior condensation/frost layer on the window pane
        float liveFrost = 0.0f;
        float2 winSpan = max(frostMax - frostMin, float2(1e-4f, 1e-4f));
        float2 winUv = (uv - frostMin) / winSpan;
        if (interactiveOn && all(winUv >= 0.0f) && all(winUv <= 1.0f)) {
            liveFrost = frostMask.SampleLevel(linearSampler, winUv, 0.0f).r;
        }

        // Snowfall behind the glass dims where frosted, and snaps razor-sharp where wiped clear!
        float snowVis = outside * (1.0f - liveFrost * 0.72f);
        col = col * (1.0f - snow.a * snowVis) + snow.rgb * snowVis;

        // Crystalline interior frost & condensation refraction (parts cleanly where the user wipes!)
        if (liveFrost > 0.005f) {
            float crystal1 = noise2(winUv * 42.0f + float2(2.3f, 7.1f));
            float crystal2 = noise2(winUv * 120.0f + float2(11.7f, 4.9f));
            float iceTex = 0.55f * crystal1 + 0.45f * crystal2;
            float f = saturate(liveFrost * (0.82f + 0.36f * iceTex));

            // 4-tap frosted-glass diffusion blur so frosted areas clearly diffuse the vista
            float blurRad = 0.0095f * f;
            float2 jitter = (float2(crystal1, crystal2) - 0.5f) * 0.0032f * f;
            float3 blurCol = 0.25f * (
                sceneImage.SampleLevel(linearSampler, uv + float2(blurRad, blurRad * 0.6f) + jitter, 0.0f).rgb +
                sceneImage.SampleLevel(linearSampler, uv + float2(-blurRad, blurRad * 0.6f) + jitter, 0.0f).rgb +
                sceneImage.SampleLevel(linearSampler, uv + float2(blurRad, -blurRad * 0.6f) + jitter, 0.0f).rgb +
                sceneImage.SampleLevel(linearSampler, uv + float2(-blurRad, -blurRad * 0.6f) + jitter, 0.0f).rgb
            );

            // Crisp moonlit frost & condensation haze + warm cabin firelight reflection on ice crystals
            float3 iceColor = float3(0.54f, 0.66f, 0.84f) * (0.48f + 0.36f * iceTex)
                            + float3(0.24f, 0.13f, 0.05f) * fireScale * 0.18f;
            float sparkle = pow(saturate(crystal2), 4.5f) * f * 0.36f;

            // Delicate glistening rim right along the edge of freshly wiped paths
            float wipeEdge = smoothstep(0.05f, 0.26f, liveFrost) * smoothstep(0.55f, 0.24f, liveFrost);

            float3 frosted = lerp(blurCol, iceColor, f * 0.68f) + float3(0.72f, 0.84f, 1.0f) * (sparkle + wipeEdge * 0.09f);
            col = lerp(col, frosted, saturate(f * 0.92f) * outside);
        }
    }

    // Window sill candles: blow out (dim flame + curling smoke) or relight
    if (interactiveOn) {
        float2 leftFlameUv  = projectToImage(cam, LEFT_CANDLE_FLAME, imageAspect);
        float2 rightFlameUv = projectToImage(cam, RIGHT_CANDLE_FLAME, imageAspect);
        col = applyCandleState(col, uv, leftFlameUv, leftCandleLit, leftSmokeAge, imageAspect);
        col = applyCandleState(col, uv, rightFlameUv, rightCandleLit, rightSmokeAge, imageAspect);
    }

    // Sparks in the firebox (ambient + stoke burst)
    if (fireShare > 0.55f) {
        col += sparks(cam, uv, imageAspect, pixelsPerUv, fireLevel, sparkBurstAge)
             * smoothstep(0.55f, 0.82f, fireShare);
    }

    return float4(saturate(col), 1.0f);
}
