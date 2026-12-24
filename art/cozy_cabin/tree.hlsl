// Sculpted 3D branching spruce/fir Christmas tree with delicate mini fairy lights,
// blown-glass ornaments, draped antique-gold bead garland, faceted 3D brass star, skirt and gifts.

static const float TREE_WHORLS = 17.0;
static const float TREE_DROOP  = 0.15;
static const float TREE_SPAN   = TREE_H - TREE_Y0;
static const float TREE_BULB_R = 0.0092; // realistic miniature warm fairy light radius

// Outer silhouette radius of the spruce at height y (used by foliage, bulbs, ornaments & garland)
float treeRadiusAt(float y)
{
    float u = saturate((y - TREE_Y0) / TREE_SPAN);
    // Natural slightly-full lower skirt tapering gracefully into a pointed crown
    float profile = pow(1.0 - u, 0.92) * (1.0 + 0.09 * sin(u * PI));
    return TREE_R * profile + 0.030;
}

// Branch count around whorl index w
float whorlBranchCount(float w)
{
    float u = saturate((w + 0.5) / TREE_WHORLS);
    return round(lerp(12.0, 5.0, u));
}

// Evaluates a single 3D fir bough (woody spine + feathered V-angled herringbone fronds + spiky 3D needle tufts).
void evalSingleBough(float3 q, float w, float branchIdx, float nBranches,
                     inout float dNeedle, inout float dWood, inout float bestTip)
{
    float uW = saturate((w + 0.35) / TREE_WHORLS);
    float bSeed  = hash21(float2(w * 3.17 + 1.3, branchIdx * 7.41 + 5.9));
    float bSeed2 = hash21(float2(w * 11.3 + 4.7, branchIdx * 2.93 + 9.1));
    float bSeed3 = hash21(float2(w * 5.23 + 8.1, branchIdx * 13.7 + 2.3));

    // Golden-angle whorl stagger so branches naturally interlock and fill vertical gaps
    float phiBase = w * 2.399963 + hash11(w * 5.71 + 0.3) * 0.48;
    float angB = phiBase + (branchIdx + 0.34 * (bSeed - 0.5)) / nBranches * TAU;

    // Attachment height on trunk and organic per-branch length variation (wild forest fir feel)
    float yBase = TREE_Y0 + 0.06 + uW * (TREE_SPAN - 0.10) + (bSeed2 - 0.5) * 0.062;
    float baseLen = treeRadiusAt(yBase) * lerp(0.80, 1.18, bSeed);
    float L = max(baseLen, 0.072);

    // Quick vertical cull before trig/noise
    if (q.y > yBase + 0.22 || q.y < yBase - 0.34 * L - 0.16)
    {
        return;
    }

    float ca = cos(angB);
    float sa = sin(angB);
    float along =  q.x * ca + q.z * sa;
    float side  = -q.x * sa + q.z * ca;

    // Quick local bounding cull
    float maxHalfW = 0.21 * (0.45 + 0.55 * saturate(L / TREE_R)) + 0.04;
    if (along < -0.04 || along > L + 0.08 || abs(side) > maxHalfW)
    {
        return;
    }

    float t = saturate(along / L);

    // Authentic Nordmann fir / alpine spruce bough sweep with natural per-branch pitch variation
    float pitchVar = (bSeed3 - 0.5) * 0.17 * L * t;
    float droopAmt = (0.16 + 0.10 * (1.0 - uW)) * L;
    float ySpine = yBase - droopAmt * t * (1.0 - 0.32 * t) + 0.065 * L * t * t * t + pitchVar;

    // Subtle organic lateral curve per bough
    float bend = (bSeed - 0.5) * 0.065 * L * t * t;
    float sLocal = side - bend;
    float uLocal = q.y - ySpine;

    // 1. Woody branch spine (visible inside shadowy gaps between whorls)
    float woodR = lerp(0.013, 0.0035, t) * (0.65 + 0.35 * (1.0 - uW));
    float dSpine = length(float3(max(0.0, max(-along, along - L * 0.90)), sLocal, uLocal)) - woodR;
    dWood = min(dWood, dSpine);

    // 2. Feathered 3D lateral sub-twigs (sharp herringbone V-sprigs fanning out at ~40 degrees)
    float scaleF = 0.44 + 0.56 * saturate(L / TREE_R);
    float envProfile = pow(saturate(sin(t * PI * 0.88 + 0.14)), 0.68);
    float fanHalfW = (0.036 + 0.148 * envProfile) * scaleF;
    float fanHalfH = lerp(0.046, 0.025, t) * (0.76 + 0.24 * scaleF);

    float absS = abs(sLocal);
    float twigPitch = 0.064 * (0.76 + 0.24 * scaleF);
    float herringbone = (along - absS * 0.92) / twigPitch + bSeed * 5.0;
    float twigPhase = frac(herringbone);
    float twigRidge = 1.0 - abs(twigPhase * 2.0 - 1.0); // 1 along each lateral shoot spine, 0 in deep V-gap

    // Deeply scalloped lateral sprig silhouette (pointed shoots sticking out!)
    float sprigExtend = 1.0 + 0.30 * (twigRidge - 0.48) * smoothstep(0.06, 0.72, t);
    float localW = fanHalfW * sprigExtend;

    // Slight V-cupping upward on outer shoots like real alpine fir
    float uCupped = uLocal - 0.014 * (absS / max(localW, 0.02)) * (1.0 - 0.4 * t);

    float dAlong = max(0.025 - along, along - L);
    float localH = max(fanHalfH * (0.56 + 0.44 * twigRidge), 0.008);

    float2 qCross = float2(absS / max(localW, 0.01), uCupped / localH);
    float kCross = (length(qCross) - 1.0) * min(localW, localH);
    float dFrond = max(kCross, dAlong) - 0.004;

    // 3. Crisp directional 3D pine-needle spray carving (strictly inward >= 0 -> zero overshoot!)
    if (dFrond < 0.050)
    {
        // High-frequency anisotropic needle clusters aligned radially along each lateral twig
        float3 nA = float3(herringbone * 2.6, absS * 62.0, uCupped * 72.0) + bSeed * 23.0;
        float3 nB = float3(along * 95.0, sLocal * 85.0, uCupped * 110.0) + bSeed2 * 41.0;
        float spray = noise3(nA) * 0.55 + noise3(nB) * 0.45;
        // Deep crisp gaps between lateral twigs + spiky needle tufts
        float valleyCut = (1.0 - twigRidge) * 0.012 * smoothstep(0.15, 0.85, absS / max(localW, 0.02));
        float carve = (1.0 - spray) * 0.026 + valleyCut;
        dFrond += carve;
    }

    if (dFrond < dNeedle)
    {
        dNeedle = dFrond;
        bestTip = saturate(max(t, absS / max(localW, 0.02)));
    }
}

