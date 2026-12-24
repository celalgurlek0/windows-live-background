// The view out of the window: deep starry winter night sky, ethereal northern aurora,
// jagged snow-capped alpine mountain peaks, multi-layered snow-laden spruce forest,
// soft valley mist, warm cabin window spill on nearby snowdrifts, and snowfall.

static const float LAYER_DEPTH[7]   = { 9.5, 16.0, 24.5, 36.0, 52.0, 74.0, 102.0 };
static const float LAYER_CELL[7]    = { 5.2, 4.2,  3.3,  2.7,  2.3,  2.0,  1.8 };
static const float LAYER_DENSITY[7] = { 0.20, 0.32, 0.46, 0.60, 0.76, 0.88, 0.96 };
static const float SNOW_DENSITY = 0.16;
static const float SNOW_SIZE    = 0.0075;

float3 skyColor(float3 rd)
{
    float h = saturate(rd.y);
    // Deep crisp alpine midnight sky (rich dark sapphire fading to misty moonlight blue at horizon)
    float3 deepZenith  = float3(0.004, 0.010, 0.032);
    float3 crispHorizon = float3(0.026, 0.044, 0.095);
    float3 col = lerp(crispHorizon, deepZenith, pow(h, 0.52));

    // Atmospheric moonlight glow radiating down from upper-left MOON_DIR
    float m = saturate(dot(rd, MOON_DIR));
    col += MOON_COLOR * (0.060 * pow(m, 8.0) + 0.22 * pow(m, 64.0));

    // Subtle ethereal Northern Winter Aurora arching above the snowy peaks in the upper panes
    if (rd.y > 0.05 && rd.z < -0.1)
    {
        float ax = rd.x / max(-rd.z, 0.1);
        float ay = rd.y / max(-rd.z, 0.1);
        float wave = 0.118 + 0.018 * sin(ax * 9.0 + 1.1) + 0.009 * cos(ax * 17.0 - 0.6);
        float dy = ay - wave;
        float band = smoothstep(-0.022, 0.012, dy) * exp(-max(dy, 0.0) * 19.0);
        float curtain = 0.42 + 0.58 * fbm2(float2(ax * 20.0 + 2.7, ay * 5.0));
        float streaks = 0.50 + 0.50 * noise2(float2(ax * 68.0, ay * 9.0 + 1.3));
        float3 aurCol = lerp(float3(0.06, 0.65, 0.50), float3(0.22, 0.28, 0.78), saturate(dy * 10.0));
        col += aurCol * band * curtain * streaks * 0.115;
    }

    // Thin wispy high-altitude winter clouds catching silver moonlight
    float2 cp = rd.xz / max(rd.y + 0.04, 0.08) * 0.90 + float2(2.6, 1.3);
    float cNoise = fbm2(cp * float2(1.0, 2.5));
    float c = smoothstep(0.50, 0.82, cNoise) * smoothstep(0.03, 0.13, rd.y);
    float3 cloudTint = col * 1.10 + MOON_COLOR * (0.026 + 0.050 * pow(m, 5.0));
    col = lerp(col, cloudTint, c * 0.52);

    // Crisp twinkling winter stars shining clearly in the upper panes
    float2 sp = float2(atan2(rd.x, -rd.z), rd.y) * 260.0;
    float2 cell = floor(sp);
    float hs = hash21(cell + 13.7);
    if (hs > 0.972)
    {
        float2 o = frac(sp) - 0.5 - (hash22(cell + 7.0) - 0.5) * 0.62;
        float star = exp(-dot(o, o) * 72.0) * (hs - 0.972) * 58.0;
        float3 starTint = lerp(float3(0.75, 0.88, 1.0), float3(1.0, 0.93, 0.80), hash21(cell + 41.3));
        col += star * starTint * smoothstep(0.05, 0.16, rd.y) * (1.0 - c * 0.80);
    }

    return col * OUTSIDE_MOON;
}

