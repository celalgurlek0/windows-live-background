// Noel Kulubesi: the path traced still from art/cozy_cabin brought to life.
//
//   t0  assets/cozy_cabin.png      the image (rendered without snowfall)
//   t1  assets/cozy_cabin_fx.png   effect map from `scene_render --fx`:
//         R = outdoors seen through the glass, G = share of fire/candle light,
//         B = share of fairy light
//
// Features:
//   - 14 true-3D perspective depth layers of winter snowfall outside the glass with
//     camera-matched depth-of-field bokeh, gusting wind turbulence, and flickering
//     warm cabin window-light scattering on the nearest flakes.
//   - Subtle living aurora shimmer & drifting snow-mist in the night sky outside.
//   - Synchronized fire/candle flicker across the 3D stone fireplace & log walls,
//     flame shimmer, rising sparks in the firebox, and twinkling Christmas tree lights.

cbuffer FrameConstants : register(b0) {
    float  time;
    float  deltaTime;
    float2 resolution;
    float2 mouse;
    float2 padding;
};

Texture2D    sceneImage    : register(t0);
Texture2D    effectMap     : register(t1);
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

float fireFlicker(float phase) {
    float t = time + phase;
    float n = 0.55f * noise1(t * 6.3f) + 0.30f * noise1(t * 13.1f + 4.0f) + 0.15f * noise1(t * 27.0f + 9.0f);
    return 1.0f + FIRE_FLICKER * (n - 0.5f) * 2.0f;
}

