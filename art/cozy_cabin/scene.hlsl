// ============================================================================
//  Cozy Cabin - Christmas Eve in a log cabin (offline path traced still image)
//
//  Render:  scene_render art/cozy_cabin/scene.hlsl assets/cozy_cabin.png
//           [--size W H] [--spp N] [--preview] [--no-snow] [--exposure E]
//  (VS Code: "Sahne: Onizleme" and "Sahne: Final render" tasks.)
//
//  Files:   params.hlsl    camera, lights, colors, layout  <- start here
//           room.hlsl      log walls, floor, beams, window, rug, basket
//           fireplace.hlsl stone fireplace, fire, garland, stockings, candles
//           tree.hlsl      tree, lights, ornaments, star, gifts
//           outside.hlsl   night landscape and snowfall seen through the window
//           scene.hlsl     materials and the path tracer (this file)
// ============================================================================

#include "params.hlsl"
#include "common.hlsl"

static const float MAT_FLOOR = 1.0,  MAT_CEIL = 2.0,     MAT_BEAM = 3.0,     MAT_LOG = 4.0;
static const float MAT_CHINK = 5.0,  MAT_FRAME = 6.0,    MAT_SILLSNOW = 7.0, MAT_STONE = 8.0;
static const float MAT_HEARTH = 9.0, MAT_MANTEL = 10.0,  MAT_FIRELOG = 11.0, MAT_EMBERS = 12.0;
static const float MAT_FLAME = 13.0, MAT_GARLAND = 14.0, MAT_GBULB = 15.0,   MAT_BERRY = 16.0;
static const float MAT_VELVET = 17.0, MAT_FUR = 18.0,    MAT_STOCKING = 19.0, MAT_CANDLE = 20.0;
static const float MAT_CFLAME = 21.0, MAT_NEEDLES = 22.0, MAT_TRUNK = 23.0,  MAT_BULB = 24.0;
static const float MAT_ORNAMENT = 25.0, MAT_STAR = 26.0, MAT_GIFT = 27.0,    MAT_RUG = 28.0;
static const float MAT_BASKET = 29.0, MAT_BIRCH = 30.0, MAT_ICICLE = 31.0;

static bool g_skipFlames = false;  // flames are see-through for shadow rays and after a flame hit
static const int BULB_CANDIDATES = 8; // bulbs considered per direct-light sample

// Effect map (renderer --fx): how much of each pixel comes from which light.
static float g_outside = 0;   // camera sees the outdoors through the glass
static float g_fireLum = 0;   // light from the fire and the candles
static float g_bulbLum = 0;   // light from the fairy lights
static int g_shadowTag = 0;

void addLight(inout float3 radiance, float3 c, int tag)
{
    radiance += c;
    float l = dot(c, float3(0.2126, 0.7152, 0.0722));
    if (tag == 1) g_fireLum += l;
    else if (tag == 2) g_bulbLum += l;
}

#include "room.hlsl"
#include "fireplace.hlsl"
#include "tree.hlsl"
#include "outside.hlsl"

// ---- Scene ----------------------------------------------------------------------------
float2 map(float3 p)
{
    float2 res = float2(1e3, 0.0);
    mapRoom(p, res);
    float bFireplace = sdBox(p - float3(FP_X, ROOM_H * 0.5, 0.5), float3(FP_HW + 0.30, ROOM_H * 0.5, 0.62));
    if (bFireplace < res.x) mapFireplace(p, res);
    mapTree(p, res);
    float bWinCandles = sdBox(p - float3(-0.21, 1.01, 0.075), float3(0.68, 0.13, 0.06));
    if (bWinCandles < res.x)
    {
        mapCandle(p, 3, res);
        mapCandle(p, 4, res);
    }
    return res;
}

// (t, material). material -1: left through the window, -2: nothing hit.
float2 march(float3 ro, float3 rd, float tmax)
{
    float t = 0.0;
    float2 last = float2(1e3, -2.0);
    [loop] for (int i = 0; i < 240; ++i)
    {
        float3 p = ro + rd * t;
        if (p.z < OUTSIDE_Z) return float2(t, -1.0);
        last = map(p);
        if (last.x < 0.00025 + 0.00025 * t) return float2(t, last.y);
        t += last.x;
        if (t > tmax) return float2(t, -2.0);
    }
    return float2(t, (last.x < 0.01) ? last.y : -2.0);
}

float3 calcNormal(float3 p, float t)
{
    float h = 0.0003 + 0.0002 * t;
    float3 n = 0;
    [loop] for (int i = 0; i < 4; ++i)
    {
        float3 e = 0.5773 * (2.0 * float3((((i + 3) >> 1) & 1), ((i >> 1) & 1), (i & 1)) - 1.0);
        n += e * map(p + e * h).x;
    }
    return normalize(n);
}

// ---- Sampling helpers -------------------------------------------------------------------
void basis(float3 n, out float3 t, out float3 b)
{
    float s = (n.z >= 0.0) ? 1.0 : -1.0;
    float a = -1.0 / (s + n.z);
    float bb = n.x * n.y * a;
    t = float3(1.0 + s * n.x * n.x * a, s * bb, -s * n.x);
    b = float3(bb, s + n.y * n.y * a, -n.y);
}

float3 cosineSample(float3 n)
{
    float2 u = rand2();
    float r = sqrt(u.x);
    float phi = TAU * u.y;
    float3 t, b;
    basis(n, t, b);
    return normalize(t * (r * cos(phi)) + b * (r * sin(phi)) + n * sqrt(max(0.0, 1.0 - u.x)));
}

float3 sampleGGX(float3 n, float rough)
{
    float a = max(rough * rough, 0.001);
    float2 u = rand2();
    float phi = TAU * u.x;
    float cosT = sqrt((1.0 - u.y) / (1.0 + (a * a - 1.0) * u.y));
    float sinT = sqrt(max(0.0, 1.0 - cosT * cosT));
    float3 t, b;
    basis(n, t, b);
    return normalize(t * (cos(phi) * sinT) + b * (sin(phi) * sinT) + n * cosT);
}

