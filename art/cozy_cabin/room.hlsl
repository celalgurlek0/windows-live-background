// Room shell: sculpted 3D hand-hewn log walls with cathedral grain, knots, drying checks,
// visible hand-troweled lime chinking, floor, ceiling beams, window, rug and firewood basket.

struct LogEval
{
    float carve;      // strictly >= 0 inward carve from outer log cylinder envelope (zero ray overshoot)
    float latewood;   // 0..1 asymmetric annual growth-ring latewood density
    float knotMask;   // 0..1 dark resinous wood knot core
    float knotRim;    // 0..1 warm compressed wood collar around knot
    float checkMask;  // 0..1 deep longitudinal drying split/check
    float fiber;      // 0..1 longitudinal wood fiber variation
    float hewnMask;   // 0..1 hand-hewn drawknife facet highlight
    float logVar;     // 0..1 per-log natural species/age color variation
    float theta;      // angle around log circumference (-PI..PI; +y up, +s into room)
    float along;      // coordinate along log length
};

// Evaluates realistic hand-peeled alpine pine/cedar log relief & anatomical wood features.
// Shared between 3D SDF geometry (logWall) and PBR material (getSurface).
LogEval evalLogSurface(float s, float y, float along, float yOffset, float wallId, out float kOut, out float ycOut, out float rOuterOut)
{
    LogEval r = (LogEval)0;

    float k = floor((y - yOffset) / LOG_SP);
    float yc = yOffset + (k + 0.5) * LOG_SP;
    float logSeed  = hash11(k * 7.13 + wallId * 31.7 + 1.9);
    float logSeed2 = hash11(k * 13.37 + wallId * 19.3 + 4.1);
    float logSeed3 = hash11(k * 23.11 + wallId * 11.7 + 7.3);

    // Subtle natural trunk taper (alternating butt/tip direction per course like real log cabins)
    float taperDir = (logSeed2 > 0.5) ? 1.0 : -1.0;
    float taper = 0.0045 * clamp(along, -3.5, 3.5) * taperDir;
    float bow = 0.0040 * sin(along * 1.15 + k * 2.3 + wallId * 4.1)
              + 0.0022 * sin(along * 3.35 + k * 5.7);

    // Calibrated log radius (~13.2..14.4 cm) leaves clean ~2.5..3.5 cm hand-troweled chinking bands visible!
    float rBase = LOG_R * (0.865 + 0.068 * logSeed) + taper + bow;
    float rOuter = rBase + 0.011;

    float theta = atan2(y - yc, max(s + 0.055, -0.02));

    // ---- 1. Natural oval wood knots with growth rings flowing organically around them ----
    float knotSpan = 0.96;
    float kAlongShift = along + logSeed * 5.3;
    float kCell = floor(kAlongShift / knotSpan);
    float kHash  = hash21(float2(kCell * 3.7 + k * 11.3, wallId * 19.1 + 2.7));
    float kHash2 = hash21(float2(kCell * 9.1 + k * 5.3, wallId * 7.7 + 8.3));

    float knotCore = 0.0;
    float knotRim  = 0.0;
    float knotCrack = 0.0;
    float ringWarp = 0.0;

    if (kHash > 0.34) // ~66% of ~1m spans have a natural visible knot on the room-facing side
    {
        float kCenterAlong = (kCell + 0.22 + 0.56 * kHash2) * knotSpan - logSeed * 5.3;
        float kCenterTheta = (hash21(float2(kCell * 17.3, k * 23.1 + wallId)) - 0.5) * 1.18;
        float knotR = lerp(0.026, 0.048, hash11(kHash * 43.1));

        // Elliptical knot elongated along the log grain
        float dA = (along - kCenterAlong) * 0.68;
        float dT = (theta - kCenterTheta) * LOG_R * 1.12;
        float dk = length(float2(dA, dT));

        knotCore = smoothstep(knotR, knotR * 0.32, dk);
        knotRim  = smoothstep(knotR * 1.70, knotR * 0.78, dk) * (1.0 - knotCore);
        // Tiny star/split check inside the dry knot heart
        knotCrack = knotCore * smoothstep(0.005, 0.0, abs(dT + 0.15 * dA)) * smoothstep(knotR * 0.7, 0.0, dk);

        // Deflect surrounding annual growth rings smoothly around the knot!
        float pushSign = (dT >= 0.0) ? 1.0 : -1.0;
        ringWarp = pushSign * 0.58 * exp(-(dk * dk) / max(knotR * knotR * 5.0, 1e-4));
    }

    // ---- 2. Sweeping cathedral annual growth rings (earlywood vs dense dark latewood) ----
    float grainWave = 0.78 * (fbm2(float2(along * 0.55 + logSeed * 13.0, theta * 1.25 + logSeed2 * 7.0)) - 0.5)
                    + 0.24 * sin(along * 1.45 + logSeed3 * 11.0);
    float ringFreq = 7.2 + 4.2 * logSeed3;
    float ringCoord = (theta * 1.30 + ringWarp + grainWave) * ringFreq + logSeed * 19.0;
    float rf = frac(ringCoord);
    // Authentic asymmetric profile: wider golden earlywood and crisp darker latewood ridges
    float latewood = smoothstep(0.54, 0.80, rf) * (1.0 - smoothstep(0.84, 1.0, rf));

    // ---- 3. Deep 3D longitudinal drying checks (seasoned cabin log splits) ----
    float checkTheta1 = (logSeed3 - 0.5) * 0.92 + 0.13 * (noise2(float2(along * 0.90 + logSeed * 17.0, k * 3.1)) - 0.5);
    float checkEnv1 = smoothstep(0.28, 0.64, noise2(float2(along * 0.45 + logSeed * 29.0, k * 7.3 + wallId * 5.0)));
    float checkW1 = (0.010 + 0.015 * checkEnv1) / LOG_R; // ~2 to 5 mm wide physical fissure
    float check1 = checkEnv1 * smoothstep(checkW1, 0.0, abs(theta - checkTheta1));

    // Secondary finer hairline check on ~65% of logs
    float checkTheta2 = (logSeed2 - 0.5) * 1.15 - 0.10 * (noise2(float2(along * 1.20 + logSeed2 * 23.0, k * 5.7)) - 0.5);
    float checkEnv2 = step(0.35, logSeed) * smoothstep(0.42, 0.76, noise2(float2(along * 0.68 + logSeed3 * 31.0, k * 11.1)));
    float checkW2 = (0.006 + 0.008 * checkEnv2) / LOG_R;
    float check2 = checkEnv2 * smoothstep(checkW2, 0.0, abs(theta - checkTheta2)) * 0.78;

    float checkMask = saturate(max(max(check1, check2), knotCrack));

    // ---- 4. Hand-peeled drawknife scallops & longitudinal wood-fiber 3D relief (strictly >= 0!) ----
    float hewnN = fbm2(float2(along * 2.6 + logSeed * 9.7, theta * 3.4 + logSeed2 * 5.3));
    float hewn = (1.0 - hewnN) * 0.0072; // gentle hand-hewn flats & shallow drawknife scoops
    float fiberN = noise2(float2(along * 5.8 + logSeed * 15.1, (theta + ringWarp * 0.35) * 28.0 + logSeed3 * 9.0));
    float fiberGroove = (1.0 - fiberN) * 0.0022;
    float ringCarve = (1.0 - latewood) * 0.0014;
    float checkCarve = checkMask * 0.0088;
    float knotCarve = knotCore * 0.0032 - knotRim * 0.0014;

    r.carve = max(0.0, hewn + fiberGroove + ringCarve + checkCarve + knotCarve);
    r.latewood = latewood;
    r.knotMask = knotCore;
    r.knotRim = knotRim;
    r.checkMask = checkMask;
    r.fiber = fiberN;
    r.hewnMask = hewnN;
    r.logVar = logSeed;
    r.theta = theta;
    r.along = along;

    kOut = k;
    ycOut = yc;
    rOuterOut = rOuter;
    return r;
}