// One jagged snow-capped alpine mountain range at a fixed depth plane.
bool alpinePeakAt(float2 xy, float depth, float spacing, float baseY, float hMin, float hMax,
                  float seed, out float3 col)
{
    col = 0;
    float cell = floor(xy.x / spacing);
    float bestRidge = -1e5;
    float2 bestApex = 0;
    float bestSkew = 0;

    [unroll] for (int k = -1; k <= 1; ++k)
    {
        float c = cell + float(k);
        float r1 = hash11(c * 3.17 + seed);
        float r2 = hash11(c * 5.31 + seed * 1.9);
        float r3 = hash11(c * 9.73 + seed * 2.7);
        float r4 = hash11(c * 2.19 + seed * 4.3);
        float ax = (c + 0.5 + (r1 - 0.5) * 0.45) * spacing;
        float ay = baseY + lerp(hMin, hMax, r2);
        float sl = lerp(0.58, 1.02, r3);
        float sr = lerp(0.58, 1.02, r4);
        float hgt = ay - ((xy.x < ax) ? (ax - xy.x) * sl : (xy.x - ax) * sr);
        if (hgt > bestRidge)
        {
            bestRidge = hgt;
            bestApex = float2(ax, ay);
            bestSkew = r3 - r4;
        }
    }

    // Dramatic craggy alpine ridgeline
    float rN = 1.0 - abs(noise2(float2(xy.x * 0.085 + seed, 2.1)) * 2.0 - 1.0);
    float crag = 2.4 * (rN * rN - 0.35)
               + 1.3 * (fbm2(float2(xy.x * 0.055 + seed, 1.7)) - 0.5)
               + 0.45 * (noise2(float2(xy.x * 0.30 + seed * 2.0, 4.1)) - 0.5);
    float ridge = bestRidge + crag;
    if (xy.y > ridge) return false;

    // Sharp dramatic contrast: moonlit northwest snow face vs deep dark indigo shadow face
    float drop = max(bestApex.y - xy.y, 0.0);
    float crestX = bestApex.x + drop * bestSkew * 0.48
                 + (noise2(float2(xy.y * 0.16 + seed, 2.3)) - 0.5) * 4.2 * saturate(drop / 10.0);
    float litFace = smoothstep(1.0, -1.0, xy.x - crestX);

    // Steep exposed dark rocky crags & snow couloirs
    float gully = fbm2(float2((xy.x - bestApex.x) * 0.095 + seed, xy.y * 0.13));
    float rockMask = smoothstep(0.48, 0.72, gully) * smoothstep(0.0, 2.2, ridge - xy.y);

    float3 snowLit   = float3(0.22, 0.29, 0.48);
    float3 snowShade = float3(0.028, 0.046, 0.105);
    float3 rockCol   = lerp(float3(0.015, 0.022, 0.048), float3(0.062, 0.080, 0.130), litFace);

    float3 mCol = lerp(snowShade, snowLit, litFace);
    mCol = lerp(mCol, rockCol, rockMask * 0.78);
    // Crisp silver moon-rim along the snowy crest
    mCol += MOON_COLOR * 0.15 * exp(-max(ridge - xy.y, 0.0) * 0.65) * (0.40 + 0.60 * litFace);

    // Subtle crisp atmospheric perspective (not washed out!)
    float haze = 1.0 - exp(-depth * (FOG_DENSITY * 0.22));
    col = lerp(mCol, FOG_COLOR * 0.82, haze) * OUTSIDE_MOON;
    return true;
}