// Uniform direction inside the cone a sphere light covers, seen from P.
float3 sampleSphere(float3 P, float3 C, float r, out float invPdf, out float dist)
{
    float3 w = C - P;
    float d2 = dot(w, w);
    float d = sqrt(d2);
    w /= d;
    float cosMax = sqrt(1.0 - min(r * r / d2, 0.999));
    float2 u = rand2();
    float cosT = 1.0 - u.x * (1.0 - cosMax);
    float sinT = sqrt(max(0.0, 1.0 - cosT * cosT));
    float phi = TAU * u.y;
    float3 t, b;
    basis(w, t, b);
    invPdf = TAU * (1.0 - cosMax);
    dist = d * cosT - sqrt(max(r * r - d2 * sinT * sinT, 0.0));
    return normalize(t * (cos(phi) * sinT) + b * (sin(phi) * sinT) + w * cosT);
}

// ---- Window glass -------------------------------------------------------------------------
float frostAmount(float2 g) // g relative to the window center
{
    float2 inner = WIN_H - 0.085;
    float rowH = inner.y * 2.0 / 3.0;
    float dx = min(abs(g.x), inner.x - abs(g.x));
    float yy = g.y + inner.y;
    float fy = yy - floor(yy / rowH) * rowH;
    float dy = min(fy, rowH - fy);
    float e = max(min(dx, dy), 0.0);
    float corner = sqrt(max(dx, 0.0) * max(dy, 0.0));

    // Delicate crystalline fern-like frost creeping from pane corners & bottom edge
    float f = saturate(1.0 - e / 0.042) * 0.48 + saturate(1.0 - corner / 0.095) * 0.68;
    f += saturate(1.0 - yy / 0.34) * 0.42;

    float2 fernUv = g * 34.0 + float2(fbm2(g * 14.0), fbm2(g * 14.0 + 7.3)) * 1.6;
    float crystal = fbm2(fernUv) * 0.65 + noise2(g * 110.0) * 0.35;
    f *= smoothstep(0.28, 0.72, crystal + 0.28 * f);

    // Storytelling physical touch: warmth from the two sill candles melts clear frost-free halos!
    float2 worldG = g + WIN_C.xy;
    float2 c1 = float2(CANDLES[3].x, CANDLES[3].y + CANDLES[3].w + 0.04);
    float2 c2 = float2(CANDLES[4].x, CANDLES[4].y + CANDLES[4].w + 0.04);
    float melt1 = smoothstep(0.08, 0.24, length((worldG - c1) * float2(1.0, 0.80)));
    float melt2 = smoothstep(0.08, 0.24, length((worldG - c2) * float2(1.0, 0.80)));
    f *= min(melt1, melt2);

    return saturate(f) * 0.88;
}

float glassFactor(float3 P, float3 L, float tmax)
{
    if (abs(L.z) < 1e-5) return 1.0;
    float tg = (GLASS_Z - P.z) / L.z;
    if (tg <= 0.0 || tg >= tmax) return 1.0;
    float2 g = (P + L * tg).xy - WIN_C.xy;
    if (any(abs(g) >= WIN_H - 0.035)) return 1.0;
    return (1.0 - frostAmount(g)) * 0.92;
}

// ---- Materials -------------------------------------------------------------------------------
struct Surf
{
    float3 albedo;
    float3 emission;
    float3 specTint;
    float spec;      // reflectance at normal incidence
    float rough;
    float opacity;   // < 1: flame (emissive, see-through)
    bool nee;        // its light already arrives through direct sampling (skip after a diffuse bounce)
    int tag;         // which light it belongs to for the effect map: 0 none, 1 fire/candles, 2 fairy lights
    bool isLight;    // pure emitter: the path ends here
};

float3 woodGrain(float2 uv, float3 base, float seed)
{
    float g = fbm2(uv + seed * 13.1);
    float rings = 0.5 + 0.5 * sin(uv.y * 0.7 + g * 9.0);
    return base * (0.72 + 0.35 * g + 0.15 * rings);
}

