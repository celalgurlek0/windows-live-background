// Stone fireplace with the fire, mantel, garland, stockings, wreath and candles.

static const float3 FIRE_BASE = float3(FP_X, 0.27, 0.36);
static const int GARLAND_BULBS = 14;
static const float GARLAND_Z = 0.775;
static const float GARLAND_X0 = FP_X - FP_HW - 0.15;
static const float GARLAND_LEN = 2.0 * FP_HW + 0.30;

// ---- Fire -------------------------------------------------------------------------
float flameSdf(float3 p)
{
    float3 q = p - FIRE_BASE;
    float d = 1e3;
    [loop] for (int k = 0; k < 7; ++k)
    {
        float fk = float(k);
        float center = 1.0 - abs(fk - 3.0) / 3.0;
        float h = 0.20 + 0.26 * center + 0.07 * hash11(fk * 3.7 + 0.5);
        float w = 0.045 + 0.025 * center;
        float3 t = q - float3((fk - 3.0) * 0.068 + 0.015 * sin(fk * 3.1), 0.0, 0.035 * sin(fk * 1.7));
        float u = saturate(t.y / h);
        t.x += (3.0 - fk) * 0.03 * u * u + 0.028 * sin(t.y * 15.0 + fk * 2.1) * u;
        t.z += 0.018 * sin(t.y * 12.0 + fk * 4.3) * u;
        float r = w * pow(1.0 - u, 1.25) * (0.55 + 0.45 * smoothstep(0.0, 0.2, u));
        float dk = max(length(t.xz) - r, max(-t.y, t.y - h));
        d = smin(d, dk, 0.035);
    }
    return 0.6 * (d + 0.010 * (noise3(p * 26.0) - 0.5));
}

void mapFire(float3 p, inout float2 res)
{
    float logs = sdCapsule(p, float3(FP_X - 0.30, 0.235, 0.30), float3(FP_X + 0.26, 0.235, 0.40), 0.066);
    logs = min(logs, sdCapsule(p, float3(FP_X - 0.24, 0.240, 0.44), float3(FP_X + 0.30, 0.245, 0.26), 0.062));
    logs = min(logs, sdCapsule(p, float3(FP_X - 0.20, 0.345, 0.34), float3(FP_X + 0.17, 0.335, 0.37), 0.052));
    logs += 0.006 * (noise3(p * 40.0) - 0.5);
    opU(res, logs, MAT_FIRELOG);

    float embers = sdEllipsoid(p - float3(FP_X, 0.175, 0.35), float3(0.33, 0.03, 0.17));
    opU(res, embers, MAT_EMBERS);

    if (!g_skipFlames)
    {
        float bFlame = sdBox(p - (FIRE_BASE + float3(0.0, 0.26, 0.0)), float3(0.32, 0.30, 0.16));
        if (bFlame < res.x) opU(res, flameSdf(p), MAT_FLAME);
    }
}

// ---- Mantel decorations ---------------------------------------------------------
float garlandY(float x)
{
    float s = (x - GARLAND_X0) / (GARLAND_LEN / 3.0);
    return MANTEL_TOP - 0.03 - 0.12 * sin(PI * frac(s));
}

float3 garlandBulbPos(int i)
{
    float x = GARLAND_X0 + (float(i) + 0.5) * GARLAND_LEN / float(GARLAND_BULBS);
    return float3(x, garlandY(x) - 0.012, GARLAND_Z + 0.046);
}

void mapGarland(float3 p, inout float2 res)
{
    float dTube = length(float2(p.y - garlandY(p.x), p.z - GARLAND_Z)) * 0.8 - 0.05;
    dTube = max(dTube, abs(p.x - FP_X) - GARLAND_LEN * 0.5);
    dTube += 0.016 * (noise3(p * 45.0) - 0.5) + 0.010 * (noise3(p * 13.0) - 0.5);
    opU(res, dTube * 0.7, MAT_GARLAND);

    float spacing = GARLAND_LEN / float(GARLAND_BULBS);
    int i = clamp(int(floor((p.x - GARLAND_X0) / spacing)), 0, GARLAND_BULBS - 1);
    opU(res, length(p - garlandBulbPos(i)) - BULB_RADIUS, MAT_GBULB);

    // berry pairs between the bulbs
    float bx = GARLAND_X0 + (clamp(round((p.x - GARLAND_X0) / spacing), 1.0, float(GARLAND_BULBS) - 1.0)) * spacing;
    float3 bc = float3(bx, garlandY(bx) + 0.022, GARLAND_Z + 0.040);
    float dBerry = min(length(p - bc - float3(-0.012, 0.0, 0.0)), length(p - bc - float3(0.011, 0.012, -0.004))) - 0.012;
    opU(res, dBerry, MAT_BERRY);
}