// Lush snow-laden alpine spruce trees on a depth plane with irregular drooping boughs,
// moonlight rim on the left (toward MOON_DIR), and warm cabin window spill on nearest trees.
bool pineAt(float2 xy, int layer, float baseY, float depth, out float3 col)
{
    col = 0;
    float cell = LAYER_CELL[layer];
    float lid = float(layer) * 7.13 + 3.1;
    float ci = floor(xy.x / cell);
    [unroll] for (int k = -1; k <= 1; ++k)
    {
        float c = ci + float(k);
        if (hash21(float2(c, lid)) > LAYER_DENSITY[layer]) continue;

        float cx = (c + 0.18 + 0.64 * hash21(float2(c, lid + 1.0))) * cell;
        float h = lerp(4.6, 9.6, hash21(float2(c, lid + 2.0)));
        float w = h * lerp(0.17, 0.24, hash21(float2(c, lid + 3.0)));
        float y = xy.y - baseY;
        float u = y / h;
        if (u < 0.0 || u > 1.0) continue;

        float tiers = lerp(9.0, 13.0, hash21(float2(c, lid + 5.0)));
        float dxSigned = xy.x - cx;
        float dx = abs(dxSigned);
        float envW = w * pow(saturate(1.0 - u), 0.92) + 0.05;
        float relX = saturate(dx / max(envW, 0.05));
        float tt = u * tiers + hash21(float2(c, lid + 4.0)) * 3.0 + relX * relX * 0.65;
        float g = frac(tt);

        float tierVar = lerp(0.84, 1.14, hash21(float2(floor(tt), c * 3.7 + lid)));
        float halfW = envW * lerp(1.0, 0.46, pow(g, 0.72)) * tierVar;
        halfW *= 0.84 + 0.34 * noise2(float2(xy.x * 2.4 + c * 5.0, y * 3.8));

        if (u < 0.07 && dx < 0.13)
        {
            col = float3(0.012, 0.014, 0.020) * OUTSIDE_MOON;
            return true;
        }
        if (dx < halfW)
        {
            float e = dx / max(halfW, 0.01);
            float moonSide = saturate(0.5 - 0.5 * (dxSigned / max(halfW, 0.05)));

            float clump = fbm2(float2(xy.x * 4.5 + c * 7.0, tt * 2.2));
            float snow = smoothstep(0.48, 0.14, g) * smoothstep(0.18, 0.72, e)
                       * smoothstep(0.32, 0.64, clump);

            float3 needles = lerp(float3(0.006, 0.015, 0.020), float3(0.016, 0.032, 0.038), moonSide * 0.7);
            float3 snowCol = lerp(float3(0.08, 0.12, 0.23), float3(0.23, 0.31, 0.49), 0.35 + 0.65 * moonSide);

            col = lerp(needles, snowCol, snow * 0.88) * OUTSIDE_MOON;
            col += MOON_COLOR * 0.095 * smoothstep(0.70, 1.0, e) * (0.35 + 0.65 * moonSide) * OUTSIDE_MOON;

            // Warm golden cabin window light gently kissing the closest foreground pine boughs!
            float cabinSpill = exp(-depth * 0.14) * exp(-abs(xy.x + 0.2) * 0.25) * (1.0 - 0.5 * u);
            col += float3(1.0, 0.54, 0.20) * cabinSpill * lerp(0.020, 0.048, snow);
            return true;
        }
    }
    return false;
}

float3 snowGroundColor(float3 p, float depth)
{
    float drift = fbm2(p.xz * float2(0.22, 0.10));
    float slope = fbm2(p.xz * float2(0.22, 0.10) + float2(0.15, 0.0)) - drift;
    float lit = saturate(0.55 - slope * 2.5);
    float3 col = lerp(float3(0.09, 0.14, 0.27), float3(0.25, 0.33, 0.52), lit * (0.65 + 0.35 * drift)) * OUTSIDE_MOON;

    // Warm golden light spilling out of our cozy cabin window onto the nearest snowdrifts!
    float spill = exp(-depth * 0.15) * exp(-dot(p.x + 0.2, p.x + 0.2) * 0.05);
    col += float3(1.0, 0.56, 0.22) * spill * 0.062;

    float sparkle = step(0.9982, hash21(floor(p.xz * 55.0)));
    return col + sparkle * float3(0.6, 0.75, 1.0) * OUTSIDE_MOON;
}