// ---- Cinematic 14-Layer 3D Depth-of-Field Snowfall -------------------------------
// Evaluates 14 perspective planes outside the window glass with camera-matched DOF bokeh,
// bounded gusting wind turbulence, and warm flickering window-light scatter on near flakes.
float4 snowfall(float3 rd, float pixelAngle, float cabinWarmFlicker) {
    float3 acc = 0;
    float alpha = 0;

    // Bounded smooth gust integral (never drifts or accelerates even after hours of runtime)
    float gustWave = 0.11f * sin(time * 0.38f) + 0.045f * cos(time * 0.87f);
    float wrappedT = fmod(time, 3600.0f);

    [loop] for (int k = 0; k < 14; ++k) {
        float fk = float(k);
        // Geometric depth progression from 0.14m right outside the glass out to ~24m in the forest
        float depth = 0.14f * pow(1.42f, fk);
        float t = (OUTSIDE_Z - depth - CAM_POS.z) / rd.z;
        if (t <= 0.0f) continue;

        float3 p = CAM_POS + rd * t;
        float s = 0.068f + 0.032f * depth;

        // Wind blows stronger higher up & in the open; gentle swirl varies per depth layer
        float layerSpeed = SNOW_SPEED * (0.78f + 0.032f * fk);
        float layerWind  = 0.16f * wrappedT + gustWave * (0.85f + 0.25f * sin(fk * 1.7f));
        float2 sp = (p.xy + float2(layerWind, layerSpeed * wrappedT)) / s
                  + float2(19.3f * fk, 5.7f * fk);

        float2 cell = floor(sp);
        float2 fracP = frac(sp);

        // True physical camera circle-of-confusion radius at distance t
        float coc = APERTURE * abs(t - FOCUS_DIST) / max(FOCUS_DIST, 0.5f);
        float minPixR = t * pixelAngle * 1.15f;

        // Check 2x2 nearest sub-cells so soft bokeh orbs never clip at cell boundaries!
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
                // Slight diagonal wind-streak stretch on swiftly falling snowflakes
                rel.y *= 0.84f;

                float r = SNOW_SIZE * lerp(0.58f, 1.38f, rnd.y);
                float softR = max(r + coc * 0.55f, minPixR);

                float dist = length(rel);
                if (dist >= softR) continue;

                // Energy-conserving bokeh attenuation: larger out-of-focus orbs become softly translucent
                float areaScale = saturate((r * r) / max(softR * softR, 1e-6f));
                float a = smoothstep(softR, softR * 0.22f, dist) * (0.38f + 0.54f * sqrt(areaScale));

                // Cool moonlit snow + flickering warm amber cabin light spilling onto the nearest flakes!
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

// Glowing sparks drifting up from the logs, hidden once they rise into the chimney.
float3 sparks(Camera c, float2 uv, float imageAspect, float pixelsPerUv) {
    float3 col = 0;
    [loop] for (int i = 0; i < SPARK_COUNT; ++i) {
        float fi = float(i);
        float life = lerp(1.4f, 2.6f, hash11(fi * 7.1f));
        float cycle = (time + hash11(fi * 3.3f) * life) / life;
        float age = frac(cycle);
        float seed = floor(cycle) * 17.0f + fi;
        float3 start = FIRE_BASE + float3((hash11(seed * 1.7f) - 0.5f) * 0.45f, 0.05f, (hash11(seed * 2.9f) - 0.5f) * 0.12f);
        float rise = age * lerp(0.45f, 0.75f, hash11(seed * 5.3f));
        float3 p = start + float3(0.05f * sin(age * 9.0f + seed), rise, 0.03f * cos(age * 7.0f + seed));
        float vis = smoothstep(FIREBOX_TOP, FIREBOX_TOP - 0.08f, p.y) * smoothstep(0.0f, 0.1f, age) * (1.0f - age);
        if (vis <= 0.0f) continue;
        float2 d = (uv - projectToImage(c, p, imageAspect)) * float2(imageAspect, 1.0f) * pixelsPerUv;
        float glow = exp(-dot(d, d) / 2.2f) + 0.25f * exp(-dot(d, d) / 14.0f);
        float flash = 0.6f + 0.4f * noise1(time * 20.0f + fi * 3.0f);
        col += float3(1.0f, 0.55f, 0.18f) * glow * vis * flash;
    }
    return col;
}

float4 PSMain(VSOutput input) : SV_TARGET {
    uint imageW;
    uint imageH;
    sceneImage.GetDimensions(imageW, imageH);
    float imageAspect = float(imageW) / max(float(imageH), 1.0f);
    float screenAspect = resolution.x / max(resolution.y, 1.0f);

    // cover fit around the image center
    float2 uv = input.uv - 0.5f;
    float pixelsPerUv = resolution.y;
    if (screenAspect > imageAspect) {
        uv.y *= imageAspect / screenAspect;
        pixelsPerUv = resolution.x / imageAspect;
    } else {
        uv.x *= screenAspect / imageAspect;
    }
    uv += 0.5f;

    float4 fx = effectMap.Sample(linearSampler, uv);
    float outside = fx.r;
    float fireShare = fx.g;
    float bulbShare = fx.b;

    // flames shimmer: bright fire-lit pixels sample from a gently rising, wobbling offset
    float3 base = sceneImage.Sample(linearSampler, uv).rgb;
    float flame = smoothstep(0.8f, 0.97f, fireShare) * smoothstep(0.55f, 0.9f, max(base.r, base.g));
    if (flame > 0.0f) {
        float2 flow = float2(noise2(uv * float2(90.0f, 55.0f) - float2(0.0f, time * 2.2f)),
                             noise2(uv * float2(70.0f, 40.0f) - float2(3.0f, time * 3.1f))) - 0.5f;
        float2 warp = flow * float2(0.0022f, 0.0035f) * FLAME_WARP * flame;
        base = sceneImage.Sample(linearSampler, uv + warp).rgb;
        base *= 1.0f + 0.12f * (noise2(uv * 120.0f - float2(0.0f, time * 4.0f)) - 0.5f) * flame;
    }
    float3 col = base;

    // fire and candle light flickers on everything it reaches
    float flickerLocal = fireFlicker(uv.x * 0.9f);
    col *= 1.0f + fireShare * (flickerLocal - 1.0f);

    // fairy lights twinkle one by one, the tree glows slowly
    float twinkle = (noise2(uv * float2(75.0f, 60.0f) + time * 0.55f) - 0.5f) * TWINKLE;
    float bulbCore = bulbShare * bulbShare * bulbShare;
    col *= 1.0f + bulbCore * twinkle + bulbShare * 0.05f * sin(time * 1.2f);

    Camera cam = makeCamera();

    // living winter outdoors through the glass: subtle aurora breathing + 14-layer 3D DOF snowfall
    if (outside > 0.002f) {
        float3 rd = imageRay(cam, uv, imageAspect);

        // Whisper-soft living shimmer on the northern aurora high in the upper window panes
        float skyHeight = smoothstep(0.08f, 0.16f, rd.y / max(-rd.z, 0.1f));
        if (skyHeight > 0.001f) {
            float ax = rd.x / max(-rd.z, 0.1f);
            float shimmer = 0.5f + 0.5f * sin(ax * 14.0f + time * 0.55f + noise2(float2(ax * 6.0f, time * 0.18f)) * 3.0f);
            col += float3(0.015f, 0.085f, 0.070f) * skyHeight * shimmer * outside * 0.35f;
        }

        float pixelAngle = 2.0f * cam.tanH / pixelsPerUv;
        float4 snow = snowfall(rd, pixelAngle, flickerLocal);
        col = col * (1.0f - snow.a * outside) + snow.rgb * outside;
    }

    // sparks in the firebox
    if (fireShare > 0.6f) {
        col += sparks(cam, uv, imageAspect, pixelsPerUv) * smoothstep(0.6f, 0.85f, fireShare);
    }

    return float4(saturate(col), 1.0f);
}
