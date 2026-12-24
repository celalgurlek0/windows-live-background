// =============================================================================
//  Noel Gecesi - cinematic winter night (live wallpaper)
//  Layers (back to front): sky, aurora, moon, far mountains, misty forest rows,
//  snowfield with cabin + decorated spruce, foreground drift, framing pines,
//  falling snow, tone mapping.
// =============================================================================

cbuffer FrameConstants : register(b0) {
    float  time;
    float  deltaTime;
    float2 resolution;
    float2 mouse;
    float2 padding;
};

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

static const float TAU = 6.28318531f;

static const float3 HORIZON      = float3(0.075f, 0.110f, 0.180f);
static const float3 MIST         = float3(0.090f, 0.120f, 0.185f);
static const float3 MOON_GLOW    = float3(0.420f, 0.520f, 0.720f);
static const float3 SNOW_LIT     = float3(0.260f, 0.350f, 0.540f);
static const float3 SNOW_SHADE   = float3(0.060f, 0.095f, 0.185f);
static const float3 WARM         = float3(1.000f, 0.480f, 0.140f);
static const float3 WINDOW_LIGHT = float3(1.400f, 0.620f, 0.180f);

// -----------------------------------------------------------------------------
// Hash / noise
// -----------------------------------------------------------------------------
float hash11(float p) {
    p = frac(p * 0.1031f);
    p *= p + 33.33f;
    p *= p + p;
    return frac(p);
}

float hash21(float2 p) {
    float3 p3 = frac(float3(p.xyx) * 0.1031f);
    p3 += dot(p3, p3.yzx + 33.33f);
    return frac((p3.x + p3.y) * p3.z);
}

float2 hash22(float2 p) {
    float3 p3 = frac(float3(p.xyx) * float3(0.1031f, 0.1030f, 0.0973f));
    p3 += dot(p3, p3.yzx + 33.33f);
    return frac((p3.xx + p3.yz) * p3.zy);
}

float noise1(float x) {
    float i = floor(x);
    float f = frac(x);
    float u = f * f * (3.0f - 2.0f * f);
    return lerp(hash11(i), hash11(i + 1.0f), u);
}

float noise2(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0f - 2.0f * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0f, 0.0f));
    float c = hash21(i + float2(0.0f, 1.0f));
    float d = hash21(i + float2(1.0f, 1.0f));
    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

float fbm3(float2 p) {
    float s = 0.0f;
    float a = 0.5f;
    [unroll]
    for (int i = 0; i < 3; ++i) {
        s += a * noise2(p);
        p = p * 2.03f + float2(17.1f, 9.3f);
        a *= 0.5f;
    }
    return s / 0.875f;
}

float ridged(float n) {
    float r = 1.0f - abs(n * 2.0f - 1.0f);
    return r * r;
}

// -----------------------------------------------------------------------------
// Shape helpers
// -----------------------------------------------------------------------------
float sdBox(float2 p, float2 b) {
    float2 d = abs(p) - b;
    return length(max(d, 0.0f)) + min(max(d.x, d.y), 0.0f);
}

float sdSegment(float2 p, float2 a, float2 b) {
    float2 pa = p - a;
    float2 ba = b - a;
    float h = saturate(dot(pa, ba) / dot(ba, ba));
    return length(pa - ba * h);
}

// Signed distance to the left of the directed edge a->b (positive inside a CCW polygon).
float edgeDist(float2 p, float2 a, float2 b) {
    float2 e = b - a;
    return (e.x * (p.y - a.y) - e.y * (p.x - a.x)) / length(e);
}

float quadMask(float2 p, float2 a, float2 b, float2 c, float2 d, float aa) {
    float s = min(min(edgeDist(p, a, b), edgeDist(p, b, c)), min(edgeDist(p, c, d), edgeDist(p, d, a)));
    return smoothstep(-aa, aa, s);
}

float triMask(float2 p, float2 a, float2 b, float2 c, float aa) {
    float s = min(edgeDist(p, a, b), min(edgeDist(p, b, c), edgeDist(p, c, a)));
    return smoothstep(-aa, aa, s);
}

// Five-pointed star SDF (Inigo Quilez).
float sdStar5(float2 p, float r, float rf) {
    const float2 k1 = float2(0.809016994f, -0.587785252f);
    const float2 k2 = float2(-k1.x, k1.y);
    p.x = abs(p.x);
    p -= 2.0f * max(dot(k1, p), 0.0f) * k1;
    p -= 2.0f * max(dot(k2, p), 0.0f) * k2;
    p.x = abs(p.x);
    p.y -= r;
    float2 ba = rf * float2(-k1.y, k1.x) - float2(0.0f, 1.0f);
    float h = clamp(dot(p, ba) / dot(ba, ba), 0.0f, r);
    return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}