float4 snowfall(float3 ro, float3 rd)
{
    float3 acc = 0;
    float alpha = 0;
    [loop] for (int k = 0; k < 10; ++k)
    {
        float depth = 0.22 * pow(1.38, float(k));
        float t = (OUTSIDE_Z - depth - ro.z) / rd.z;
        if (t <= 0.0) continue;
        float3 p = ro + rd * t;
        float s = 0.065 + 0.03 * depth;
        float2 sp = p.xy / s + float2(17.0 * float(k), 3.1 * float(k));
        float2 cell = floor(sp);
        float2 rnd = hash22(cell + float(k) * 13.7);
        if (rnd.x > SNOW_DENSITY) continue;
        float2 o = (frac(sp) - 0.5 - (hash22(cell + 5.3) - 0.5) * 0.6) * s;
        o.y *= 0.6;
        float r = SNOW_SIZE * lerp(0.6, 1.3, rnd.y);
        float a = smoothstep(r, r * 0.35, length(o)) * 0.9;
        float3 lit = float3(0.16, 0.20, 0.32) * OUTSIDE_MOON + float3(1.0, 0.55, 0.25) * 0.08 * exp(-depth * 1.1);
        acc += (1.0 - alpha) * a * lit;
        alpha += (1.0 - alpha) * a;
    }
    return float4(acc, alpha);
}

float3 outsideRadiance(float3 ro, float3 rd, bool withSnow)
{
    float3 col;
    if (rd.z > -0.02)
    {
        col = skyColor(rd);
    }
    else
    {
        float d0 = OUTSIDE_Z - ro.z;
        float denom = rd.y - OUT_SLOPE * rd.z;
        float tGround = (denom < 0.0) ? (OUT_GROUND - OUT_SLOPE * d0 - ro.y) / denom : 1e6;
        bool hit = false;
        float tHit = 0;

        [loop] for (int i = 0; i < 7; ++i)
        {
            float depth = LAYER_DEPTH[i];
            float t = (depth - d0) / (-rd.z);
            if (t > tGround) break;
            float3 p = ro + rd * t;
            float3 c;
            if (pineAt(p.xy, i, OUT_GROUND - OUT_SLOPE * depth, depth, c))
            {
                col = c;
                hit = true;
                tHit = t;
                break;
            }
        }

        if (!hit && tGround < 1e5)
        {
            float3 gp = ro + rd * tGround;
            col = snowGroundColor(gp, max(OUTSIDE_Z - gp.z, 0.0));
            hit = true;
            tHit = tGround;
        }

        if (!hit)
        {
            // Two sculpted snow-capped Alpine mountain ranges framed cleanly beneath the starry aurora sky!
            float dNearMtn = 155.0;
            float tNearMtn = (dNearMtn - d0) / (-rd.z);
            float3 pNear = ro + rd * tNearMtn;
            float3 cMtn;

            float dFarMtn = 235.0;
            float tFarMtn = (dFarMtn - d0) / (-rd.z);
            float3 pFar = ro + rd * tFarMtn;

            if (alpinePeakAt(pNear.xy, dNearMtn, 26.0, OUT_GROUND - OUT_SLOPE * dNearMtn + 5.5, 6.5, 13.5, 29.1, cMtn))
            {
                col = cMtn;
                hit = true;
                tHit = dNearMtn * 0.35;
            }
            else if (alpinePeakAt(pFar.xy, dFarMtn, 42.0, OUT_GROUND - OUT_SLOPE * dFarMtn + 8.5, 11.0, 21.5, 67.3, cMtn))
            {
                col = cMtn;
                hit = true;
                tHit = dFarMtn * 0.35;
            }
            else
            {
                col = skyColor(rd);
            }
        }

        // Soft drifting blue-silver valley mist pooling low around the forest bases (keeps upper peaks crisp!)
        if (hit)
        {
            float fogAmt = 1.0 - exp(-tHit * (FOG_DENSITY * 0.85));
            float lowMist = smoothstep(0.06, -0.02, rd.y) * smoothstep(10.0, 48.0, tHit) * 0.38;
            col = lerp(col, FOG_COLOR * OUTSIDE_MOON * 0.90, saturate(fogAmt + lowMist));
        }
    }

    if (withSnow && g_options.x > 0.5 && rd.z < -0.05)
    {
        float4 s = snowfall(ro, rd);
        col = col * (1.0 - s.a) + s.rgb;
    }
    return col;
}
