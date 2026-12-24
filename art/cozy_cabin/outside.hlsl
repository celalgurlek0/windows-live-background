// The view out of the window: night sky, moonlit snowy forest and falling snow.
// Everything here is analytic, evaluated where a ray leaves through the window:
// rows of pines stand on planes at fixed distances, so parallax and depth of
// field still work.

static const float LAYER_DEPTH[6]   = { 13.0, 21.0, 31.0, 45.0, 62.0, 85.0 };
static const float LAYER_CELL[6]    = { 6.0, 4.5, 3.4, 2.8, 2.4, 2.0 };
static const float LAYER_DENSITY[6] = { 0.15, 0.25, 0.40, 0.55, 0.80, 1.00 };
static const float SNOW_DENSITY = 0.16;   // share of cells holding a snowflake
static const float SNOW_SIZE    = 0.0075; // flake radius (m)

float3 skyColor(float3 rd)
{
    float h = saturate(rd.y);
    float3 col = lerp(SKY_HORIZON, SKY_ZENITH, sqrt(h));
    float m = saturate(dot(rd, MOON_DIR));
    col += MOON_COLOR * (0.06 * pow(m, 10.0) + 0.25 * pow(m, 80.0));

    // thin clouds catching the moonlight
    float2 cp = rd.xz / max(rd.y, 0.06) * 0.9 + float2(3.0, 1.0);
    float c = smoothstep(0.45, 0.8, fbm2(cp * float2(1.0, 2.2)));
    col = lerp(col, col * 1.25 + MOON_COLOR * 0.03 * (0.5 + pow(m, 6.0)), c * 0.7);

    // stars, hidden behind the clouds
    float2 sp = float2(atan2(rd.x, -rd.z), rd.y) * 260.0;
    float2 cell = floor(sp);
    float hs = hash21(cell);
    if (hs > 0.982)
    {
        float2 o = frac(sp) - 0.5 - (hash22(cell + 7.0) - 0.5) * 0.6;
        float star = exp(-dot(o, o) * 70.0) * (hs - 0.982) * 55.0;
        col += star * float3(0.8, 0.9, 1.0) * smoothstep(0.03, 0.25, rd.y) * (1.0 - c);
    }
    return col * OUTSIDE_MOON;
}

// One row of pines on the plane at the given depth. Returns true and the
// moonlit color when xy (position on that plane) is inside a tree.
bool pineAt(float2 xy, int layer, float baseY, out float3 col)
{
    col = 0;
    float cell = LAYER_CELL[layer];
    float lid = float(layer) * 7.13;
    float ci = floor(xy.x / cell);
    [unroll] for (int k = -1; k <= 1; ++k)
    {
        float c = ci + float(k);
        if (hash21(float2(c, lid)) > LAYER_DENSITY[layer]) continue;
        float cx = (c + 0.2 + 0.6 * hash21(float2(c, lid + 1.0))) * cell;
        float h = lerp(4.5, 9.5, hash21(float2(c, lid + 2.0)));
        float w = h * lerp(0.16, 0.22, hash21(float2(c, lid + 3.0)));
        float y = xy.y - baseY;
        float u = y / h;
        if (u < 0.0 || u > 1.0) continue;
        float g = frac(u * 8.0 + hash21(float2(c, lid + 4.0)));
        float halfW = w * (1.0 - u) * (1.0 - 0.38 * g) + 0.04;
        halfW *= 1.0 + 0.25 * (noise2(float2(xy.x * 2.5, y * 3.0 + c * 5.0)) - 0.5);
        float dx = abs(xy.x - cx);
        if (u < 0.06 && dx < 0.12) { col = float3(0.01, 0.012, 0.016) * OUTSIDE_MOON; return true; }
        if (dx < halfW)
        {
            float e = dx / halfW;
            float snow = smoothstep(0.55, 0.8, g) * smoothstep(0.3, 0.9, e) * 0.7;
            snow *= smoothstep(0.35, 0.65, noise2(float2(xy.x * 6.0, y * 6.0) + c));
            float3 needles = float3(0.010, 0.020, 0.024);
            float3 snowCol = float3(0.12, 0.16, 0.27) * (0.6 + 0.4 * g);
            col = lerp(needles, snowCol, snow) * OUTSIDE_MOON;
            col += MOON_COLOR * 0.06 * smoothstep(0.8, 1.0, e) * OUTSIDE_MOON; // back-lit rim
            return true;
        }
    }
    return false;
}

float3 snowGroundColor(float3 p)
{
    float drift = fbm2(p.xz * float2(0.25, 0.12));
    float3 col = float3(0.20, 0.26, 0.45) * (0.75 + 0.4 * drift) * OUTSIDE_MOON;
    float sparkle = step(0.9985, hash21(floor(p.xz * 60.0)));
    return col + sparkle * float3(0.5, 0.6, 0.9) * OUTSIDE_MOON;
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
        o.y *= 0.6; // a little vertical motion streak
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
        [loop] for (int i = 0; i < 6; ++i)
        {
            float depth = LAYER_DEPTH[i];
            float t = (depth - d0) / (-rd.z);
            if (t > tGround) break;
            float3 p = ro + rd * t;
            float3 c;
            if (pineAt(p.xy, i, OUT_GROUND - OUT_SLOPE * depth, c)) { col = c; hit = true; tHit = t; break; }
        }
        if (!hit && tGround < 1e5)
        {
            col = snowGroundColor(ro + rd * tGround);
            hit = true;
            tHit = tGround;
        }
        if (!hit)
        {
            // far ridge covered with forest
            float depth = 160.0;
            float t = (depth - d0) / (-rd.z);
            float3 p = ro + rd * t;
            float ridge = OUT_GROUND - OUT_SLOPE * depth + 9.0 + 10.0 * fbm2(float2(p.x * 0.012, 4.0)) + 1.5 * noise2(float2(p.x * 1.2, 1.0));
            if (p.y < ridge) { col = float3(0.03, 0.045, 0.08) * OUTSIDE_MOON; hit = true; tHit = t; }
            else col = skyColor(rd);
        }
        if (hit) col = lerp(col, FOG_COLOR * OUTSIDE_MOON, 1.0 - exp(-tHit * FOG_DENSITY));
    }

    if (withSnow && g_options.x > 0.5 && rd.z < -0.05)
    {
        float4 s = snowfall(ro, rd);
        col = col * (1.0 - s.a) + s.rgb;
    }
    return col;
}