void mapStocking(float3 p, float3 anchor, float dir, float patternId, inout float2 res)
{
    float3 q = p - anchor;
    q.x *= dir;
    float leg = sdRoundBox(q - float3(0.0, -0.20, 0.0), float3(0.075, 0.17, 0.028), 0.026);
    float foot = sdRoundBox(q - float3(0.055, -0.36, 0.0), float3(0.115, 0.058, 0.028), 0.05);
    opU(res, smin(leg, foot, 0.03), MAT_STOCKING + 0.01 * patternId);
    float cuff = sdRoundBox(q - float3(0.0, -0.035, 0.0), float3(0.092, 0.05, 0.04), 0.03);
    cuff += 0.004 * (noise3(p * 60.0) - 0.5);
    opU(res, cuff, MAT_FUR);
}

void mapWreath(float3 p, inout float2 res)
{
    float3 q = p - float3(FP_X, 2.08, FP_D + 0.060);
    float ring = sdTorusZ(q, 0.225, 0.058);
    ring += 0.020 * (noise3(p * 38.0) - 0.5) + 0.012 * (noise3(p * 11.0) - 0.5);
    opU(res, ring * 0.7, MAT_GARLAND);

    // berry clusters around the ring
    float a = atan2(q.y, q.x);
    float cell = round(a / (TAU / 11.0));
    float ac = cell * (TAU / 11.0) + 0.12;
    float3 bc = float3(cos(ac) * 0.225, sin(ac) * 0.225, 0.05);
    float dBerry = min(length(q - bc) - 0.014, length(q - bc - float3(0.018, 0.012, -0.006)) - 0.012);
    opU(res, dBerry, MAT_BERRY);

    // velvet bow at the bottom
    float3 b = q - float3(0.0, -0.225, 0.07);
    float3 bm = float3(abs(b.x), b.y, b.z);
    float loops = sdEllipsoid(float3(rot2(bm.xy - float2(0.06, 0.012), 0.35), bm.z), float3(0.06, 0.032, 0.018));
    float knot = sdEllipsoid(b, float3(0.022, 0.024, 0.022));
    float3 tq = float3(rot2(bm.xy - float2(0.03, -0.07), 0.3), bm.z + 0.005);
    float tails = sdRoundBox(tq, float3(0.017, 0.065, 0.004), 0.003);
    opU(res, min(min(loops, knot), tails), MAT_VELVET);
}

// ---- Candles ----------------------------------------------------------------------
float3 candleFlamePos(int i)
{
    float4 c = CANDLES[i];
    return float3(c.x, c.y + c.w + 0.030, c.z);
}

void mapCandle(float3 p, int i, inout float2 res)
{
    float4 c = CANDLES[i];
    float3 q = p - float3(c.x, c.y + c.w * 0.5, c.z);
    float body = sdCylinder(q, c.w * 0.5 - 0.004, CANDLE_R - 0.004) - 0.004;
    // slightly melted, concave top
    float3 top = p - float3(c.x, c.y + c.w + 0.02, c.z);
    body = max(body, -(length(top) - 0.03));
    opU(res, body, MAT_CANDLE);
    float wick = sdCapsule(p, float3(c.x, c.y + c.w - 0.01, c.z), float3(c.x, c.y + c.w + 0.012, c.z), 0.0015);
    opU(res, wick, MAT_FIRELOG);
    if (!g_skipFlames)
    {
        float3 f = p - candleFlamePos(i);
        f.y *= (f.y < 0.0) ? 1.6 : 1.0;
        opU(res, sdEllipsoid(f, float3(0.0085, 0.024, 0.0085)), MAT_CFLAME);
    }
}