Surf getSurface(float3 p, float3 n, float mat)
{
    Surf s;
    s.albedo = 0.5;
    s.emission = 0;
    s.specTint = 1;
    s.spec = 0.04;
    s.rough = 0.6;
    s.opacity = 1.0;
    s.nee = false;
    s.isLight = false;
    s.tag = 0;

    int id = int(floor(mat + 0.001));
    float sub = round(frac(mat + 0.0001) * 100.0);

    if (id == 1) // floor planks
    {
        float px = p.x / 0.16;
        float ix = floor(px);
        float pz = p.z / 1.9 + hash11(ix * 1.3) * 3.0;
        float iz = floor(pz);
        float var = hash21(float2(ix, iz));
        float3 c = woodGrain(float2(p.z * 2.0, p.x * 55.0), FLOOR_COLOR * (0.7 + 0.5 * var), var);
        float gap = smoothstep(0.0, 0.02, min(frac(px), 1.0 - frac(px))) * smoothstep(0.0, 0.003, min(frac(pz), 1.0 - frac(pz)));
        s.albedo = c * (0.3 + 0.7 * gap);
        s.spec = 0.05;
        s.rough = 0.17 + 0.15 * noise2(p.xz * 3.0);
    }
    else if (id == 2) // ceiling boards
    {
        float pz = p.z / 0.14;
        float var = hash11(floor(pz));
        float gap = smoothstep(0.0, 0.03, min(frac(pz), 1.0 - frac(pz)));
        s.albedo = woodGrain(float2(p.x * 2.0, p.z * 60.0), float3(0.20, 0.10, 0.045) * (0.75 + 0.4 * var), var) * (0.4 + 0.6 * gap);
        s.spec = 0.02;
    }
    else if (id == 3) // hand-hewn ceiling beams
    {
        float grain = fbm2(float2(p.x * 1.8, (p.y + p.z) * 32.0));
        float fine = noise2(float2(p.x * 14.0, (p.y + p.z) * 110.0));
        float3 beamCol = float3(0.115, 0.056, 0.026) * (0.70 + 0.42 * grain + 0.14 * (fine - 0.5));
        s.albedo = beamCol;
        s.rough = lerp(0.76, 0.56, grain);
        s.spec = 0.028;
    }
    else if (id == 4) // hand-peeled alpine cabin wall logs (cathedral grain, knots, checks, satin-matte wood)
    {
        bool isSide = (abs(n.x) > abs(n.z));
        float wallId = isSide ? ((p.x < 0.0) ? 1.0 : 2.0) : 0.0;
        float sWall = isSide ? (ROOM_X - abs(p.x)) : p.z;
        float along = isSide ? p.z : p.x;
        float yOff  = isSide ? (LOG_SP * 0.5) : 0.0;

        float kLog, ycLog, rOuterLog;
        LogEval lv = evalLogSurface(sWall, p.y, along, yOff, wallId, kLog, ycLog, rOuterLog);

        // Natural per-log timber species & age tonal variation (honey pine, aged spruce, amber heartwood, cedar)
        float v = lv.logVar;
        float3 baseWood = (v < 0.25) ? float3(0.34, 0.175, 0.076)  // warm honey pine
                        : (v < 0.50) ? float3(0.28, 0.142, 0.062)  // aged amber spruce
                        : (v < 0.75) ? float3(0.38, 0.205, 0.092)  // pale golden heartwood
                                     : float3(0.24, 0.120, 0.054); // deeper weathered cedar

        // Macro mottling & fine longitudinal wood fibers
        float mottle = fbm2(float2(along * 0.85 + v * 11.0, lv.theta * 2.0 + kLog * 3.7));
        float fineFiber = noise2(float2(along * 16.0 + v * 7.0, lv.theta * 84.0 + kLog * 5.3));
        float poreSpeck = noise2(float2(along * 38.0, lv.theta * 170.0));

        // Stronger earlywood (warm golden) vs latewood (rich dark chestnut) cathedral ring contrast
        float3 earlyCol = baseWood * (1.10 + 0.26 * (mottle - 0.5));
        float3 lateCol  = baseWood * float3(0.48, 0.38, 0.30);
        float3 c = lerp(earlyCol, lateCol, lv.latewood * 0.88);

        // Subtle pale wood-shaving sheen on high drawknife facets + longitudinal fiber variation
        c *= (0.94 + 0.12 * lv.hewnMask) * (0.85 + 0.26 * lv.fiber) * (0.90 + 0.20 * fineFiber) * (0.94 + 0.12 * poreSpeck);

        // Warm compressed ring collar + dark resinous heartwood inside wood knots
        c = lerp(c, baseWood * float3(0.68, 0.54, 0.40), lv.knotRim * 0.55);
        float3 knotDark = baseWood * float3(0.22, 0.15, 0.11);
        c = lerp(c, knotDark, lv.knotMask * 0.88);

        // Subtle darkening where log undersides tuck tightly against the chinking seam
        float seamAO = lerp(0.68, 1.0, smoothstep(1.25, 0.75, abs(lv.theta)));
        c *= seamAO;

        // Deep longitudinal drying checks (dark weathered rough fissure interior)
        float3 checkCol = float3(0.028, 0.016, 0.009);
        c = lerp(c, checkCol, lv.checkMask * 0.92);

        s.albedo = c;

        // Natural satin-matte hand-peeled wood roughness (zero plastic pipe glare, cleaner path tracing!)
        float woodRough = lerp(0.72, 0.50, lv.latewood)
                        + (1.0 - fineFiber) * 0.10
                        + (mottle - 0.5) * 0.10
                        - lv.knotMask * 0.10;
        woodRough = lerp(saturate(woodRough), 0.96, lv.checkMask);
        s.rough = clamp(woodRough, 0.40, 0.96);
        s.spec = lerp(0.026 + 0.014 * lv.latewood + 0.012 * lv.knotMask, 0.010, lv.checkMask);
    }
    else if (id == 5) // hand-troweled sandy lime chinking between logs
    {
        float trowel = fbm2(float2((p.x + p.z) * 4.5, p.y * 16.0));
        float sand = noise3(p * 150.0);
        // Subtle crevice darkening near upper/lower log contact lines
        float yMod = frac(p.y / LOG_SP);
        float edgeShade = 0.80 + 0.20 * sin(yMod * PI);
        float3 chinkCol = float3(0.48, 0.44, 0.375) * (0.84 + 0.26 * trowel) * (0.90 + 0.20 * sand) * edgeShade;
        s.albedo = chinkCol;
        s.rough = 0.96;
        s.spec = 0.015;
    }
    else if (id == 6) // aged stained timber window frame (aligned plank grain)
    {
        float2 qWin = p.xy - WIN_C.xy;
        bool isVert = (abs(qWin.x) > WIN_H.x - 0.03 && abs(qWin.y) < WIN_H.y + 0.02);
        float2 gUv = isVert ? float2(p.y * 2.5, p.x * 48.0 + p.z * 25.0)
                            : float2(p.x * 2.5, p.y * 48.0 + p.z * 25.0);
        s.albedo = woodGrain(gUv, float3(0.135, 0.068, 0.032), 5.0);
        s.rough = 0.44;
        s.spec = 0.032;
    }
    else if (id == 7) // wind-drifted snow on the outer sill with fine ice sparkle
    {
        float spark = smoothstep(0.92, 0.99, noise3(p * 190.0));
        s.albedo = float3(0.84, 0.88, 0.96) + float3(0.14, 0.14, 0.16) * spark;
        s.rough = lerp(0.92, 0.18, spark);
        s.spec = lerp(0.025, 0.14, spark);
    }
    else if (id == 8) // sculpted 3D alpine stone masonry, arch voussoirs, and firebox firebricks
    {
        float3 q = p - float3(FP_X, 0.0, 0.0);
        StoneEval st = evalFireplaceStone(q);
        float h = st.stoneId;

        if (st.kind > 2.5) // interior refractory firebrick
        {
            float3 brickPalette = lerp(float3(0.24, 0.12, 0.075), float3(0.32, 0.18, 0.11), h);
            float brickGrain = 0.80 + 0.35 * fbm3(p * 26.0 + h * 11.0);
            float3 fireMortar = float3(0.16, 0.145, 0.125) * (0.85 + 0.30 * noise3(p * 130.0));
            float3 c = lerp(fireMortar, brickPalette * brickGrain, st.stoneMask);

            // Heavy organic soot plume inside the firebox, warmer ash dust near the hearth floor
            float heatPlume = smoothstep(0.45, 0.0, abs(q.x)) * smoothstep(0.18, 0.62, q.y);
            float backSoot = smoothstep(0.42, 0.10, q.z);
            float soot = saturate(0.55 * backSoot + 0.55 * heatPlume + 0.25 * fbm3(p * 8.0));
            float ashDust = smoothstep(0.28, 0.16, q.y) * 0.28 * fbm3(p * 14.0);
            c = c * (1.0 - soot * 0.82) + float3(0.20, 0.18, 0.16) * ashDust;

            s.albedo = c * st.creviceAO;
            s.rough = lerp(0.96, 0.84, st.stoneMask);
            s.spec = lerp(0.015, 0.025, st.stoneMask);
        }
        else // exterior alpine fieldstone, arch voussoirs, and dressed jamb quoins
        {
            // Calibrated realistic alpine lodge stonework palette (warm limestone, sandstone, dove granite, slate)
            float3 rockBase;
            if (st.kind > 0.5)
            {
                // Arch voussoirs & jamb quoins: cohesive warm dressed alpine sandstone & pale granite
                rockBase = (h < 0.35) ? float3(0.42, 0.36, 0.28)
                         : (h < 0.70) ? float3(0.35, 0.33, 0.31)
                                      : float3(0.46, 0.39, 0.30);
            }
            else
            {
                rockBase = (h < 0.18) ? float3(0.44, 0.38, 0.30)  // warm honey-buff limestone
                         : (h < 0.36) ? float3(0.28, 0.31, 0.35)  // cool weathered blue-grey slate
                         : (h < 0.54) ? float3(0.36, 0.34, 0.32)  // speckled dove-grey granite
                         : (h < 0.70) ? float3(0.40, 0.30, 0.22)  // warm ochre alpine sandstone
                         : (h < 0.85) ? float3(0.23, 0.225, 0.22) // deep charcoal-grey granite
                                      : float3(0.48, 0.43, 0.35); // pale dressed limestone
            }

            // Natural mottled mineral coloration (smooth organic mottling, no harsh stripey lines)
            float grain = fbm3(p * 14.0 + h * 23.0);
            float mottle = fbm3(p * 4.5 + h * 47.0);
            float micro = noise3(p * 115.0 + h * 7.0);
            float mica = smoothstep(0.84, 0.96, noise3(p * 165.0 + h * 41.0));

            float3 warmTint = float3(0.04, 0.025, 0.01) * (mottle - 0.5);
            float3 stoneCol = rockBase * (0.80 + 0.30 * grain + 0.16 * (mottle - 0.5)) + warmTint;
            // Subtle paler chalky highlight along hand-dressed bevel edges & quartz flecks
            stoneCol = lerp(stoneCol, stoneCol * 1.18 + float3(0.03, 0.027, 0.023), st.edgeWear * 0.38);
            stoneCol += float3(0.065, 0.062, 0.058) * mica;
            stoneCol *= (0.92 + 0.16 * micro);

            // Recessed sandy lime mortar (pale warm taupe-grey; real 3D path-traced shadows darken the joints)
            float mortarSand = 0.86 + 0.28 * noise3(p * 160.0);
            float3 mortarCol = float3(0.36, 0.335, 0.295) * mortarSand;

            float3 c = lerp(mortarCol, stoneCol, st.stoneMask);

            // Subtle realistic soot plume rising above the firebox arch without obscuring the keystone
            float plumeNoise = 0.72 + 0.55 * fbm2(float2(q.x * 5.0, q.y * 4.0));
            float archSoot = smoothstep(0.32, 0.0, abs(q.x))
                           * smoothstep(1.30, 0.96, q.y)
                           * smoothstep(0.88, 0.97, q.y)
                           * step(FP_D - 0.05, q.z)
                           * saturate(plumeNoise) * 0.26;
            c *= (1.0 - archSoot);

            s.albedo = c * st.creviceAO;
            float stoneRough = lerp(0.54, 0.80, grain) - mica * 0.20;
            s.rough = lerp(0.96, saturate(stoneRough), st.stoneMask);
            s.spec = lerp(0.015, 0.040 + 0.035 * mica, st.stoneMask);
        }
    }
    else if (id == 9) // slate hearth
    {
        float2 t = p.xz / 0.30;
        float var = hash21(floor(t));
        float grout = smoothstep(0.0, 0.03, min(min(frac(t.x), 1.0 - frac(t.x)), min(frac(t.y), 1.0 - frac(t.y))));
        s.albedo = float3(0.085, 0.085, 0.095) * (0.75 + 0.5 * var) * (0.85 + 0.3 * noise2(p.xz * 30.0)) * (0.5 + 0.5 * grout);
        s.spec = 0.05;
        s.rough = 0.25;
    }
    else if (id == 10) // mantel
    {
        s.albedo = woodGrain(float2(p.x * 1.5, (p.y + p.z) * 50.0), float3(0.13, 0.055, 0.022), 9.0);
        s.spec = 0.05;
        s.rough = 0.22;
    }
    else if (id == 11) // charred logs with glowing cracks
    {
        s.tag = 1;
        s.albedo = float3(0.025, 0.02, 0.018);
        float crack = smoothstep(0.08, 0.0, abs(noise3(p * 32.0) - 0.5));
        float heat = saturate(1.0 - (p.y - 0.17) / 0.24);
        s.emission = float3(1.0, 0.26, 0.04) * 5.0 * crack * heat * heat;
        s.rough = 0.9;
        s.nee = true; // the fire light ball already covers it
    }
    else if (id == 12) // ember bed
    {
        s.tag = 1;
        float e = noise3(p * 30.0) * 0.7 + noise3(p * 90.0) * 0.3;
        s.albedo = 0.04;
        s.emission = float3(1.0, 0.28, 0.05) * 4.5 * e * e;
        s.nee = true;
    }
    else if (id == 13) // fire flames
    {
        s.tag = 1;
        float hy = saturate((p.y - FIRE_BASE.y) / 0.5);
        float core = 1.0 - hy;
        float3 c = lerp(float3(1.0, 0.30, 0.05), float3(1.0, 0.78, 0.42), core * core);
        s.albedo = 0;
        s.emission = c * FLAME_GLOW * (0.3 + 1.3 * core * core);
        s.opacity = lerp(0.85, 0.3, hy);
        s.nee = true;
    }
    else if (id == 14) // garland and wreath needles
    {
        s.albedo = float3(0.025, 0.07, 0.032) * (0.5 + 0.9 * noise3(p * 45.0));
        s.rough = 0.6;
    }
    else if (id == 15 || id == 24) // fairy light bulbs (garland vs miniature tree lights)
    {
        s.tag = 2;
        s.albedo = 0;
        if (id == 24)
        {
            // Warmer, delicate miniature tree fairy lights (no blinding white washout!)
            float3 treeBulbCol = float3(1.0, 0.56, 0.22);
            s.emission = treeBulbCol * (BULB_POWER * 0.72) * (0.65 + 0.18 * sub);
        }
        else
        {
            s.emission = BULB_COLOR * BULB_POWER;
        }
        s.nee = true;
        s.isLight = true;
    }
    else if (id == 16) // berries
    {
        s.albedo = float3(0.40, 0.015, 0.02);
        s.spec = 0.06;
        s.rough = 0.15;
    }
    else if (id == 17) // red velvet
    {
        s.albedo = float3(0.28, 0.012, 0.018) * (0.85 + 0.3 * noise3(p * 60.0));
        s.rough = 0.5;
        s.spec = 0.03;
    }
    else if (id == 18) // white fur
    {
        s.albedo = float3(0.78, 0.75, 0.70) * (0.85 + 0.2 * noise3(p * 120.0));
        s.rough = 1.0;
        s.spec = 0.01;
    }
    else if (id == 19) // knitted stockings with a Nordic stripe
    {
        float band = frac(p.y * 9.0);
        float3 baseC = (sub < 0.5) ? float3(0.32, 0.02, 0.02) : float3(0.03, 0.11, 0.05);
        float3 stripe = (sub < 0.5) ? float3(0.70, 0.65, 0.55) : float3(0.32, 0.02, 0.02);
        float zig = abs(frac(p.x * 22.0) - 0.5);
        float st = step(abs(band - 0.5), 0.12 + 0.1 * zig);
        float knit = 0.8 + 0.2 * abs(sin(p.x * 260.0)) * abs(sin(p.y * 180.0));
        s.albedo = lerp(baseC, stripe, st) * knit;
        s.rough = 0.9;
        s.spec = 0.01;
    }
    else if (id == 20) // candle wax with a warm glow under the flame
    {
        s.tag = 1;
        float glow = 0.0;
        [unroll] for (int i = 0; i < 5; ++i)
        {
            float4 c = CANDLES[i];
            if (length(p.xz - c.xz) < CANDLE_R + 0.01 && abs(p.y - c.y - c.w * 0.5) < c.w * 0.5 + 0.01)
                glow = exp(-(c.y + c.w - p.y) * 22.0);
        }
        s.albedo = float3(0.80, 0.66, 0.48);
        s.emission = CANDLE_COLOR * 1.4 * glow;
        s.rough = 0.4;
    }
    else if (id == 21) // candle flame
    {
        s.tag = 1;
        s.albedo = 0;
        s.emission = CANDLE_COLOR * CANDLE_POWER;
        s.opacity = 0.9;
        s.nee = true;
    }
    else if (id == 22) // sculpted 3D Nordmann fir / alpine spruce needles
    {
        float3 q = p - TREE_P;
        float rNorm = saturate(length(q.xz) / max(treeRadiusAt(q.y), 0.05));
        float fine = noise3(p * 75.0);
        float micro = noise3(p * 160.0);
        float clump = fbm3(p * 20.0);
        // Deep rich Nordic forest pine transitioning to lush spruce emerald & waxy fresh tips
        float3 deepPine   = float3(0.006, 0.020, 0.010);
        float3 midSpruce  = float3(0.015, 0.052, 0.022);
        float3 freshTip   = float3(0.036, 0.095, 0.036);
        float3 blueSheen  = float3(0.018, 0.052, 0.044);

        float tipMask = smoothstep(0.45, 0.96, rNorm) * (0.65 + 0.35 * fine);
        float3 c = lerp(deepPine, midSpruce, smoothstep(0.18, 0.72, rNorm));
        c = lerp(c, freshTip, tipMask * 0.75);
        c = lerp(c, blueSheen, saturate(n.y) * 0.22 * smoothstep(0.4, 0.9, fine));
        c *= 0.65 + 0.58 * clump * (0.75 + 0.45 * micro);

        s.albedo = c;
        s.rough = lerp(0.54, 0.32, saturate(fine * 0.7 + saturate(n.y) * 0.3));
        s.spec = 0.048;
    }
    else if (id == 23) // woody spruce trunk & inner branches
    {
        float bark = fbm3(p * 28.0);
        s.albedo = float3(0.085, 0.045, 0.024) * (0.65 + 0.65 * bark);
        s.rough = 0.88;
        s.spec = 0.02;
    }
    else if (id == 25) // blown-glass ornaments, caps & draped antique-gold bead garland
    {
        float3 c = (sub < 0.5) ? float3(0.68, 0.022, 0.026)  // ruby crimson glass
                 : (sub < 1.5) ? float3(0.88, 0.58, 0.20)    // burnished warm gold glass
                 : (sub < 2.5) ? float3(0.80, 0.76, 0.70)    // antique champagne silver
                 : (sub < 3.5) ? float3(0.36, 0.018, 0.055)  // deep plum-burgundy glass
                               : float3(0.82, 0.58, 0.22);   // antique brushed-gold garland beads & caps
        s.albedo = c * ((sub > 3.5) ? 0.12 : 0.04);
        s.specTint = c;
        s.spec = (sub > 3.5) ? 0.88 : 0.96;
        s.rough = (sub > 2.5 && sub < 3.5) ? 0.24 : (sub > 3.5 ? 0.30 : 0.055);
    }
    else if (id == 26) // faceted 3D heirloom brass/gold star topper
    {
        float3 sq = p - STAR_POS;
        float coreGlow = exp(-length(sq) * 26.0);
        s.albedo = float3(0.14, 0.09, 0.03);
        s.specTint = float3(1.0, 0.76, 0.32);
        s.spec = 0.94;
        s.rough = 0.16;
        // Calibrated for EXPOSURE=12 so 3D brass pyramid facets & inner rays shine rich gold without clipping white!
        s.emission = float3(1.0, 0.58, 0.14) * (0.07 + 0.32 * coreGlow);
    }
    else if (id == 27) // gifts: wrapping paper (sub < 20) or ribbon
    {
        int gi = int(sub) % 20;
        int ci = int(GIFT_SIZE[gi].w);
        bool ribbon = sub >= 19.5;
        float3 paper = (ci == 0) ? float3(0.45, 0.03, 0.03) : (ci == 1) ? float3(0.04, 0.15, 0.07)
                     : (ci == 2) ? float3(0.60, 0.42, 0.15) : (ci == 3) ? float3(0.75, 0.70, 0.60) : float3(0.03, 0.05, 0.18);
        float3 rib = (ci == 0 || ci == 4) ? float3(0.85, 0.62, 0.25) : (ci == 2) ? float3(0.40, 0.02, 0.03) : float3(0.45, 0.03, 0.04);
        if (ribbon)
        {
            s.albedo = rib * 0.6;
            s.specTint = rib;
            s.spec = 0.15;
            s.rough = 0.2;
        }
        else
        {
            float2 dots = frac((p.xz + p.y) * 18.0) - 0.5;
            if (ci == 3 && dot(dots, dots) < 0.06) paper = float3(0.45, 0.03, 0.03);
            if (ci == 4 && hash21(floor((p.xz + p.yy) * 25.0)) > 0.93) paper = float3(0.8, 0.6, 0.25);
            s.albedo = paper;
            s.spec = (ci == 2) ? 0.25 : 0.04;
            s.rough = (ci == 2) ? 0.25 : 0.45;
        }
    }
    else if (id == 28) // wool rug with a Nordic border
    {
        float2 q = rot2(p.xz - RUG_C, RUG_YAW);
        float2 e = RUG_R - abs(q);
        float edge = min(e.x, e.y);
        float3 field = float3(0.17, 0.028, 0.022);
        float3 cream = float3(0.45, 0.39, 0.29);
        float3 green = float3(0.045, 0.075, 0.042);
        float3 c = field * 0.8;
        if (edge > 0.025 && edge < 0.085) c = cream;
        else if (edge >= 0.085 && edge < 0.10) c = green;
        else if (edge >= 0.10 && edge < 0.26)
        {
            float along = (e.x < e.y) ? q.y : q.x;
            float across = (edge - 0.18) / 0.08;
            float dia = abs(frac(along / 0.16) - 0.5) * 2.0 + abs(across);
            c = (dia < 0.7) ? cream : (dia < 0.9) ? green : field;
        }
        else if (edge >= 0.26 && edge < 0.28) c = cream * 0.9;
        else if (edge >= 0.28)
        {
            float2 m = abs(q) / float2(0.75, 0.48);
            float ring = abs(m.x + m.y - 0.75);
            c = field * (0.85 + 0.3 * noise2(q * 6.0));
            if (ring < 0.035 || abs(m.x + m.y - 0.45) < 0.025) c = cream;
            else if (m.x + m.y < 0.2) c = green;
        }
        c *= 0.85 + 0.3 * noise2(q * 140.0);
        s.albedo = c;
        s.rough = 1.0;
        s.spec = 0.0;
    }
    else if (id == 29) // wicker
    {
        float3 q = p - BASKET_P;
        float a = atan2(q.z, q.x);
        float weave = sin(a * 70.0) * sin(q.y * 95.0);
        s.albedo = float3(0.30, 0.19, 0.09) * (0.65 + 0.35 * abs(weave));
        s.rough = 0.8;
    }
    else if (id == 30) // birch bark
    {
        float marks = smoothstep(0.62, 0.72, noise2(float2(p.x * 8.0 + p.z * 8.0, p.y * 60.0)));
        s.albedo = lerp(float3(0.62, 0.60, 0.55), float3(0.04, 0.035, 0.03), marks);
        s.rough = 0.7;
    }
    else if (id == 31) // clear crystalline icicles hanging outside the window lintel
    {
        float iceTex = noise3(p * 85.0);
        s.albedo = float3(0.36, 0.48, 0.68) * (0.85 + 0.30 * iceTex);
        s.specTint = float3(0.88, 0.94, 1.0);
        s.spec = 0.22;
        s.rough = 0.08 + 0.06 * iceTex;
        // Subtle moonlit internal ice scatter
        s.emission = float3(0.014, 0.022, 0.042);
    }
    return s;
}