// Evaluates the full sculpted 3D spruce tree (foliage + inner woody branches)
void evalTreeFoliage(float3 p, out float dNeedle, out float dWood, out float tipFactor)
{
    float3 q = p - TREE_P;
    dNeedle = 1e3;
    dWood = 1e3;
    tipFactor = 0.5;

    // Tapered central woody trunk running all the way up inside the tree
    float uH = saturate(q.y / TREE_H);
    float trunkR = lerp(0.055, 0.010, uH);
    dWood = max(length(q.xz) - trunkR, max(-q.y, q.y - (TREE_H + 0.04)));

    float rxz = length(q.xz);
    float outerBound = treeRadiusAt(q.y) + 0.18;
    float dConeEnv = max(rxz - outerBound, max(TREE_Y0 - 0.15 - q.y, q.y - (TREE_H + 0.06)));
    if (dConeEnv > 0.06)
    {
        dNeedle = dConeEnv;
        return;
    }

    float uExact = (q.y - (TREE_Y0 + 0.06)) / (TREE_SPAN - 0.10);
    float wCenter = floor(uExact * TREE_WHORLS);
    float ang = atan2(q.z, q.x);

    [loop] for (int dw = -1; dw <= 2; ++dw)
    {
        float w = wCenter + float(dw);
        if (w < 0.0 || w >= TREE_WHORLS) continue;

        float nB = whorlBranchCount(w);
        float phiBase = w * 2.399963 + hash11(w * 5.71 + 0.3) * 0.48;
        float relAng = ang - phiBase;
        float bF = relAng / TAU * nB;
        float b0 = floor(bF);

        [unroll] for (int db = 0; db <= 1; ++db)
        {
            float bi = b0 + float(db);
            bi = bi - floor(bi / nB) * nB;
            evalSingleBough(q, w, bi, nB, dNeedle, dWood, tipFactor);
        }
    }

    // Lush pointed crown spire right beneath the star topper
    if (q.y > TREE_H - 0.34 && q.y < TREE_H + 0.08 && rxz < 0.24)
    {
        float ct = saturate((q.y - (TREE_H - 0.34)) / 0.38);
        float cR = lerp(0.16, 0.015, ct);
        float crownSprigs = 1.0 + 0.22 * sin(ang * 5.0 + ct * 11.0);
        float dCrown = length(q.xz) - cR * crownSprigs;
        dCrown = max(dCrown, max((TREE_H - 0.34) - q.y, q.y - (TREE_H + 0.04)));
        float cCarve = (1.0 - noise3(q * 48.0 + 7.1)) * 0.018;
        dCrown += cCarve;
        if (dCrown < dNeedle)
        {
            dNeedle = dCrown;
            tipFactor = saturate(0.55 + 0.45 * ct);
        }
    }

    // Conservative Lipschitz safety factor -> zero ray overshoot, zero self-shadowing artifacts
    dNeedle *= 0.44;
}