// ---- Fireplace Masonry (shared between 3D SDF geometry and PBR materials) ---------
// Exact firebox cavity: tapered back/sides and segmental arch top.
float fireboxCavity(float3 q) // q relative to (FP_X, 0, 0)
{
    float zf = saturate((q.z - 0.08) / (FP_D - 0.08));
    float halfX = FB_HW * (0.76 + 0.24 * zf);
    float xr = q.x / FB_HW;
    float yTop = FB_Y + FB_HH - 0.10 + 0.10 * saturate(1.0 - xr * xr);
    return max(max(abs(q.x) - halfX, 0.08 - q.z), max((FB_Y - FB_HH) - q.y, q.y - yTop));
}

struct StoneEval
{
    float carve;      // inward carve depth >= 0 from outer masonry envelope (0 = proudest stone, +0.036 = recessed mortar)
    float stoneMask;  // 0 = deep mortar joint, 1 = solid stone face
    float stoneId;    // unique deterministic hash [0, 1] per stone block
    float kind;       // 0 = wall ashlar/fieldstone, 1 = arch voussoir/keystone, 2 = jamb quoin, 3 = firebox firebrick
    float edgeWear;   // 0..1 chisel/edge wear highlight near stone bevels
    float creviceAO;  // 0..1 gentle occlusion in recessed joints
};

// Rounded distance inward from a stone's 2D rectangular boundary (meters).
float roundedStoneEdge(float dx, float dy, float cornerR)
{
    float d = min(dx, dy);
    if (dx < cornerR && dy < cornerR)
    {
        float2 c = float2(cornerR - dx, cornerR - dy);
        d = cornerR - length(c);
    }
    return d;
}

// Bounded-gradient 2D heightfield rock relief (never self-folds, zero self-shadowing).
float rockRelief2D(float2 surfUv, float seed)
{
    float2 q = surfUv + float2(seed * 19.3, seed * 37.1);
    float macro = noise2(q * 5.2) - 0.5;
    float med   = noise2(q * 13.5 + 7.3) - 0.5;
    float fine  = noise2(q * 31.0 + 17.9) - 0.5;
    return macro * 0.0075 + med * 0.0026 + fine * 0.0008;
}