// ---- Direct light -------------------------------------------------------------------------
bool setupShadowRay(float3 P, float3 n, out float3 L, out float tmax, out float3 contrib, out bool needEscape)
{
    float u = rand();
    float3 Le = 0;
    float invPdf = 0;
    float choice = 1;
    needEscape = false;
    contrib = 0;
    L = n;
    tmax = 0;
    if (u < LIGHT_PICK.x)
    {
        choice = LIGHT_PICK.x;
        g_shadowTag = 1;
        L = sampleSphere(P, FIRE_POS, FIRE_RADIUS, invPdf, tmax);
        Le = FIRE_COLOR * FIRE_POWER;
    }
    else if (u < LIGHT_PICK.x + LIGHT_PICK.y)
    {
        // Resampled importance sampling: draw a few random bulbs, keep one in
        // proportion to its unshadowed contribution (near, facing bulbs win).
        float wSum = 0;
        float selPhat = 0;
        float selLe = 1;
        float selR = BULB_RADIUS;
        bool selIsTree = true;
        float3 selPos = 0;
        [loop] for (int k = 0; k < BULB_CANDIDATES; ++k)
        {
            float3 bp;
            float le = 1.0;
            float pc;
            float rBulb;
            bool isTreeBulb;
            if (rand() < 0.85)
            {
                int row = min(int(rand() * float(BULB_ROWS)), BULB_ROWS - 1);
                int cols = bulbCols(row);
                int col = min(int(rand() * float(cols)), cols - 1);
                pc = 0.85 / float(BULB_ROWS * cols);
                bp = treeBulbPos(row, col);
                le = bulbBrightness(row, col) * 0.72;
                rBulb = TREE_BULB_R;
                isTreeBulb = true;
            }
            else
            {
                int i = min(int(rand() * float(GARLAND_BULBS)), GARLAND_BULBS - 1);
                pc = 0.15 / float(GARLAND_BULBS);
                bp = garlandBulbPos(i);
                rBulb = BULB_RADIUS;
                isTreeBulb = false;
            }
            float3 dv = bp - P;
            float d2 = max(dot(dv, dv), 1e-4);
            float phat = le * (rBulb * rBulb) * max(dot(n, dv), 0.0) * rsqrt(d2) / d2;
            float w = phat / pc;
            wSum += w;
            if (w > 0.0 && rand() * wSum < w)
            {
                selPhat = phat;
                selLe = le;
                selR = rBulb;
                selIsTree = isTreeBulb;
                selPos = bp;
            }
        }
        if (wSum <= 0.0 || selPhat <= 0.0) return false;
        choice = LIGHT_PICK.y * selPhat * float(BULB_CANDIDATES) / wSum;
        g_shadowTag = 2;
        L = sampleSphere(P, selPos, selR, invPdf, tmax);
        float3 bCol = selIsTree ? float3(1.0, 0.56, 0.22) : BULB_COLOR;
        Le = bCol * BULB_POWER * selLe;
    }
    else if (u < LIGHT_PICK.x + LIGHT_PICK.y + LIGHT_PICK.z)
    {
        // pick a candle in proportion to how much it can light this point
        float total = 0;
        [unroll] for (int i = 0; i < 5; ++i)
        {
            float3 dv = candleFlamePos(i) - P;
            total += max(dot(n, dv), 0.0) * pow(max(dot(dv, dv), 1e-4), -1.5);
        }
        if (total <= 0.0) return false;
        float pick = rand() * total;
        float3 cp = candleFlamePos(4);
        float wPick = 0;
        float acc = 0;
        [unroll] for (int j = 0; j < 5; ++j)
        {
            float3 dv = candleFlamePos(j) - P;
            float w = max(dot(n, dv), 0.0) * pow(max(dot(dv, dv), 1e-4), -1.5);
            if (wPick == 0.0 && w > 0.0 && pick < acc + w) { cp = candleFlamePos(j); wPick = w; }
            acc += w;
        }
        if (wPick <= 0.0) return false;
        choice = LIGHT_PICK.z * wPick / total;
        g_shadowTag = 1;
        L = sampleSphere(P, cp, CANDLE_FLAME_R, invPdf, tmax);
        Le = CANDLE_COLOR * CANDLE_POWER;
    }
    else
    {
        choice = LIGHT_PICK.w;
        g_shadowTag = 0;
        L = MOON_DIR;
        tmax = 30.0;
        needEscape = true;
        float cm = dot(n, L);
        if (cm <= 0.0) return false;
        contrib = MOON_COLOR * MOON_POWER * cm / (PI * choice) * glassFactor(P, L, tmax);
        return true;
    }
    float c = dot(n, L);
    if (c <= 0.0 || tmax <= 0.0) return false;
    contrib = Le * (c * invPdf / (PI * choice)) * glassFactor(P, L, tmax);
    tmax = max(tmax - 0.003, 0.0);
    return true;
}