// -----------------------------------------------------------------------------
// Spruce silhouette with drooping, snow-laden boughs.
// q = local coords (trunk base at origin), h = height, w = half width at base.
// Returns coverage; snow = amount of snow resting on the boughs at this point.
// -----------------------------------------------------------------------------
float spruce(float2 q, float h, float w, float seed, float aa, out float snow) {
    snow = 0.0f;
    if (q.y < -aa || q.y > h + aa || abs(q.x) > w * 1.3f) {
        return 0.0f;
    }

    float t = saturate(q.y / h);
    float tiers = 10.0f + floor(seed * 5.0f);
    float env = w * pow(saturate(1.0f - t), 1.05f);
    float ax = abs(q.x);
    float rel = saturate(ax / max(env, 1e-4f));

    // Outer parts of each bough hang lower than where it leaves the trunk.
    float tt = t * tiers + seed * 3.7f + rel * rel * 0.60f;
    float f = frac(tt);
    float tierRnd = hash11(floor(tt) * 1.37f + seed * 17.0f);

    float width = env * lerp(1.0f, 0.50f, pow(f, 0.7f)) * lerp(0.86f, 1.10f, tierRnd);
    float side = (q.x >= 0.0f) ? 1.0f : 0.0f;
    float n = noise2(float2(tt * 3.0f, side * 13.0f + seed * 31.0f));
    float n2 = noise2(float2(t * 150.0f, side * 7.0f + seed * 11.0f));
    width *= 0.82f + 0.26f * n + 0.20f * (n2 - 0.5f);

    float trunkZone = step(t, 0.05f);
    width = lerp(width, w * 0.045f, trunkZone);

    float cov = smoothstep(aa, -aa, ax - width) * smoothstep(-aa, aa, q.y);

    // Snow sits on the lower, outer part of each bough, in clumps.
    float clump = noise2(float2(q.x / w * 9.0f, tt * 2.0f + seed * 5.0f));
    snow = smoothstep(0.42f, 0.08f, f) * smoothstep(0.25f, 0.75f, rel)
         * smoothstep(0.30f, 0.60f, clump * 0.75f + n2 * 0.45f) * (1.0f - trunkZone);
    return cov;
}

float hillLine(float x, float4 k, float base) {
    return base + k.x * sin(x * k.y + k.z) + k.w * sin(x * k.y * 2.37f + k.z * 1.7f + 1.3f);
}

// A row of spruces along a hill line (domain repetition, 3 cells per pixel).
float forestRow(float2 p, float spacing, float hMin, float hMax, float wRatio,
                float base, float4 hill, float seed, float aa, out float snowOut) {
    snowOut = 0.0f;
    float amp = abs(hill.x) + abs(hill.w);
    if (p.y > base + amp + hMax + aa || p.y < base - amp - 0.01f) {
        return 0.0f;
    }

    float cell = floor(p.x / spacing);
    float cov = 0.0f;
    [unroll]
    for (int k = -1; k <= 1; ++k) {
        float c = cell + (float)k;
        float r1 = hash11(c * 1.731f + seed);
        float r2 = hash11(c * 7.113f + seed * 3.1f);
        float tx = (c + 0.5f + (r1 - 0.5f) * 0.8f) * spacing;
        float th = lerp(hMin, hMax, r2 * r2);
        float ty = hillLine(tx, hill, base) - th * 0.04f;
        float s;
        float m = spruce(p - float2(tx, ty), th, th * wRatio, r1, aa, s);
        snowOut = lerp(snowOut, s, m);
        cov = max(cov, m);
    }
    return cov;
}

// -----------------------------------------------------------------------------
// Sky pieces
// -----------------------------------------------------------------------------
float3 skyGradient(float2 sp, float md) {
    float h = saturate((sp.y - 0.30f) / 0.70f);
    float3 mid    = float3(0.026f, 0.050f, 0.105f);
    float3 zenith = float3(0.007f, 0.014f, 0.038f);
    float3 c = lerp(HORIZON, mid, smoothstep(0.0f, 0.40f, h));
    c = lerp(c, zenith, smoothstep(0.30f, 1.0f, h));
    c += MOON_GLOW * (exp(-md * 2.6f) * 0.10f + exp(-md * 8.0f) * 0.12f);
    return c;
}

float starField(float2 p, float scale, float density, float sizePx, float px) {
    float2 g = p * scale;
    float2 id = floor(g);
    float r = hash21(id + 71.3f);
    if (r > density) {
        return 0.0f;
    }
    float2 o = (hash22(id) - 0.5f) * 0.7f;
    float2 f = frac(g) - 0.5f - o;
    float sigma = sizePx * px * scale;
    float d2 = dot(f, f) / (sigma * sigma);
    float h = hash11(r * 91.7f);
    float tw = 0.62f + 0.38f * sin(time * (0.6f + 2.4f * h) + h * 113.0f);
    float mag = h * h * h;
    return exp(-d2) * tw * (0.20f + 1.80f * mag);
}

float3 aurora(float2 p) {
    float t = time * 0.035f;
    float x = p.x;
    float base = 0.64f + 0.07f * noise1(x * 1.2f + t * 2.0f) + 0.035f * sin(x * 2.3f + t * 3.0f);
    float dy = p.y - base;
    float bottom = smoothstep(-0.012f, 0.025f, dy);
    float up = exp(-max(dy, 0.0f) * 6.5f);
    float rays = noise1(x * 32.0f + noise1(x * 3.0f + t * 4.0f) * 5.0f + t * 7.0f);
    rays = 0.35f + 0.65f * rays * rays;
    float patchy = smoothstep(0.30f, 0.85f, noise1(x * 0.85f - t * 1.4f + 4.0f));
    float a = bottom * up * rays * patchy;
    float3 c = lerp(float3(0.08f, 0.80f, 0.50f), float3(0.32f, 0.22f, 0.80f), saturate(dy * 3.5f));
    return c * a * 0.34f;
}

float snowfall(float2 p, float scale, float fallSpeed, float driftSpeed, float radiusPx,
               float density, float seed, float px) {
    float2 g = p * scale;
    // Wrapped scroll + periodic hash keeps long sessions seamless and precise.
    g.y += fmod(time * fallSpeed, 256.0f);
    g.x += fmod(time * driftSpeed, 256.0f) + sin(time * 0.31f + seed) * 0.8f;
    float2 id = floor(g);
    float2 wid = id - 256.0f * floor(id / 256.0f);
    float r = hash21(wid + seed);
    if (r > density) {
        return 0.0f;
    }
    float2 rnd = hash22(wid + seed * 1.7f);
    float2 o = (rnd - 0.5f) * 0.55f;
    o.x += sin(time * (0.8f + rnd.x) + rnd.y * TAU) * 0.12f;
    float2 f = frac(g) - 0.5f - o;
    float rad = radiusPx * px * scale * lerp(0.6f, 1.25f, rnd.y);
    float soft = px * scale * 0.9f;
    float d = length(f * float2(1.0f, 0.8f));
    return smoothstep(rad + soft, max(rad - soft, 0.0f), d) * lerp(0.45f, 1.0f, rnd.x);
}