// Horizontal hand-hewn logs with visible hand-troweled lime chinking between courses.
// s: distance into the room from the wall plane, y: height, along: position along the wall.
float2 logWall(float s, float y, float along, float yOffset, float wallId)
{
    // Cheap outer bounding cylinder test first so rays far from the wall skip heavy wood noise (3-4x faster!).
    float k = floor((y - yOffset) / LOG_SP);
    float yc = yOffset + (k + 0.5) * LOG_SP;
    float logSeed  = hash11(k * 7.13 + wallId * 31.7 + 1.9);
    float logSeed2 = hash11(k * 13.37 + wallId * 19.3 + 4.1);
    float taperDir = (logSeed2 > 0.5) ? 1.0 : -1.0;
    float taper = 0.0045 * clamp(along, -3.5, 3.5) * taperDir;
    float bow = 0.0040 * sin(along * 1.15 + k * 2.3 + wallId * 4.1)
              + 0.0022 * sin(along * 3.35 + k * 5.7);
    float rOuter = LOG_R * (0.865 + 0.068 * logSeed) + taper + bow + 0.011;

    float dCylOuter = length(float2(y - yc, s + 0.055)) - rOuter;
    float dLog = dCylOuter;
    if (dCylOuter < 0.035)
    {
        float kUnused, ycUnused, rUnused;
        LogEval lv = evalLogSurface(s, y, along, yOffset, wallId, kUnused, ycUnused, rUnused);
        // Strictly inward carving (lv.carve >= 0) with conservative Lipschitz factor -> zero overshoot!
        dLog = (dCylOuter + lv.carve) * 0.56;
    }

    // Hand-troweled chinking mortar recessed ~3-4 cm behind log crowns, clearly visible between courses
    float chinkBase = max(s + 0.008, -WALL_T - s);
    float dChink = chinkBase;
    if (chinkBase < 0.025)
    {
        float trowel = (1.0 - fbm2(float2(along * 4.2 + k * 7.1, y * 15.0))) * 0.0055;
        dChink = (chinkBase + trowel) * 0.76;
    }

    return (dLog < dChink) ? float2(dLog, MAT_LOG + 0.01 * (k + wallId * 12.0))
                           : float2(dChink, MAT_CHINK);
}