// ---- Miniature Fairy Lights -------------------------------------------------------
int bulbCols(int row)
{
    float u = (float(row) + 0.5) / float(BULB_ROWS);
    return int(round(5.0 + 13.0 * (1.0 - u)));
}

float3 treeBulbPos(int row, int col)
{
    float j1 = hash11(float(row) * 13.1 + float(col) * 1.7) - 0.5;
    float j2 = hash11(float(row) * 7.73 + float(col) * 11.3);
    float u = (float(row) + 0.5 + 0.30 * j1) / float(BULB_ROWS);
    float y = TREE_Y0 + 0.09 + u * (TREE_SPAN - 0.16);
    int cols = bulbCols(row);
    float a = (float(col) + 0.5 * float(row & 1) + 0.24 * j1) / float(cols) * TAU + float(row) * 0.9;
    // Varying depth: some mini lights nestle deep inside the boughs for glowing interior depth,
    // while others sparkle right near the outer tips!
    float R = treeRadiusAt(y) * lerp(0.76, 0.95, j2);
    return TREE_P + float3(cos(a) * R, y - 0.022, sin(a) * R);
}

float bulbBrightness(int row, int col)
{
    return 0.65 + 0.18 * floor(hash11(float(row) * 3.3 + float(col) * 7.9) * 4.0);
}

// ---- Blown-Glass Ornaments --------------------------------------------------------
int ornCols(int row)
{
    float u = (float(row) + 0.5) / float(ORN_ROWS);
    return int(round(3.0 + 8.0 * (1.0 - u)));
}

float4 ornament(int row, int col) // xyz center, w radius
{
    float h = hash11(float(row) * 5.7 + float(col) * 2.9);
    float u = (float(row) + 0.52 + 0.26 * (h - 0.5)) / float(ORN_ROWS);
    float y = TREE_Y0 + 0.10 + u * (TREE_SPAN - 0.28);
    int cols = ornCols(row);
    float a = (float(col) + 0.5 * float(row & 1) + 0.3) / float(cols) * TAU + float(row) * 2.1;
    // Hung cleanly proud beneath the outer bough tips so reflections shine crisply
    float R = treeRadiusAt(y) * 1.00 + 0.012;
    float radius = lerp(0.036, 0.052, hash11(h * 91.0)) * (1.0 - 0.30 * u);
    return float4(TREE_P + float3(cos(a) * R, y - radius - 0.014, sin(a) * R), radius);
}

// nearest bulb / ornament ring and slot for point p
void treeSlot(float3 p, int rows, bool isBulb, out int row, out int col)
{
    float3 q = p - TREE_P;
    float y0 = isBulb ? (TREE_Y0 + 0.09) : (TREE_Y0 + 0.10);
    float span = isBulb ? (TREE_SPAN - 0.16) : (TREE_SPAN - 0.28);
    float u = (q.y - y0) / span;
    row = clamp(int(floor(u * float(rows))), 0, rows - 1);
    int cols = isBulb ? bulbCols(row) : ornCols(row);
    float a = atan2(q.z, q.x) - float(row) * (isBulb ? 0.9 : 2.1);
    float shift = isBulb ? 0.5 * float(row & 1) : 0.5 * float(row & 1) + 0.3;
    float c = round(a / TAU * float(cols) - shift);
    col = int(c - floor(c / float(cols)) * float(cols));
}