float3 clampLum(float3 c, float maxLum)
{
    float l = luminance(c);
    return (l > maxLum) ? c * (maxLum / l) : c;
}

// ---- Path tracer ----------------------------------------------------------------------------
// One loop handles camera, bounce and shadow rays so the scene is compiled
// into the shader only twice (march and normal), which keeps compiling fast.
float3 tracePath(float3 ro, float3 rd)
{
    float3 radiance = 0;
    float3 throughput = 1;
    int diffuseBounces = 0;
    bool afterDiffuse = false;

    bool shadowMode = false;
    bool shadowEscape = false;
    bool pathSkipFlames = false;
    bool bounceValid = false;
    float shadowTmax = 0;
    float3 shadowContrib = 0;
    int shadowTag = 0;
    float3 nextRo = 0;
    float3 nextRd = 0;

    g_skipFlames = false;
    [loop] for (int ev = 0; ev < 16; ++ev)
    {
        float2 h = march(ro, rd, shadowMode ? shadowTmax : 40.0);

        if (shadowMode)
        {
            bool visible = shadowEscape ? (h.y == -1.0) : (h.y < -1.5);
            if (visible) addLight(radiance, shadowContrib, shadowTag);
            shadowMode = false;
            g_skipFlames = pathSkipFlames;
            if (!bounceValid) break;
            ro = nextRo;
            rd = nextRd;
            continue;
        }

        // window glass: Fresnel reflection, frost, otherwise straight through
        if (abs(rd.z) > 1e-5)
        {
            float tg = (GLASS_Z - ro.z) / rd.z;
            if (tg > 1e-4 && tg < h.x)
            {
                float3 gp = ro + rd * tg;
                float2 g = gp.xy - WIN_C.xy;
                if (all(abs(g) < WIN_H - 0.035))
                {
                    float frost = frostAmount(g);
                    radiance += throughput * frost * FROST_GLOW;
                    float F = 0.04 + 0.96 * pow(1.0 - abs(rd.z), 5.0);
                    if (rand() < F) rd.z = -rd.z;
                    else throughput *= 1.0 - frost;
                    ro = gp + rd * 0.0005;
                    continue;
                }
            }
        }

        if (h.y == -1.0)
        {
            if (diffuseBounces == 0) g_outside += luminance(throughput);
            radiance += throughput * outsideRadiance(ro + rd * h.x, rd, !afterDiffuse);
            break;
        }
        if (h.y < 0.0) break;

        float3 p = ro + rd * h.x;
        float3 n = calcNormal(p, h.x);
        Surf s = getSurface(p, n, h.y);

        if (s.opacity < 1.0) // flames: glow, then look through them
        {
            if (!afterDiffuse)
            {
                addLight(radiance, throughput * s.emission * s.opacity, s.tag);
                throughput *= 1.0 - s.opacity;
            }
            g_skipFlames = true;
            pathSkipFlames = true;
            ro = p + rd * 0.002;
            continue;
        }

        if (!(s.nee && afterDiffuse))
        {
            float3 e = throughput * s.emission;
            addLight(radiance, (diffuseBounces > 0) ? clampLum(e, 0.05) : e, s.tag);
        }
        if (s.isLight) break;

        float3 V = -rd;
        if (dot(n, V) < 0.0) n = -n;
        float cosV = saturate(dot(n, V));
        float3 F = s.specTint * (s.spec + (1.0 - s.spec) * pow(1.0 - cosV, 5.0));
        float pSpec = clamp(luminance(F), 0.0, 0.98);
        if (rand() < pSpec)
        {
            float3 H = sampleGGX(n, s.rough);
            float3 L = reflect(rd, H);
            if (dot(L, n) <= 0.0) break;
            throughput *= F / pSpec;
            ro = p + n * 0.0008;
            rd = L;
            afterDiffuse = false;
            continue;
        }
        throughput *= (1.0 - F) / (1.0 - pSpec) * s.albedo;

        diffuseBounces++;
        bounceValid = diffuseBounces < MAX_DIFFUSE && luminance(throughput) > 0.001;
        nextRo = p + n * 0.0008;
        nextRd = cosineSample(n);
        afterDiffuse = true;

        float3 L;
        float tmax;
        float3 contrib;
        bool esc;
        if (setupShadowRay(p, n, L, tmax, contrib, esc))
        {
            shadowContrib = clampLum(throughput * contrib, (diffuseBounces > 1) ? 0.05 : 0.6);
            shadowTag = g_shadowTag;
            shadowTmax = tmax;
            shadowEscape = esc;
            shadowMode = true;
            pathSkipFlames = g_skipFlames;
            g_skipFlames = true;
            ro = nextRo;
            rd = L;
            continue;
        }
        if (!bounceValid) break;
        ro = nextRo;
        rd = nextRd;
    }
    return radiance;
}