void mapWindow(float3 p, inout float2 res)
{
    float3 q = p - float3(WIN_C.x, WIN_C.y, 0.0);
    float2 inner = WIN_H - 0.035;

    // lining boards around the opening
    float dLining = max(max(-sdBox2(q.xy, inner), sdBox2(q.xy, WIN_H + 0.02)), abs(q.z + 0.135) - 0.165);

    // stepped Craftsman alpine window casing (outer flat casing + subtle inner beaded trim lip)
    float2 outer = WIN_H + 0.135;
    float dCasing = max(max(sdBox2(q.xy, outer), -sdBox2(q.xy, inner)), abs(q.z - 0.062) - 0.062);
    float dInnerBead = max(max(sdBox2(q.xy, inner + 0.028), -sdBox2(q.xy, inner)), abs(q.z - 0.072) - 0.056);
    dCasing = min(dCasing, dInnerBead);
    dCasing = max(dCasing, -(q.y + WIN_H.y));

    // profiled head cornice cap on top of window
    float dHead = sdRoundBox(q - float3(0.0, outer.y + 0.032, 0.080), float3(outer.x + 0.055, 0.032, 0.080), 0.006);
    float dHeadCrown = sdRoundBox(q - float3(0.0, outer.y + 0.068, 0.090), float3(outer.x + 0.078, 0.015, 0.090), 0.005);
    dCasing = min(dCasing, min(dHead, dHeadCrown));

    // stool (inner sill with rounded bullnose) and stepped apron below it
    float dStool = sdRoundBox(q - float3(0.0, -WIN_H.y - 0.025, 0.01), float3(WIN_H.x + 0.185, 0.025, 0.215), 0.008);
    float dApron = sdRoundBox(q - float3(0.0, -WIN_H.y - 0.14, 0.062), float3(WIN_H.x + 0.105, 0.09, 0.062), 0.006);

    // sash and muntins at the glass: two columns, three rows of panes
    float3 g = q - float3(0.0, 0.0, GLASS_Z);
    float2 sashIn = inner - 0.05;
    float dSash = max(max(sdBox2(g.xy, inner + 0.01), -sdBox2(g.xy, sashIn)), abs(g.z) - 0.028);
    float rowH = sashIn.y * 2.0 / 3.0;
    float dBars = min(abs(g.x) - 0.014, abs(abs(g.y) - rowH * 0.5) - 0.013);
    dBars = max(max(dBars, sdBox2(g.xy, sashIn + 0.01)), abs(g.z) - 0.020);

    float dFrame = min(min(dLining, dCasing), min(min(dStool, dApron), min(dSash, dBars)));
    opU(res, dFrame, MAT_FRAME);

    // small antique brass sash latch on the center muntin bar (catches warm candle glints)
    float dLatch = sdRoundBox(g - float3(0.0, -rowH * 0.5, 0.028), float3(0.024, 0.009, 0.010), 0.003);
    opU(res, dLatch, MAT_ORNAMENT + 0.04);

    // sculpted wind-drifted snowbank piled against the bottom outer glass (deeper at corners)
    float3 sq = q - float3(0.0, -WIN_H.y + 0.012, -0.285);
    float cornerRise = 0.048 * pow(saturate(abs(sq.x) / max(WIN_H.x, 0.1)), 2.2);
    float driftWave = 0.018 * (fbm2(float2(sq.x * 4.5 + 1.3, sq.z * 6.0)) - 0.5)
                    + 0.006 * sin(sq.x * 19.0 + 0.7);
    float snowH = 0.052 + cornerRise + driftWave;
    float dSnow = sdEllipsoid(sq - float3(0.0, cornerRise * 0.35, 0.0), float3(WIN_H.x + 0.05, snowH, 0.088));
    opU(res, dSnow * 0.85, MAT_SILLSNOW);

    // organic clustered 3D icicles hanging outside the top window lintel (longer near corners, clear sky center)
    float topY = WIN_H.y - 0.072;
    if (q.y > topY - 0.22 && q.y < topY + 0.04 && abs(q.x) < sashIn.x && abs(q.z + 0.265) < 0.048)
    {
        float icPitch = 0.068;
        float icCell = floor(q.x / icPitch);
        float icRnd1 = hash11(icCell * 7.31 + 3.1);
        float icRnd2 = hash11(icCell * 13.7 + 9.7);
        float cornerBias = pow(saturate(abs(q.x) / max(sashIn.x, 0.1)), 1.35);
        // Natural sparse clusters concentrated more near the upper corners, leaving center vista open
        if (icRnd1 > lerp(0.58, 0.22, cornerBias))
        {
            float icX = (icCell + 0.22 + 0.56 * icRnd2) * icPitch;
            float icLen = lerp(0.032, 0.155, icRnd1 * icRnd1) * (0.72 + 0.48 * cornerBias);
            float ty = saturate((topY - q.y) / max(icLen, 0.01));
            // Wider flared ice base tapering smoothly to a crisp glassy point with frozen drip rings
            float icR = lerp(0.0125, 0.0012, pow(ty, 0.65)) * (0.86 + 0.18 * sin(ty * 22.0 + icRnd2 * 10.0));
            float2 dIc = float2(q.x - icX, q.z + 0.265);
            float dTip = max(q.y - (topY + 0.016), (topY - icLen) - q.y);
            float dIcicle = max(length(dIc) - icR, dTip) * 0.78;
            opU(res, dIcicle, MAT_ICICLE);
        }
    }
}