// ---- Draped Antique-Gold Bead Garland ---------------------------------------------
float mapTreeGoldGarland(float3 q)
{
    static const float TURNS = 5.0;
    float y0 = TREE_Y0 + 0.18;
    float y1 = TREE_H - 0.24;
    if (q.y < y0 - 0.12 || q.y > y1 + 0.10) return 1e3;

    float ang = atan2(q.z, q.x);
    float uApprox = saturate((q.y - y0) / (y1 - y0));
    float turnBase = floor(uApprox * TURNS - ang / TAU + 0.5);

    float dBest = 1e3;
    [unroll] for (int dt = -1; dt <= 1; ++dt)
    {
        float kTurn = turnBase + float(dt);
        float theta = kTurn * TAU + ang;
        float s = theta / (TURNS * TAU);
        if (s < 0.0 || s > 1.0) continue;

        float swag = -0.055 * sin(PI * frac(theta / (TAU / 7.0)));
        float yGar = lerp(y0, y1, s) + swag * (1.0 - 0.45 * s);
        float rGar = treeRadiusAt(yGar) * 0.99 + 0.008;

        float2 dPlane = float2(length(q.xz) - rGar, q.y - yGar);
        float dCord = length(dPlane);
        if (dCord < 0.05)
        {
            float arcLen = theta * max(rGar, 0.10);
            float beadStep = 0.015;
            float beadOff = (frac(arcLen / beadStep) - 0.5) * beadStep;
            float dBead = length(float3(dPlane, beadOff)) - 0.0052;
            dBest = min(dBest, dBead);
        }
        else
        {
            dBest = min(dBest, dCord - 0.006);
        }
    }
    return dBest * 0.80;
}

// ---- Faceted 3D Heirloom Brass/Gold Star Topper -----------------------------------
float sdStar5(float2 p, float r, float rf)
{
    const float2 k1 = float2(0.809016994375, -0.587785252292);
    const float2 k2 = float2(-k1.x, k1.y);
    p.x = abs(p.x);
    p -= 2.0 * max(dot(k1, p), 0.0) * k1;
    p -= 2.0 * max(dot(k2, p), 0.0) * k2;
    p.x = abs(p.x);
    p.y -= r;
    float2 ba = rf * float2(-k1.y, k1.x) - float2(0, 1);
    float h = clamp(dot(p, ba) / dot(ba, ba), 0.0, r);
    return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}

static const float3 STAR_POS = TREE_P + float3(0.0, TREE_H + 0.135, 0.0);

float starSdf(float3 p)
{
    float3 q = p - STAR_POS;
    float yaw = atan2(CAM_POS.x - TREE_P.x, CAM_POS.z - TREE_P.z);
    q.xz = rot2(q.xz, yaw);

    // Primary sculpted 5-point star + smaller secondary brass rays rotated 36 degrees
    float d2 = sdStar5(q.xy, 0.135, 0.40);
    float2 qRot = rot2(q.xy, PI / 5.0);
    float dInner = sdStar5(qRot, 0.068, 0.44);
    float dCombined = min(d2, dInner);

    // Crisp faceted 3D pyramid bevel rising sharply to central arm ridges
    float crest = 0.004 + 0.032 * saturate(-dCombined * 12.0);
    float2 w = float2(dCombined, abs(q.z) - crest);
    float dStar = (length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - 0.0020) * 0.70;

    float dMount = sdCapsule(p, STAR_POS - float3(0, 0.165, 0), STAR_POS - float3(0, 0.055, 0), 0.010);
    return min(dStar, dMount);
}