// ---- Camera -------------------------------------------------------------------------------------
float3 cameraRay(float2 pixel, out float3 ro)
{
    float2 uv = (pixel - 0.5 * g_resolution) / g_resolution.y;
    uv.y = -uv.y;
    float3 fw = normalize(CAM_TARGET - CAM_POS);
    float3 rt = normalize(cross(fw, float3(0.0, 1.0, 0.0)));
    float3 up = cross(rt, fw);
    float tanH = tan(radians(CAM_VFOV) * 0.5);
    float3 dir = normalize(fw + (uv.x * rt + uv.y * up) * (2.0 * tanH));
    float3 focus = CAM_POS + dir * (FOCUS_DIST / dot(dir, fw));
    float2 u = rand2();
    float2 lens = sqrt(u.x) * float2(cos(TAU * u.y), sin(TAU * u.y)) * APERTURE;
    ro = CAM_POS + rt * lens.x + up * lens.y;
    return normalize(focus - ro);
}

float4 PSMain(float4 svpos : SV_POSITION) : SV_TARGET
{
    uint2 pix = uint2(svpos.xy);
    g_seed = pcgHash(pix.x + pcgHash(pix.y + pcgHash(g_frameIndex * 7919u + 17u)));
    float3 ro;
    float3 rd = cameraRay(float2(pix) + rand2(), ro);
    float3 col = tracePath(ro, rd) * EXPOSURE;
    if (any((asuint(col) & 0x7f800000u) == 0x7f800000u)) return 0; // drop NaN/Inf samples
    if (g_options.y > 0.5) // effect map: outdoors, fire light, fairy light, total brightness
        return float4(g_outside, g_fireLum * EXPOSURE, g_bulbLum * EXPOSURE, luminance(col));
    return float4(col, 1.0);
}