void mapRug(float3 p, inout float2 res)
{
    float2 q = rot2(p.xz - RUG_C, RUG_YAW);
    float de = sdBox2(q, RUG_R - 0.02) - 0.02;
    float2 w = float2(de, abs(p.y - 0.006) - 0.006) + 0.004;
    float d = length(max(w, 0.0)) + min(max(w.x, w.y), 0.0) - 0.004;
    opU(res, d, MAT_RUG);
}

void mapBasket(float3 p, inout float2 res)
{
    float3 q = p - BASKET_P;
    float body = sdCylinder(q - float3(0.0, 0.16, 0.0), 0.16, 0.22);
    float hollow = sdCylinder(q - float3(0.0, 0.19, 0.0), 0.16, 0.203);
    float rim = sdTorusZ(float3(q.x, q.z, q.y - 0.32), 0.212, 0.016);
    opU(res, min(max(body, -hollow), rim), MAT_BASKET);

    float logs = sdCapsule(q, float3(-0.07, 0.06, -0.05), float3(-0.12, 0.56, 0.01), 0.050);
    logs = min(logs, sdCapsule(q, float3(0.07, 0.06, 0.02), float3(0.11, 0.50, -0.08), 0.048));
    logs = min(logs, sdCapsule(q, float3(0.00, 0.06, 0.09), float3(0.04, 0.46, 0.14), 0.045));
    logs = min(logs, sdCapsule(q, float3(-0.30, 0.05, 0.15), float3(-0.62, 0.05, 0.32), 0.050));
    opU(res, logs, MAT_BIRCH);
}