float sparkle(float2 p, float scale, float threshold, float px) {
    float2 g = p * scale;
    float2 id = floor(g);
    float r = hash21(id + 5.1f);
    if (r < threshold) {
        return 0.0f;
    }
    float2 o = (hash22(id + 2.3f) - 0.5f) * 0.6f;
    float2 f = frac(g) - 0.5f - o;
    float sigma = px * scale * 0.8f;
    float d2 = dot(f, f) / (sigma * sigma);
    float tw = pow(saturate(sin(time * (1.2f + 3.0f * r) + r * 60.0f + mouse.x * 25.0f)), 10.0f);
    return exp(-d2) * tw;
}

float mistBand(float2 p, float center, float width, float speed, float seed) {
    float n = noise1(p.x * 1.6f + time * speed + seed) * 0.6f
            + noise1(p.x * 4.3f - time * speed * 1.7f + seed * 2.0f) * 0.4f;
    float y = (p.y - center - (n - 0.5f) * width) / width;
    return exp(-y * y) * (0.40f + 0.60f * n);
}

// -----------------------------------------------------------------------------
// Ground lines
// -----------------------------------------------------------------------------
// One depth layer of a mountain range: asymmetric peaks spaced so that peaks of the
// same layer rarely overlap. Two layers (phase 0 and 0.5) interleave to form a range
// where nearer peaks overlap farther ones with clean diagonal edges.
float peakLayer(float x, float spacing, float phase, float baseY, float hMin, float hMax,
                float seed, out float2 apex, out float skew) {
    float cell = floor(x / spacing - phase);
    float best = -1.0f;
    apex = float2(0.0f, -1.0f);
    skew = 0.0f;
    [unroll]
    for (int k = -1; k <= 1; ++k) {
        float c = cell + (float)k;
        float r1 = hash11(c * 3.17f + seed);
        float r2 = hash11(c * 5.31f + seed * 1.9f);
        float r3 = hash11(c * 9.73f + seed * 2.7f);
        float r4 = hash11(c * 2.19f + seed * 4.3f);
        float ax = (c + phase + 0.5f + (r1 - 0.5f) * 0.35f) * spacing;
        float ay = baseY + lerp(hMin, hMax, r2);
        float sl = lerp(0.62f, 1.05f, r3);
        float sr = lerp(0.62f, 1.05f, r4);
        float hgt = ay - ((x < ax) ? (ax - x) * sl : (x - ax) * sr);
        if (hgt > best) {
            best = hgt;
            apex = float2(ax, ay);
            skew = r3 - r4;
        }
    }
    float detail = 0.011f * ridged(noise1(x * 9.0f + seed)) + 0.004f * noise1(x * 27.0f + seed * 2.0f);
    return best + detail - 0.005f;
}

// Moonlit face (right of the crest) vs shadowed face, with broken rock bands.
float3 mountainShade(float2 q, float ridge, float2 apex, float skew, float seed,
                     float3 litCol, float3 shadeCol, bool detailed) {
    float drop = max(apex.y - q.y, 0.0f);
    float crestX = apex.x + drop * skew * 0.55f + (noise1(q.y * 38.0f + seed) - 0.5f) * 0.020f * saturate(drop * 8.0f);
    float lit = smoothstep(-0.003f, 0.003f, q.x - crestX);
    float3 c = lerp(shadeCol, litCol, lit);
    if (detailed) {
        float2 rq = q - apex;
        float a = atan2(rq.x, max(-rq.y, 0.001f));
        float r = length(rq);
        float gul = noise2(float2(a * 22.0f + seed, r * 14.0f)) * 0.65f + noise2(float2(a * 70.0f, r * 45.0f)) * 0.35f;
        float rock = smoothstep(0.60f, 0.82f, gul) * smoothstep(0.006f, 0.030f, r) * smoothstep(0.0f, 0.012f, ridge - q.y);
        c *= lerp(1.0f, lerp(0.55f, 0.40f, lit), rock);
    }
    return c;
}

float3 drawMountainLayer(float3 col, float2 q, float spacing, float phase, float baseY, float hMin, float hMax,
                         float seed, float3 litCol, float3 shadeCol, float hazeBase, float hazeDepth,
                         bool detailed, float aa) {
    float2 apex;
    float skew;
    float ridge = peakLayer(q.x, spacing, phase, baseY, hMin, hMax, seed, apex, skew);
    if (q.y < ridge + aa) {
        float3 c = mountainShade(q, ridge, apex, skew, seed, litCol, shadeCol, detailed);
        c = lerp(c, HORIZON * 1.1f, saturate(hazeBase + hazeDepth * smoothstep(0.0f, 0.13f, ridge - q.y)));
        col = lerp(col, c, smoothstep(aa, -aa, q.y - ridge));
    }
    return col;
}

static const float4 FIELD_HILL = float4(0.010f, 1.6f, 0.6f, 0.005f);

float fieldLine(float x) {
    return hillLine(x, FIELD_HILL, 0.232f);
}

float foregroundLine(float x) {
    return 0.085f + 0.030f * sin(x * 2.2f + 0.9f) + 0.014f * sin(x * 5.3f + 2.4f)
         + 0.005f * noise1(x * 22.0f);
}