// ---- Gifts ------------------------------------------------------------------------------
void mapGifts(float3 p, inout float2 res)
{
    [loop] for (int i = 0; i < 8; ++i)
    {
        float4 gp = GIFT_POS[i];
        float4 gs = GIFT_SIZE[i];
        float3 q = p - float3(gp.x, gp.y + gs.y, gp.z);
        q.xz = rot2(q.xz, gp.w);
        float bound = sdBox(q, gs.xyz + float3(0.01, 0.07, 0.01));
        if (bound > res.x) continue;

        opU(res, sdRoundBox(q, gs.xyz, 0.008), MAT_GIFT + 0.01 * float(i));
        float band = min(abs(q.x), abs(q.z)) - 0.022;
        float ribbon = max(sdRoundBox(q, gs.xyz + 0.003, 0.010), band);
        float3 b = q - float3(0.0, gs.y + 0.024, 0.0);
        float loopA = sdTorusZ(float3(abs(b.x) - 0.032, b.y, b.z), 0.028, 0.007);
        float loopB = sdTorusZ(float3(abs(b.z) - 0.030, b.y, b.x), 0.026, 0.007);
        float knot = length(b + float3(0.0, 0.014, 0.0)) - 0.016;
        float bow = min(min(loopA, loopB), knot);
        bow = max(bow, -(b.y + 0.022));
        opU(res, min(ribbon, bow), MAT_GIFT + 0.01 * float(i + 20));
    }
}

// ---- Tree ---------------------------------------------------------------------------------
void mapTree(float3 p, inout float2 res)
{
    float3 q = p - TREE_P;

    float bTree = sdBox(q - float3(0.0, (TREE_H + 0.32) * 0.5, 0.0), float3(TREE_R + 0.22, (TREE_H + 0.32) * 0.5, TREE_R + 0.22));
    if (bTree < res.x)
    {
        float dNeedle, dWood, tipFactor;
        evalTreeFoliage(p, dNeedle, dWood, tipFactor);
        opU(res, dNeedle, MAT_NEEDLES);
        opU(res, dWood, MAT_TRUNK);

        // Draped antique-gold bead garland
        opU(res, mapTreeGoldGarland(q), MAT_ORNAMENT + 0.04);

        // Delicate miniature warm fairy lights
        int row, col;
        treeSlot(p, BULB_ROWS, true, row, col);
        float3 bp = treeBulbPos(row, col);
        float bucket = floor(hash11(float(row) * 3.3 + float(col) * 7.9) * 4.0);
        opU(res, length(p - bp) - TREE_BULB_R, MAT_BULB + 0.01 * bucket);

        // Blown-glass ornaments with metallic gold collar & hanger hook
        treeSlot(p, ORN_ROWS, false, row, col);
        float4 orn = ornament(row, col);
        float cap = sdCylinder(p - orn.xyz - float3(0.0, orn.w + 0.005, 0.0), 0.008, 0.0095);
        float hook = sdTorusZ(p - orn.xyz - float3(0.0, orn.w + 0.018, 0.0), 0.007, 0.0018);
        float pal = floor(hash11(float(row) * 17.3 + float(col) * 4.1) * 4.0);
        opU(res, length(p - orn.xyz) - orn.w, MAT_ORNAMENT + 0.01 * pal);
        opU(res, min(cap, hook), MAT_ORNAMENT + 0.04);

        float bStar = length(p - STAR_POS) - 0.22;
        if (bStar < res.x) opU(res, starSdf(p), MAT_STAR);
    }

    // velvet tree skirt with a fur trim
    float ang = atan2(q.z, q.x);
    float rxz = length(q.xz);
    float skirtR = 0.72 + 0.035 * sin(ang * 9.0) + 0.015 * sin(ang * 23.0 + 1.0);
    float bSkirt = sdBox(q - float3(0.0, 0.05, 0.0), float3(0.82, 0.06, 0.82));
    if (bSkirt < res.x)
    {
        float2 w = float2(rxz - skirtR, abs(q.y - 0.018 - 0.01 * sin(ang * 9.0 + rxz * 6.0)) - 0.014);
        float skirt = length(max(w, 0.0)) + min(max(w.x, w.y), 0.0);
        opU(res, skirt * 0.8, MAT_VELVET);
        float trim = length(float2(rxz - skirtR, q.y - 0.03)) - 0.032 + 0.006 * (noise3(p * 50.0) - 0.5);
        opU(res, trim * 0.8, MAT_FUR);
    }

    float bGifts = sdBox(p - float3(-2.16, 0.28, 1.83), float3(0.86, 0.30, 0.76));
    if (bGifts < res.x) mapGifts(p, res);
}