void mapRoom(float3 p, inout float2 res)
{
    // floor, ceiling, front wall
    opU(res, p.y, MAT_FLOOR);
    opU(res, ROOM_H - p.y, MAT_CEIL);
    opU(res, ROOM_Z - p.z, MAT_LOG);

    // back wall with the window opening cut out
    float2 back = logWall(p.z, p.y, p.x, 0.0, 0.0);
    float opening = sdBox(p - float3(WIN_C.x, WIN_C.y, -0.2), float3(WIN_H, 0.6));
    back.x = max(back.x, -opening);
    opU(res, back.x, back.y);

    // side walls, logs offset by half a log so the corners interlock
    float side = (p.x < 0.0) ? 1.0 : 2.0;
    float2 sideWall = logWall(ROOM_X - abs(p.x), p.y, p.z, LOG_SP * 0.5, side);
    opU(res, sideWall.x, sideWall.y);

    // hand-hewn ceiling beams running left to right (subtle adze-carved edges)
    float zc = clamp(round((p.z - 1.0) / 1.9), 0.0, 2.0) * 1.9 + 1.0;
    float dBeam = sdRoundBox(p - float3(0.0, ROOM_H - 0.12, zc), float3(ROOM_X + 0.1, 0.12, 0.10), 0.012);
    if (dBeam < 0.025)
    {
        float adze = (1.0 - fbm2(float2(p.x * 2.4 + zc * 3.1, (p.y + p.z) * 5.0))) * 0.0045;
        dBeam = (dBeam + adze) * 0.72;
    }
    opU(res, dBeam, MAT_BEAM);

    float bWin = sdBox(p - float3(WIN_C.x, WIN_C.y, -0.10), float3(WIN_H.x + 0.25, WIN_H.y + 0.32, 0.34));
    if (bWin < res.x) mapWindow(p, res);

    float bRug = sdBox(p - float3(RUG_C.x, 0.02, RUG_C.y), float3(RUG_R.x + 0.1, 0.03, RUG_R.y + 0.1));
    if (bRug < res.x) mapRug(p, res);

    float bBasket = sdBox(p - (BASKET_P + float3(-0.22, 0.30, 0.07)), float3(0.47, 0.32, 0.31));
    if (bBasket < res.x) mapBasket(p, res);
}