// -----------------------------------------------------------------------------
// Log cabin (3/4 view, local units; drawn scaled by CAB_S).
// -----------------------------------------------------------------------------
static const float CAB_S = 1.2f;
static const float CAB_FL = -0.085f;
static const float CAB_FR = 0.045f;
static const float CAB_WALL = 0.058f;
static const float2 CAB_BACK_BOTTOM = float2(0.092f, 0.013f);
static const float2 CAB_BACK_TOP = float2(0.092f, 0.068f);
static const float2 CAB_APEX_R = float2(0.0685f, 0.108f);
static const float2 CAB_APEX_L = float2(-0.0615f, 0.108f);
static const float2 CAB_WIN1 = float2(-0.061f, 0.030f);
static const float2 CAB_WIN2 = float2(-0.026f, 0.030f);
static const float2 CAB_DOOR = float2(0.020f, 0.0195f);
static const float2 CAB_LANTERN = float2(0.035f, 0.041f);
static const float2 CAB_ATTIC = float2(0.0685f, 0.075f);
static const float2 CAB_CHIMNEY = float2(-0.036f, 0.110f);

float3 drawCabin(float2 c, float aa, float flicker, float3 col) {
    if (c.x < -0.12f || c.x > 0.12f || c.y < -0.02f || c.y > 0.15f) {
        return col;
    }

    float2 frontBL = float2(CAB_FL, 0.0f);
    float2 frontBR = float2(CAB_FR, 0.0f);
    float2 frontTR = float2(CAB_FR, CAB_WALL);
    float2 frontTL = float2(CAB_FL, CAB_WALL);

    // Front wall faces away from the moon: dark logs.
    float logs = smoothstep(0.0f, 0.30f, frac(c.y / 0.0073f));
    float grain = noise2(float2(c.x * 140.0f, floor(c.y / 0.0073f) * 3.1f));
    float3 frontWood = float3(0.040f, 0.026f, 0.021f) * (0.55f + 0.30f * logs + 0.25f * grain);
    float front = quadMask(c, frontBL, frontBR, frontTR, frontTL, aa);
    col = lerp(col, frontWood, front);

    // Gable side faces the moon: slanted logs, cooler and brighter.
    float sideLogs = smoothstep(0.0f, 0.30f, frac((c.y - (c.x - CAB_FR) * 0.28f) / 0.0073f));
    float3 sideWood = float3(0.075f, 0.068f, 0.080f) * (0.60f + 0.40f * sideLogs);
    float sideWall = quadMask(c, frontBR, CAB_BACK_BOTTOM, CAB_BACK_TOP, frontTR, aa);
    float gable = triMask(c, frontTR, CAB_BACK_TOP, CAB_APEX_R, aa);
    col = lerp(col, sideWood, max(sideWall, gable));

    // Warm windows with mullions and snowy sills.
    float2 winHalf = float2(0.0095f, 0.0105f);
    float win = 0.0f;
    float sill = 0.0f;
    float glow = 0.0f;
    float2 wins[2] = { CAB_WIN1, CAB_WIN2 };
    [unroll]
    for (int i = 0; i < 2; ++i) {
        float2 wq = c - wins[i];
        float pane = smoothstep(aa, -aa, sdBox(wq, winHalf));
        float bars = smoothstep(0.0009f, 0.0016f, min(abs(wq.x), abs(wq.y)));
        win += pane * bars;
        sill += smoothstep(aa, -aa, sdBox(wq - float2(0.0f, -winHalf.y - 0.0016f), float2(winHalf.x + 0.0022f, 0.0014f)));
        glow += exp(-length(wq * float2(1.0f, 1.2f)) * 70.0f);
    }
    float2 aq = c - CAB_ATTIC;
    win += smoothstep(aa, -aa, sdBox(aq, float2(0.0055f, 0.0065f)))
         * smoothstep(0.0007f, 0.0013f, min(abs(aq.x), abs(aq.y)));
    glow += exp(-length(aq) * 90.0f) * 0.6f;

    float3 interior = WINDOW_LIGHT * flicker * (0.80f + 0.35f * saturate(0.75f - c.y * 9.0f));
    col = lerp(col, interior, saturate(win));
    col = lerp(col, float3(0.30f, 0.36f, 0.52f), saturate(sill));

    // Door with a small wreath.
    float2 dq = c - CAB_DOOR;
    float door = smoothstep(aa, -aa, sdBox(dq, float2(0.0080f, 0.0195f)));
    col = lerp(col, float3(0.020f, 0.012f, 0.010f), door);
    float wreathD = abs(length(dq - float2(0.0f, 0.0075f)) - 0.0042f);
    col = lerp(col, float3(0.020f, 0.070f, 0.035f), smoothstep(0.0019f, 0.0009f, wreathD) * door);
    col = lerp(col, float3(0.55f, 0.03f, 0.03f), smoothstep(0.0020f, 0.0008f, length(dq - float2(0.0f, 0.0035f))) * door);

    // Front roof slope under deep snow.
    float2 eaveL = float2(CAB_FL - 0.009f, CAB_WALL - 0.002f);
    float2 eaveR = float2(CAB_FR + 0.007f, CAB_WALL - 0.002f);
    float roof = quadMask(c, eaveL, eaveR, CAB_APEX_R + float2(0.003f, 0.002f), CAB_APEX_L + float2(-0.006f, 0.002f), aa);
    float roofT = saturate((c.y - CAB_WALL) / (CAB_APEX_R.y - CAB_WALL));
    float roofTex = noise2(c * float2(90.0f, 160.0f));
    float3 roofSnow = lerp(float3(0.20f, 0.26f, 0.40f), float3(0.38f, 0.46f, 0.66f), roofT) * (0.90f + 0.18f * roofTex);
    col = lerp(col, roofSnow, roof);

    // Snow lying on the gable rakes.
    float rake = min(sdSegment(c, frontTR, CAB_APEX_R), sdSegment(c, CAB_APEX_R, CAB_BACK_TOP));
    col = lerp(col, float3(0.42f, 0.50f, 0.70f), smoothstep(0.0042f, 0.0042f - aa * 2.0f, rake));

    // Snow lip hanging over the front eave + icicles.
    float lipBottom = CAB_WALL - 0.002f - 0.0045f - 0.0025f * noise1(c.x * 95.0f);
    float lip = step(eaveL.x, c.x) * step(c.x, eaveR.x)
              * smoothstep(lipBottom - aa, lipBottom + aa, c.y) * step(c.y, CAB_WALL);
    col = lerp(col, float3(0.30f, 0.37f, 0.55f), lip);

    float icCell = floor(c.x / 0.0042f);
    float icRnd = hash11(icCell * 3.17f);
    float icLen = 0.002f + 0.011f * icRnd * icRnd;
    float icFx = frac(c.x / 0.0042f) - 0.5f;
    float icY = lipBottom - c.y;
    float icicle = step(eaveL.x + 0.002f, c.x) * step(c.x, eaveR.x - 0.002f)
                 * step(0.0f, icY) * step(icY, icLen)
                 * smoothstep(0.20f * (1.0f - icY / icLen) + 0.02f, 0.0f, abs(icFx));
    col = lerp(col, float3(0.45f, 0.55f, 0.78f), icicle * 0.85f);

    // Stone chimney with a snow cap.
    float2 chq = c - CAB_CHIMNEY;
    float chimney = smoothstep(aa, -aa, sdBox(chq, float2(0.0062f, 0.016f)));
    float stones = noise2(chq * 420.0f);
    col = lerp(col, float3(0.045f, 0.045f, 0.055f) * (0.7f + 0.5f * stones), chimney);
    float cap = smoothstep(aa, -aa, sdBox(chq - float2(0.0f, 0.0168f), float2(0.0078f, 0.0026f)) - 0.0008f);
    col = lerp(col, float3(0.40f, 0.48f, 0.68f), cap);

    // Snow bank hugging the base of the walls.
    float bankLine = (c.x < CAB_FR ? 0.0f : (c.x - CAB_FR) * 0.28f) + 0.0060f + 0.0035f * noise1(c.x * 120.0f);
    float bank = smoothstep(aa, -aa, c.y - bankLine) * smoothstep(-0.003f, 0.0005f, c.y)
               * smoothstep(CAB_FL - 0.016f, CAB_FL - 0.006f, c.x)
               * smoothstep(CAB_BACK_BOTTOM.x + 0.010f, CAB_BACK_BOTTOM.x, c.x);
    float3 bankCol = SNOW_SHADE * 1.30f + WARM * 0.42f * flicker
                   * (exp(-abs(c.x - CAB_WIN1.x) * 34.0f) + exp(-abs(c.x - CAB_WIN2.x) * 34.0f)
                      + 0.7f * exp(-abs(c.x - CAB_LANTERN.x) * 45.0f));
    col = lerp(col, bankCol, bank);

    // Lantern by the door.
    float lantern = length(c - CAB_LANTERN);
    col += WARM * (exp(-lantern * lantern / 0.0000045f) * 2.2f + exp(-lantern * 60.0f) * 0.20f) * flicker;

    // Window light bleeding into the night air.
    col += WARM * glow * 0.22f * flicker;
    return col;
}