// Evaluates realistic 3D coursed alpine masonry, radial firebox arch voussoirs + keystone,
// dressed jamb quoins, and refractory firebox firebricks at q = p - (FP_X, 0, 0).
StoneEval evalFireplaceStone(float3 q)
{
    StoneEval r = (StoneEval)0;
    r.stoneMask = 1.0;
    r.stoneId = 0.5;
    r.creviceAO = 1.0;

    static const float MAX_ENV = 0.026;    // outer stone envelope offset past FP_D / FP_HW
    static const float MORTAR_CARVE = 0.037; // deep recessed mortar carved 3.7 cm inside outer envelope

    // -------------------------------------------------------------------------
    // 1. Interior firebox refractory firebrick lining (behind front arch face)
    // -------------------------------------------------------------------------
    float dCav = fireboxCavity(q);
    if (dCav < 0.045 && q.z < FP_D - 0.045 && q.y < FB_Y + FB_HH + 0.02)
    {
        r.kind = 3.0;
        float uBrick = (q.z < 0.14) ? q.x : (sign(q.x) * (FB_HW + (q.z - 0.08)));
        float row = floor(q.y / 0.068);
        float stagger = fmod(abs(row), 2.0) * 0.5;
        float col = floor(uBrick / 0.21 + stagger);
        float fx = frac(uBrick / 0.21 + stagger);
        float fy = frac(q.y / 0.068);

        float dx = min(fx, 1.0 - fx) * 0.21;
        float dy = min(fy, 1.0 - fy) * 0.068;
        float edge = roundedStoneEdge(dx, dy, 0.006);

        r.stoneId = hash21(float2(col, row) + 41.7);
        r.stoneMask = smoothstep(0.0030, 0.0075, edge);
        float brickRelief = (noise2(float2(uBrick, q.y) * 40.0 + r.stoneId * 17.0) - 0.5) * 0.0014;
        float perBrick = (0.5 - r.stoneId) * 0.0018;
        // Strictly >= 0 carve inward from firebox cavity wall
        r.carve = max(0.0, 0.0055 * (1.0 - r.stoneMask) + (0.0018 + perBrick - brickRelief) * r.stoneMask);
        r.edgeWear = smoothstep(0.004, 0.014, edge) * (1.0 - smoothstep(0.014, 0.028, edge));
        r.creviceAO = lerp(0.76, 1.0, r.stoneMask);
        return r;
    }

    // Continuous C0 perimeter coordinate uWrap: wraps cleanly across both +-FP_HW corners.
    float dzFront = (FP_D + MAX_ENV) - q.z;
    float dxSide = (FP_HW + MAX_ENV) - abs(q.x);
    float sgnX = (q.x >= 0.0) ? 1.0 : -1.0;
    float uWrap = q.x + sgnX * max(dzFront - max(dxSide, 0.0), 0.0);

    // -------------------------------------------------------------------------
    // 2. Radial firebox arch voussoirs & proud keystone (front face)
    // -------------------------------------------------------------------------
    static const float2 ARCH_C = float2(0.0, 0.20);
    static const float ARCH_RIN = 0.765;
    static const float ARCH_ROUT = 0.960;
    static const float ARCH_HALF_ANG = 0.548;

    float2 av = q.xy - ARCH_C;
    float rad = length(av);
    float ang = atan2(av.x, av.y);
    float segAngle = (2.0 * ARCH_HALF_ANG) / 9.0;
    float segF = ang / segAngle + 0.5;
    float segIdx = floor(segF);
    float segFrac = frac(segF);
    bool isKeystone = (abs(segIdx) < 0.5);

    float rOutArch = ARCH_ROUT + (isKeystone ? 0.026 : 0.0);
    float dArchIn  = rad - ARCH_RIN;
    float dArchOut = rOutArch - rad;
    float dArchAng = (ARCH_HALF_ANG - abs(ang)) * rad;
    float archRegion = min(min(dArchIn, dArchOut), dArchAng);

    // Signed distance INSIDE the jamb quoin zone (left & right of firebox below arch)
    float jRowH = 0.148;
    float jYRel = q.y - 0.12;
    float jRow = floor(jYRel / jRowH);
    float jFracY = frac(jYRel / jRowH);
    float jWidth = (fmod(abs(jRow), 2.0) < 0.5) ? 0.215 : 0.165;
    float xFromOpen = abs(q.x) - (FB_HW - 0.006);
    float dJambX = min(xFromOpen, jWidth - xFromOpen);
    float dJambY = min(jYRel, 0.865 - q.y);
    float jambRegion = min(dJambX, dJambY);

    bool onFront = (q.z > FP_D - 0.10);

    // --- 2A. Inside radial arch voussoir zone ---
    if (onFront && archRegion > 0.0)
    {
        r.kind = 1.0;
        r.stoneId = hash11(segIdx * 13.7 + 71.3);

        float dSegSide = min(segFrac, 1.0 - segFrac) * segAngle * rad;
        float dx = min(dSegSide, dArchAng);
        float dy = min(dArchIn, dArchOut);
        float jitter = (noise2(float2(ang * 10.0, rad * 12.0) + r.stoneId * 9.0) - 0.5) * 0.0030;
        float edge = roundedStoneEdge(dx + jitter * saturate(dx * 50.0), dy + jitter * saturate(dy * 50.0), 0.012);

        float mortarHalf = 0.0050;
        float bevelW = 0.022;
        r.stoneMask = smoothstep(mortarHalf, mortarHalf + 0.005, edge);
        float pillow = smoothstep(mortarHalf, mortarHalf + bevelW, edge);

        // Smaller carve = prouder stone! Keystone sits proudest (~0.002m from envelope)
        float stoneCarve = isKeystone ? 0.003 : (0.010 + 0.006 * hash11(segIdx * 5.9 + 3.1));
        float tilt = ((segFrac - 0.5) * (hash11(segIdx * 19.1) - 0.5)) * 0.004;
        float relief = rockRelief2D(q.xy, r.stoneId) * 0.80;

        r.carve = max(0.0, lerp(MORTAR_CARVE, stoneCarve - tilt - relief, pillow));
        r.edgeWear = smoothstep(mortarHalf, mortarHalf + 0.013, edge) * (1.0 - smoothstep(mortarHalf + 0.013, mortarHalf + 0.032, edge));
        r.creviceAO = lerp(0.82, 1.0, smoothstep(0.0, 0.020, edge));
        return r;
    }

    // --- 2B. Inside dressed vertical jamb quoin zone ---
    if (onFront && jambRegion > 0.0)
    {
        r.kind = 2.0;
        r.stoneId = hash21(float2(jRow * 3.7 + 9.0, sgnX * 11.3 + 23.0));

        float dyCell = min(jFracY, 1.0 - jFracY) * jRowH;
        float dx = dJambX;
        float dy = min(dyCell, dJambY);
        float jitter = (noise2(q.xy * 11.0 + r.stoneId * 17.0) - 0.5) * 0.0032;
        float edge = roundedStoneEdge(dx + jitter * saturate(dx * 50.0), dy + jitter * saturate(dy * 50.0), 0.014);

        float mortarHalf = 0.0050;
        float bevelW = 0.022;
        r.stoneMask = smoothstep(mortarHalf, mortarHalf + 0.005, edge);
        float pillow = smoothstep(mortarHalf, mortarHalf + bevelW, edge);

        float stoneCarve = 0.010 + 0.008 * hash11(r.stoneId * 17.3 + 2.0);
        float tilt = ((jFracY - 0.5) * (hash11(r.stoneId * 31.1) - 0.5)) * 0.004;
        float relief = rockRelief2D(q.xy, r.stoneId) * 0.85;

        r.carve = max(0.0, lerp(MORTAR_CARVE, stoneCarve - tilt - relief, pillow));
        r.edgeWear = smoothstep(mortarHalf, mortarHalf + 0.013, edge) * (1.0 - smoothstep(mortarHalf + 0.013, mortarHalf + 0.032, edge));
        r.creviceAO = lerp(0.82, 1.0, smoothstep(0.0, 0.020, edge));
        return r;
    }

    // -------------------------------------------------------------------------
    // 3. Main coursed alpine split-face masonry wrapping seamlessly around 3D corners
    // -------------------------------------------------------------------------
    float yW = q.y * 6.85 + 0.20 * sin(q.y * 4.7 + 0.6) + 0.10 * sin(q.y * 11.1 + 2.3)
             + 0.045 * (noise2(float2(uWrap * 1.4, q.y * 1.9)) - 0.5);
    float rowIdx = floor(yW);
    float rowFrac = frac(yW);

    float stagger = hash11(rowIdx * 17.31 + 3.7) * 3.5;
    float uBase = uWrap * 3.15 + stagger;
    float uW = uBase + 0.20 * sin(uBase * 1.37 + rowIdx * 2.9)
                     + 0.09 * sin(uBase * 2.83 + rowIdx * 5.1);
    float colIdx = floor(uW);
    float colFrac = frac(uW);

    float cellSeed = hash21(float2(colIdx, rowIdx) + 19.3);
    bool doSplit = (cellSeed > 0.68);
    float subRow = (doSplit && rowFrac > 0.5) ? 1.0 : 0.0;
    float localRowFrac = doSplit ? frac(rowFrac * 2.0) : rowFrac;
    float localRowScale = doSplit ? 0.5 : 1.0;

    r.kind = 0.0;
    r.stoneId = hash21(float2(colIdx * 1.17 + subRow * 37.3, rowIdx * 2.41 + subRow * 11.7));

    float distX = min(colFrac, 1.0 - colFrac) * 0.315;
    float distY = min(localRowFrac, 1.0 - localRowFrac) * (0.146 * localRowScale);

    float jX = (noise2(float2(uWrap * 7.5, q.y * 11.0) + r.stoneId * 13.0) - 0.5) * 0.0055;
    float jY = (noise2(float2(uWrap * 11.0, q.y * 7.5) + r.stoneId * 27.0) - 0.5) * 0.0050;
    distX += jX;
    distY += jY;

    float cornerR = doSplit ? 0.012 : 0.018;
    float edge = roundedStoneEdge(distX, distY, cornerR);

    if (onFront)
    {
        float distOutsideSpecial = min(-archRegion, -jambRegion);
        edge = min(edge, distOutsideSpecial);
    }

    float mortarHalf = 0.0050;
    float bevelW = doSplit ? 0.016 : 0.023;
    r.stoneMask = smoothstep(mortarHalf, mortarHalf + 0.005, edge);
    float pillow = smoothstep(mortarHalf, mortarHalf + bevelW, edge);

    float hDepth = hash11(r.stoneId * 23.7 + 1.3);
    float hTiltU = hash11(r.stoneId * 41.3 + 5.1) - 0.5;
    float hTiltV = hash11(r.stoneId * 59.9 + 8.7) - 0.5;
    float stoneCarve = 0.007 + 0.015 * hDepth; // proud stones sit ~0.7..2.2 cm inside outer envelope, mortar at 3.7 cm
    float tilt = ((colFrac - 0.5) * hTiltU * 0.007 + (localRowFrac - 0.5) * hTiltV * 0.005);
    float relief = rockRelief2D(float2(uWrap, q.y), r.stoneId);

    r.carve = max(0.0, lerp(MORTAR_CARVE, stoneCarve - tilt - relief, pillow));
    r.edgeWear = smoothstep(mortarHalf, mortarHalf + 0.013, edge)
               * (1.0 - smoothstep(mortarHalf + 0.013, mortarHalf + 0.034, edge));
    r.creviceAO = lerp(0.80, 1.0, smoothstep(0.0, 0.022, edge));
    return r;
}