// -----------------------------------------------------------------------------
// Decorated spruce with warm fairy lights and a gold star.
// -----------------------------------------------------------------------------
static const float XT_H = 0.250f;
static const float XT_W = 0.080f;

float3 drawChristmasTree(float2 q, float aa, float px, float sway, float3 col) {
    const float boxX = XT_W * 2.2f;
    const float boxTop = XT_H + 0.09f;
    if (abs(q.x) > boxX || q.y < -0.03f || q.y > boxTop) {
        return col;
    }
    // Additive glows fade to zero before the bounding box edge (no visible box).
    float window = smoothstep(boxX, boxX * 0.70f, abs(q.x))
                 * smoothstep(-0.03f, -0.01f, q.y) * smoothstep(boxTop, boxTop - 0.03f, q.y);

    float2 tq = q;
    float bend = saturate(q.y / XT_H);
    tq.x -= sway * bend * bend;

    float snow;
    float cov = spruce(tq, XT_H, XT_W, 0.37f, aa, snow);
    float inner = saturate(1.0f - abs(tq.x) / max(XT_W * (1.0f - bend), 0.01f));
    float3 needles = float3(0.008f, 0.028f, 0.024f) + WARM * 0.022f * inner * (1.0f - bend * 0.5f);
    float3 snowCol = lerp(float3(0.16f, 0.21f, 0.34f), float3(0.40f, 0.49f, 0.70f), step(0.0f, tq.x));
    col = lerp(col, lerp(needles, snowCol, snow * 0.85f), cov);

    // Soft warm bloom from all the lights together.
    col += WARM * 0.035f * window * exp(-length((tq - float2(0.0f, XT_H * 0.42f)) * float2(7.0f, 3.6f)));

    // Fairy lights spiralling around the tree.
    const uint BULBS = 32;
    float3 lights = float3(0.0f, 0.0f, 0.0f);
    float r2 = 4.4f * px * px;
    [loop]
    for (uint i = 0; i < BULBS; ++i) {
        float fi = (float)i;
        float t = (fi + 0.5f) / (float)BULBS;
        float hy = lerp(0.10f, 0.90f, t);
        float ang = t * TAU * 4.3f + 0.6f;
        float env = XT_W * pow(saturate(1.0f - hy), 1.05f) * 0.82f;
        float2 bp = float2(sin(ang) * env, hy * XT_H - 0.006f);
        float vis = lerp(0.10f, 1.0f, smoothstep(-0.25f, 0.35f, cos(ang)));
        float2 d = tq - bp;
        float dd = dot(d, d);
        float h = hash11(fi * 7.31f + 1.0f);
        float tw = 0.68f + 0.32f * sin(time * (0.9f + 1.6f * h) + h * 40.0f);
        float3 bulb = float3(1.0f, 0.74f, 0.40f);
        uint ci = i % 5u;
        if (ci == 1u) bulb = float3(1.0f, 0.16f, 0.10f);
        if (ci == 3u) bulb = float3(1.0f, 0.55f, 0.12f);
        lights += bulb * vis * tw * (exp(-dd / r2) * 2.6f + exp(-sqrt(dd) * 75.0f) * 0.12f);
    }
    col += lights * window;

    // Gold star on top.
    float2 sq = tq - float2(0.0f, XT_H + 0.007f);
    float pulse = 0.88f + 0.12f * sin(time * 1.7f);
    float star = smoothstep(aa, -aa, sdStar5(sq, 0.0105f, 0.45f));
    col = lerp(col, float3(1.6f, 1.05f, 0.40f) * pulse, star);
    float sd = length(sq);
    col += float3(1.0f, 0.70f, 0.30f) * (exp(-sd * 55.0f) * 0.28f
         + (exp(-abs(sq.x) * 900.0f) * exp(-abs(sq.y) * 70.0f)
          + exp(-abs(sq.y) * 900.0f) * exp(-abs(sq.x) * 70.0f)) * 0.45f) * pulse * window;
    return col;
}

// -----------------------------------------------------------------------------
float3 acesFilm(float3 x) {
    return saturate((x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f));
}

float4 PSMain(VSOutput input) : SV_TARGET {
    float2 uv = float2(input.uv.x, 1.0f - input.uv.y);
    float aspect = resolution.x / max(resolution.y, 1.0f);
    float px = 1.0f / max(resolution.y, 1.0f);
    float aa = px * 0.9f;
    float2 p = float2((uv.x - 0.5f) * aspect, uv.y);
    float2 m = (mouse - 0.5f) * float2(1.0f, 0.5f);

    float flicker = 0.92f + 0.05f * sin(time * 7.3f) + 0.03f * sin(time * 17.9f + 1.3f);
    float wind = 0.6f + 0.4f * sin(time * 0.37f) * cos(time * 0.13f);

    // ---------------------------------------------------------------- sky
    float2 sp = p + m * 0.006f;
    float2 moonPos = float2(0.29f * aspect, 0.79f);
    float md = length(sp - moonPos);
    float3 col = skyGradient(sp, md);

    if (sp.y > 0.36f) {
        float starMask = smoothstep(0.38f, 0.72f, sp.y) * smoothstep(0.06f, 0.25f, md);
        float stars = starField(sp, 75.0f, 0.24f, 0.55f, px) * 0.55f
                    + starField(sp + 3.7f, 27.0f, 0.10f, 0.75f, px);
        col += float3(0.80f, 0.88f, 1.0f) * stars * starMask * 0.40f;
    }
    if (sp.y > 0.46f) {
        col += aurora(sp) * smoothstep(0.08f, 0.45f, md);
    }

    // Moon
    const float moonR = 0.040f;
    col += MOON_GLOW * (exp(-md * 32.0f) * 0.40f + exp(-md * 10.0f) * 0.10f);
    if (md < moonR + 3.0f * px) {
        float2 mq = (sp - moonPos) / moonR;
        float maria = fbm3(mq * 1.7f + float2(4.1f, 1.7f));
        float lum = 1.0f - 0.24f * smoothstep(0.42f, 0.68f, maria);
        lum *= 0.86f + 0.14f * sqrt(saturate(1.0f - dot(mq, mq)));
        col = lerp(col, float3(1.0f, 0.96f, 0.88f) * lum * 2.4f, smoothstep(moonR + px, moonR - px, md));
    }

    // Thin moonlit cloud streaks
    if (sp.y > 0.50f && sp.y < 0.98f) {
        float cn = fbm3(float2(sp.x * 1.1f - time * 0.006f, sp.y * 7.5f + 2.0f));
        float cm = smoothstep(0.56f, 0.82f, cn) * smoothstep(0.50f, 0.62f, sp.y) * smoothstep(0.98f, 0.82f, sp.y);
        float3 cc = lerp(float3(0.040f, 0.060f, 0.110f), float3(0.48f, 0.56f, 0.74f), exp(-md * 3.2f));
        col = lerp(col, cc, cm * 0.55f);
    }

    // ------------------------------------------------------ far mountains
    // Distant range: tall, pale, mostly haze.
    float2 bp = p + m * 0.009f;
    if (bp.y > 0.30f && bp.y < 0.64f) {
        float3 lit = float3(0.20f, 0.25f, 0.39f);
        float3 shade = float3(0.070f, 0.095f, 0.165f);
        col = drawMountainLayer(col, bp, 0.80f, 0.0f, 0.395f, 0.10f, 0.20f, 41.0f, lit, shade, 0.50f, 0.38f, false, aa);
        col = drawMountainLayer(col, bp, 0.80f, 0.5f, 0.385f, 0.08f, 0.17f, 53.0f, lit, shade, 0.46f, 0.40f, false, aa);
    }

    // Nearer range: crisp moonlit faces and broken rock bands.
    float2 mp = p + m * 0.012f;
    if (mp.y > 0.285f && mp.y < 0.56f) {
        float3 lit = float3(0.24f, 0.30f, 0.46f);
        float3 shade = float3(0.050f, 0.072f, 0.130f);
        col = drawMountainLayer(col, mp, 0.56f, 0.25f, 0.368f, 0.06f, 0.14f, 7.0f, lit, shade, 0.24f, 0.56f, true, aa);
        col = drawMountainLayer(col, mp, 0.56f, 0.75f, 0.360f, 0.04f, 0.11f, 19.0f, lit, shade, 0.20f, 0.58f, true, aa);
    }

    // ---------------------------------------------------- far forest row
    float2 f1 = p + m * 0.018f;
    if (f1.y > 0.22f && f1.y < 0.40f) {
        float4 h1 = float4(0.016f, 1.35f, 0.4f, 0.007f);
        float s1;
        float t1 = forestRow(f1, 0.0115f, 0.020f, 0.044f, 0.30f, 0.318f, h1, 11.0f, aa, s1);
        float line1 = hillLine(f1.x, h1, 0.318f);
        float cov1 = max(t1, smoothstep(aa, -aa, f1.y - line1));
        float3 row1 = lerp(float3(0.018f, 0.032f, 0.058f), HORIZON, 0.55f) + SNOW_LIT * s1 * 0.12f;
        row1 = lerp(row1, MIST, smoothstep(line1, line1 - 0.06f, f1.y) * 0.55f);
        col = lerp(col, row1, cov1);
        col = lerp(col, MIST, mistBand(f1, 0.300f, 0.028f, 0.010f, 3.0f) * 0.55f);
    }

    // ---------------------------------------------------- mid forest row
    float2 f2 = p + m * 0.028f;
    if (f2.y > 0.20f && f2.y < 0.37f) {
        // Trees stand right on the far edge of the snowfield.
        float s2;
        float t2 = forestRow(f2, 0.020f, 0.040f, 0.092f, 0.31f, 0.238f, FIELD_HILL, 23.0f, aa, s2);
        float line2 = hillLine(f2.x, FIELD_HILL, 0.238f);
        float cov2 = max(t2, smoothstep(aa, -aa, f2.y - line2));
        float3 row2 = lerp(float3(0.010f, 0.020f, 0.034f), HORIZON, 0.24f) + SNOW_LIT * s2 * 0.32f;
        row2 = lerp(row2, MIST * 0.8f, smoothstep(line2, line2 - 0.035f, f2.y) * 0.45f);
        col = lerp(col, row2, cov2);
        col = lerp(col, MIST, mistBand(f2, 0.240f, 0.016f, 0.014f, 9.0f) * 0.35f);
    }

    // -------------------------------------------------------- snowfield
    float2 gp = p + m * 0.040f;
    float2 cabinBase = float2(0.262f, 0.160f);
    float2 treeBase = float2(0.035f, 0.148f);
    float fLine = fieldLine(gp.x);
    if (gp.y < fLine + aa) {
        float below = fLine - gp.y;
        float depthT = saturate(below / 0.22f);
        float und = noise2(float2(gp.x * 2.2f, gp.y * 9.0f));
        float und2 = noise2(float2(gp.x * 9.0f, gp.y * 40.0f));
        float3 c = lerp(SNOW_SHADE, SNOW_LIT * 0.92f, 0.42f + 0.30f * und + 0.10f * und2 - 0.20f * depthT);

        // The moon is behind the treeline, so the forest throws a ragged shadow toward us.
        float shadowEdge = 0.010f + 0.010f * noise1(gp.x * 9.0f) + 0.006f * noise1(gp.x * 55.0f);
        float shade = smoothstep(shadowEdge, shadowEdge - 0.006f, below);

        // Cabin and tree shadows fall toward the viewer, to the left.
        float2 cq = (gp - cabinBase) / CAB_S;
        float2 sv = float2(-0.055f, -0.048f);
        float2 sA = float2(CAB_FL - 0.004f, 0.0f);
        float2 sB = float2(CAB_BACK_BOTTOM.x + 0.004f, CAB_BACK_BOTTOM.y);
        shade = max(shade, quadMask(cq, sA + sv, sB + sv, sB, sA, 0.006f) * 0.85f);
        float2 tqs = gp - treeBase;
        shade = max(shade, triMask(tqs, float2(-0.115f, -0.080f), float2(0.030f, 0.004f), float2(-0.030f, 0.004f), 0.008f) * 0.75f);
        c = lerp(c, SNOW_SHADE * 0.85f, shade * 0.75f);

        // Warm light pools from windows, lantern and the tree.
        float2 w1 = cabinBase + (CAB_WIN1 - float2(0.0f, 0.036f)) * CAB_S;
        float2 w2 = cabinBase + (CAB_WIN2 - float2(0.0f, 0.036f)) * CAB_S;
        float2 ln = cabinBase + float2(CAB_LANTERN.x, -0.008f) * CAB_S;
        float pool = exp(-length((gp - w1) * float2(24.0f, 58.0f)))
                   + exp(-length((gp - w2) * float2(24.0f, 58.0f)))
                   + exp(-length((gp - ln) * float2(26.0f, 66.0f))) * 0.8f;
        float treePool = exp(-length((gp - treeBase + float2(0.0f, 0.008f)) * float2(8.0f, 26.0f)));
        c += WARM * (pool * 0.32f * flicker + treePool * 0.20f);

        c += float3(0.75f, 0.85f, 1.0f) * sparkle(gp, 160.0f, 0.985f, px) * 0.9f;
        col = lerp(col, c, smoothstep(aa, -aa, gp.y - fLine));
    }

    // Chimney smoke, drifting with the wind.
    {
        float2 chTop = cabinBase + (CAB_CHIMNEY + float2(0.0f, 0.020f)) * CAB_S;
        float2 sq = gp - chTop;
        if (sq.y > 0.0f && sq.y < 0.30f && sq.x > -0.36f && sq.x < 0.08f) {
            float rise = sq.y;
            float driftX = -(rise * 0.35f + rise * rise * 1.1f) * wind;
            float w = 0.006f + rise * 0.22f;
            float n = fbm3(float2((sq.x - driftX) * 16.0f - time * 0.08f, rise * 9.0f - time * 0.50f));
            float shape = smoothstep(w, 0.0f, abs(sq.x - driftX));
            float dens = shape * smoothstep(0.22f, 0.70f, n) * smoothstep(0.30f, 0.03f, rise) * smoothstep(0.0f, 0.012f, rise);
            float3 smoke = lerp(float3(0.15f, 0.18f, 0.26f), float3(0.30f, 0.35f, 0.48f), n);
            col = lerp(col, smoke, dens * 0.42f);
        }
    }

    col = drawCabin((gp - cabinBase) / CAB_S, aa / CAB_S, flicker, col);
    col = drawChristmasTree(gp - treeBase, aa, px, sin(time * 0.9f) * 0.004f * wind, col);

    // Snow mound around the tree trunk.
    {
        float2 mq = (gp - treeBase) * float2(1.0f, 3.4f);
        float mound = smoothstep(aa * 2.0f, -aa * 2.0f, length(mq) - 0.026f - 0.004f * noise1(gp.x * 150.0f))
                    * step(gp.y, treeBase.y + 0.004f);
        col = lerp(col, lerp(SNOW_SHADE, SNOW_LIT, 0.45f) + WARM * 0.10f, mound * 0.85f);
    }

    // ------------------------------------------------- foreground drift
    float2 fp = p + m * 0.065f;
    float fgL = foregroundLine(fp.x);
    if (fp.y < fgL + aa) {
        float below = fgL - fp.y;
        float slope = (foregroundLine(fp.x + 0.004f) - foregroundLine(fp.x - 0.004f)) / 0.008f;
        float body = noise2(float2(fp.x * 6.0f, fp.y * 18.0f));
        float facing = saturate(0.55f - slope * 1.2f);
        float3 c = lerp(SNOW_SHADE * 0.55f, SNOW_LIT * 0.62f, saturate(0.15f + 0.40f * facing + 0.25f * body - below * 3.0f));
        c += SNOW_LIT * 0.45f * exp(-below * 75.0f) * (0.4f + 0.6f * facing);
        c += float3(0.80f, 0.90f, 1.0f) * sparkle(fp, 95.0f, 0.975f, px) * 1.3f;
        col = lerp(col, c, smoothstep(aa, -aa, fp.y - fgL));
    }

    // --------------------------------------------- framing foreground pines
    {
        float2 fr = p + m * 0.090f;
        float edgeL = -0.5f * aspect;
        float edgeR = 0.5f * aspect;
        float sway = sin(time * 0.55f + 0.8f) * 0.010f * wind;
        float sA, sB, sC;
        float2 qA = fr - float2(edgeL + 0.035f, -0.06f);
        float2 qB = fr - float2(edgeL + 0.190f, -0.05f);
        float2 qC = fr - float2(edgeR - 0.040f, -0.07f);
        qA.x -= sway * pow(saturate(qA.y / 0.74f), 2.0f);
        qB.x -= sway * 0.8f * pow(saturate(qB.y / 0.44f), 2.0f);
        qC.x -= sway * 1.1f * pow(saturate(qC.y / 0.66f), 2.0f);
        float cA = spruce(qA, 0.74f, 0.19f, 0.81f, aa * 1.5f, sA);
        float cB = spruce(qB, 0.44f, 0.12f, 0.23f, aa * 1.5f, sB);
        float cC = spruce(qC, 0.66f, 0.17f, 0.57f, aa * 1.5f, sC);
        float3 dark = float3(0.006f, 0.011f, 0.016f);
        float3 lit = float3(0.19f, 0.25f, 0.39f);
        col = lerp(col, lerp(dark, lit * lerp(0.45f, 1.0f, step(0.0f, qB.x)), sB * 0.85f), cB);
        col = lerp(col, lerp(dark, lit * lerp(0.45f, 1.0f, step(0.0f, qA.x)), sA * 0.85f), cA);
        col = lerp(col, lerp(dark, lit * lerp(0.45f, 1.0f, step(0.0f, qC.x)), sC * 0.85f), cC);
    }

    // ------------------------------------------------------ falling snow
    float3 flake = float3(0.70f, 0.78f, 0.95f);
    col += flake * snowfall(p + m * 0.020f, 62.0f, 2.6f, 0.9f * wind, 0.9f, 0.30f, 1.3f, px) * 0.30f;
    col += flake * snowfall(p + m * 0.050f, 26.0f, 2.1f, 0.7f * wind, 1.6f, 0.28f, 7.9f, px) * 0.55f;
    float nearFlake = snowfall(p + m * 0.100f, 10.0f, 1.5f, 0.5f * wind, 3.2f, 0.20f, 3.7f, px);
    col = lerp(col, flake * 1.1f, nearFlake * 0.85f);

    // ----------------------------------------------------- grade & output
    float2 vq = (uv - 0.5f) * float2(aspect * 0.62f, 1.0f);
    col *= lerp(0.62f, 1.0f, smoothstep(0.95f, 0.25f, length(vq)));

    col = acesFilm(col * 1.10f);
    col = pow(col, 1.0f / 2.2f);
    col += (hash21(input.position.xy) - 0.5f) / 255.0f;
    return float4(col, 1.0f);
}