void mapFireplace(float3 p, inout float2 res)
{
    float3 q = p - float3(FP_X, 0.0, 0.0);

    // Outer bounding envelope of the stone chimney breast (strictly contains all proud stones!)
    // Because st.carve >= 0 everywhere, dEnv is a mathematically guaranteed lower bound -> ZERO ray overshoot!
    static const float ENV_PAD = 0.026;
    float dEnv = sdBox(
        q - float3(0.0, ROOM_H * 0.5, (FP_D + ENV_PAD) * 0.5 - 0.05),
        float3(FP_HW + ENV_PAD, ROOM_H * 0.5, (FP_D + ENV_PAD) * 0.5 + 0.05)
    );
    float dCav = fireboxCavity(q);
    float dShell = max(dEnv, -dCav);

    if (dShell < 0.055)
    {
        StoneEval st = evalFireplaceStone(q);
        if (st.kind > 2.5)
        {
            dShell = (dShell + st.carve) * 0.65;
        }
        else
        {
            float dRock = (dEnv + st.carve) * 0.42;
            dShell = max(dRock, -dCav);
        }
    }
    opU(res, dShell, MAT_STONE);

    // hearth slab and mantel shelf
    opU(res, sdRoundBox(q - float3(0.0, 0.06, FP_D + 0.20), float3(FP_HW + 0.20, 0.06, 0.32), 0.012), MAT_HEARTH);
    float dMantel = sdRoundBox(q - float3(0.0, MANTEL_TOP - 0.05, FP_D * 0.5 + 0.08), float3(FP_HW + 0.22, 0.05, FP_D * 0.5 + 0.10), 0.008);
    opU(res, dMantel, MAT_MANTEL);

    float bFire = sdBox(q - float3(0.0, 0.48, 0.32), float3(0.40, 0.36, 0.24));
    if (bFire < res.x) mapFire(p, res);

    float bGarland = sdBox(q - float3(0.0, MANTEL_TOP - 0.09, GARLAND_Z), float3(GARLAND_LEN * 0.5 + 0.03, 0.13, 0.09));
    if (bGarland < res.x) mapGarland(p, res);

    float bStock = sdBox(float3(abs(q.x) - 0.60, q.y - 1.12, q.z - 0.765), float3(0.20, 0.26, 0.06));
    if (bStock < res.x)
    {
        mapStocking(p, float3(FP_X - 0.60, 1.355, 0.765), -1.0, 0.0, res);
        mapStocking(p, float3(FP_X + 0.60, 1.355, 0.765), 1.0, 1.0, res);
    }

    float bWreath = sdBox(q - float3(0.0, 2.04, FP_D + 0.072), float3(0.31, 0.35, 0.10));
    if (bWreath < res.x) mapWreath(p, res);

    float bCandles = sdBox(p - float3(2.16, MANTEL_TOP + 0.16, 0.36), float3(0.71, 0.16, 0.12));
    if (bCandles < res.x)
    {
        mapCandle(p, 0, res);
        mapCandle(p, 1, res);
        mapCandle(p, 2, res);
    }
}
