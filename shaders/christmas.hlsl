cbuffer FrameConstants : register(b0) {
    float  time;
    float  deltaTime;
    float2 resolution;
    float2 mouse;
    float2 textureSize;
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

float hash11(float p) {
    p = frac(p * 0.1031f);
    p *= p + 33.33f;
    p *= p + p;
    return frac(p);
}

float hash21(float2 p) {
    p = frac(p * float2(127.1f, 311.7f));
    p += dot(p, p + 34.53f);
    return frac(p.x * p.y);
}

float2 hash22(float2 p) {
    float3 p3 = frac(float3(p.xyx) * float3(0.1031f, 0.1030f, 0.0973f));
    p3 += dot(p3, p3.yzx + 33.33f);
    return frac((p3.xx + p3.yz) * p3.zy);
}

float noise2D(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0f - 2.0f * f);

    float a = hash21(i);
    float b = hash21(i + float2(1.0f, 0.0f));
    float c = hash21(i + float2(0.0f, 1.0f));
    float d = hash21(i + float2(1.0f, 1.0f));

    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

float fbm(float2 p) {
    float sum = 0.0f;
    float amp = 0.5f;
    float2x2 rot = float2x2(0.80f, -0.60f, 0.60f, 0.80f);
    [unroll]
    for (int i = 0; i < 4; ++i) {
        sum += amp * noise2D(p);
        p = mul(rot, p) * 2.04f + float2(13.1f, 27.7f);
        amp *= 0.5f;
    }
    return sum;
}

float sdSegment(float2 p, float2 a, float2 b) {
    float2 pa = p - a;
    float2 ba = b - a;
    float h = saturate(dot(pa, ba) / max(dot(ba, ba), 0.00001f));
    return length(pa - ba * h);
}

float sdBox(float2 p, float2 b) {
    float2 d = abs(p) - b;
    return length(max(d, 0.0f)) + min(max(d.x, d.y), 0.0f);
}

// Signed distance to a lush layered pine tree (base at y = 0, height = h, half-width = w)
float pineTreeMask(float2 p, float h, float w, float sway) {
    if (p.y < -0.02f || p.y > h + 0.04f) {
        return 0.0f;
    }

    float normY = saturate(p.y / max(h, 0.001f));
    float windBend = sway * normY * normY;
    float px = p.x - windBend;

    // Trunk at bottom
    float trunk = step(abs(px), w * 0.14f) * step(0.0f, p.y) * step(p.y, h * 0.18f);

    // 5 overlapping bough tiers
    float tiers = 0.0f;
    [unroll]
    for (int i = 0; i < 5; ++i) {
        float fi = (float)i;
        float tBase = h * (0.10f + fi * 0.165f);
        float tTop  = h * (0.42f + fi * 0.155f);
        float tHalfW = w * (1.0f - fi * 0.175f);

        if (p.y >= tBase && p.y <= tTop) {
            float ty = (p.y - tBase) / max(tTop - tBase, 0.001f);
            float droop = 0.04f * sin(abs(px) * 45.0f + fi * 2.0f) * (1.0f - ty);
            float allowedW = tHalfW * (1.0f - ty * 0.92f) + droop * w;
            float edge = smoothstep(allowedW + 0.004f, allowedW - 0.004f, abs(px));
            tiers = max(tiers, edge);
        }
    }

    return max(trunk, tiers);
}

// Seamless 3x3 tiled snowfall layer (zero grid-edge clipping, silky circular bokeh!)
float snowBokehLayer(float2 p, float scale, float fallSpeed, float windDrift, float softness, float sizeScale, float t, float seedOffset) {
    float2 uv = p * scale;
    uv.y += t * fallSpeed;
    // Bounded smooth wind integral (stays silky-smooth even after hours of runtime!)
    float gustOffset = sin(t * 0.38f + seedOffset * 0.2f) * 0.75f + cos(t * 0.85f + seedOffset) * 0.22f;
    uv.x -= t * windDrift + gustOffset;

    float2 id = floor(uv);
    float2 gv = frac(uv) - 0.5f;

    float accum = 0.0f;
    [unroll]
    for (int y = -1; y <= 1; ++y) {
        [unroll]
        for (int x = -1; x <= 1; ++x) {
            float2 offs = float2((float)x, (float)y);
            float2 cellId = id + offs;
            float2 rnd = hash22(cellId + seedOffset);

            // Slight organic flutter per snowflake
            float flutterX = sin(t * (1.1f + rnd.x * 2.2f) + rnd.y * 20.0f) * 0.24f;
            float flutterY = cos(t * (0.9f + rnd.y * 1.6f) + rnd.x * 15.0f) * 0.12f;

            float2 flakePos = offs + (rnd - 0.5f) * 0.72f + float2(flutterX, flutterY);
            float dist = length(gv - flakePos);

            float radius = lerp(0.055f, 0.155f, hash21(cellId + seedOffset + 7.3f)) * sizeScale;
            float flake = smoothstep(radius + softness, max(radius - softness, 0.0f), dist);

            // Soft luminous bokeh core
            float brightness = lerp(0.45f, 1.0f, hash21(cellId + seedOffset + 19.1f));
            accum += flake * brightness;
        }
    }
    return saturate(accum);
}

// Twinkling winter starfield
float starLayer(float2 p, float scale, float t) {
    float2 uv = p * scale;
    float2 id = floor(uv);
    float2 gv = frac(uv) - 0.5f;
    float rnd = hash21(id);
    if (rnd < 0.955f) {
        return 0.0f;
    }
    float2 offs = (hash22(id + 13.7f) - 0.5f) * 0.68f;
    float d = length(gv - offs);
    float twinkle = 0.55f + 0.45f * sin(t * (1.8f + rnd * 4.5f) + rnd * 90.0f);
    float core = smoothstep(0.075f, 0.0f, d);
    float glint = exp(-abs(gv.x - offs.x) * 42.0f) * exp(-abs(gv.y - offs.y) * 9.0f)
                + exp(-abs(gv.y - offs.y) * 42.0f) * exp(-abs(gv.x - offs.x) * 9.0f);
    return (core + glint * 0.28f * step(0.985f, rnd)) * twinkle;
}

// Periodic shooting star / Christmas star streak
float shootingStar(float2 p, float t) {
    float cycle = fmod(t + 3.5f, 11.0f);
    if (cycle > 1.05f) {
        return 0.0f;
    }
    float prog = cycle / 1.05f;
    float2 startPos = float2(0.55f, 0.88f);
    float2 dir = normalize(float2(-0.88f, -0.35f));
    float2 head = startPos + dir * prog * 0.78f;
    float2 rel = p - head;

    float along = dot(rel, -dir);
    float perp = abs(dot(rel, float2(-dir.y, dir.x)));
    float trail = smoothstep(0.0f, 0.015f, along) * smoothstep(0.24f, 0.0f, along);
    float beam = exp(-perp / lerp(0.0038f, 0.0005f, saturate(along / 0.24f))) * trail;
    float headGlow = exp(-length(rel) * 55.0f) * 1.4f;
    return (beam + headGlow) * sin(prog * 3.14159265f);
}

// Magical Santa's Sleigh & Reindeer flying periodically across the moonlit sky
void santaSleigh(float2 p, float t, out float silhouetteMask, out float stardustGlow) {
    silhouetteMask = 0.0f;
    stardustGlow = 0.0f;

    float cycle = fmod(t + 6.0f, 20.0f);
    float duration = 9.5f;
    if (cycle > duration) {
        return;
    }

    float prog = cycle / duration;
    float sx = lerp(-1.35f, 1.35f, prog);
    float sy = 0.60f + sin(prog * 3.14159265f) * 0.14f + sin(t * 2.6f) * 0.008f;

    float2 rel = p - float2(sx, sy);

    // Golden sparkling magic stardust trail behind the sleigh
    if (rel.x < 0.02f && rel.x > -0.65f) {
        float trailWave = sin(rel.x * 16.0f + t * 5.0f) * 0.012f;
        float dy = abs(rel.y - trailWave);
        float trailFade = smoothstep(-0.65f, -0.02f, rel.x);
        float ribbon = exp(-dy * 48.0f) * trailFade;
        float sparkles = pow(saturate(noise2D(float2(rel.x * 48.0f - t * 6.0f, rel.y * 55.0f))), 4.0f) * 4.0f;
        stardustGlow = ribbon * (0.35f + sparkles) * sin(prog * 3.14159265f);
    }

    // Compact stylized sleigh + 3 reindeer silhouettes
    if (abs(rel.x) < 0.18f && abs(rel.y) < 0.06f) {
        // Sleigh body & runner
        float runner = smoothstep(0.0045f, 0.0015f, sdSegment(rel, float2(-0.065f, -0.010f), float2(-0.010f, -0.010f)));
        float sleigh = smoothstep(0.004f, 0.0f, sdBox(rel - float2(-0.038f, 0.001f), float2(0.022f, 0.009f)));
        float santaHead = smoothstep(0.009f, 0.004f, length(rel - float2(-0.042f, 0.015f)));
        float reins = smoothstep(0.0018f, 0.0005f, sdSegment(rel, float2(-0.018f, 0.004f), float2(0.095f, 0.012f)));

        float deer = 0.0f;
        [unroll]
        for (int i = 0; i < 3; ++i) {
            float fi = (float)i;
            float dx = 0.028f + fi * 0.036f;
            float bob = sin(t * 9.0f + fi * 1.4f) * 0.0035f;
            float2 dp = rel - float2(dx, 0.006f + bob);
            float body = smoothstep(0.004f, 0.001f, sdBox(dp, float2(0.008f, 0.0045f)));
            float head = smoothstep(0.0055f, 0.002f, length(dp - float2(0.009f, 0.007f)));
            float legs = smoothstep(0.0022f, 0.0005f, sdSegment(dp, float2(-0.005f, -0.003f), float2(-0.009f, -0.011f)))
                       + smoothstep(0.0022f, 0.0005f, sdSegment(dp, float2(0.005f, -0.003f), float2(0.009f, -0.010f)));
            deer = max(deer, saturate(body + head + legs));
        }

        silhouetteMask = saturate(max(max(runner, sleigh), max(max(santaHead, reins), deer)));
    }
}

float4 PSMain(VSOutput input) : SV_TARGET {
    float2 uv = float2(input.uv.x, 1.0f - input.uv.y);
    float aspect = resolution.x / max(resolution.y, 1.0f);

    // Centered aspect-corrected coordinates: y in [0..1] (0 bottom, 1 top), x in [-aspect/2 .. aspect/2]
    float2 p = float2((uv.x - 0.5f) * aspect, uv.y);

    // Subtle mouse parallax vector
    float2 mOff = float2(mouse.x - 0.5f, mouse.y - 0.5f);

    // Live gusting winter wind
    float windGust = 0.45f + 0.25f * sin(time * 0.35f) + 0.12f * cos(time * 0.92f);

    // =========================================================================
    // 1. DEEP WINTER NIGHT SKY, TWINKLING STARS, WINTER AURORA & FULL MOON
    // =========================================================================
    float2 skyP = p + mOff * float2(0.025f, 0.012f);

    float3 skyTop     = float3(0.012f, 0.025f, 0.068f);
    float3 skyMid     = float3(0.026f, 0.062f, 0.145f);
    float3 skyHorizon = float3(0.075f, 0.105f, 0.185f);

    float3 col = lerp(skyHorizon, skyMid, smoothstep(0.18f, 0.55f, skyP.y));
    col = lerp(col, skyTop, smoothstep(0.50f, 1.0f, skyP.y));

    // Crisp winter stars
    float stars = starLayer(skyP, 20.0f, time) * 0.95f
                + starLayer(skyP + float2(4.3f, 2.1f), 36.0f, time * 0.85f) * 0.55f;
    stars *= smoothstep(0.30f, 0.78f, skyP.y);
    col += stars * float3(0.84f, 0.92f, 1.0f);

    // Flowing Winter Aurora across the upper sky
    float3 aurora = float3(0.0f, 0.0f, 0.0f);
    float tAur = time * 0.20f;
    [unroll]
    for (int i = 0; i < 3; ++i) {
        float fi = (float)i;
        float wave = sin(skyP.x * (2.2f + fi * 0.6f) + tAur * (1.2f + fi * 0.3f) + fi * 2.0f) * 0.065f;
        float n = fbm(float2(skyP.x * 2.1f + tAur * 0.45f, fi * 4.3f + tAur * 0.2f));
        float bandY = skyP.y - (0.64f + fi * 0.065f) - wave - (n - 0.5f) * 0.12f;
        float ribbon = smoothstep(-0.045f, 0.015f, bandY) * exp(-max(bandY, 0.0f) * 10.5f);
        float streaks = 0.60f + 0.40f * noise2D(float2(skyP.x * 14.0f + n * 2.5f, tAur * 0.9f + fi * 3.0f));

        float3 cLow  = float3(0.06f, 0.82f, 0.62f);
        float3 cHigh = float3(0.22f, 0.46f, 0.95f);
        float3 bandCol = lerp(cLow, cHigh, saturate(bandY * 5.0f));
        aurora += bandCol * ribbon * streaks * (0.28f / (1.0f + fi * 0.35f));
    }
    col += aurora * smoothstep(0.40f, 0.68f, skyP.y);

    // Occasional shooting star
    col += float3(0.95f, 0.96f, 1.0f) * shootingStar(skyP, time) * 0.95f;

    // Luminous Full Moon with soft atmospheric halo & craters
    float2 moonPos = float2(-0.34f * aspect, 0.77f);
    float moonDist = length(skyP - moonPos);
    float moonDisc = smoothstep(0.072f, 0.066f, moonDist);
    float moonTex = fbm((skyP - moonPos) * 28.0f + float2(2.4f, 1.7f));
    float3 moonCol = lerp(float3(0.86f, 0.91f, 0.98f), float3(1.0f, 0.98f, 0.92f), 0.55f + 0.45f * moonTex);

    float moonGlow = exp(-moonDist * 4.2f) * 0.42f + exp(-moonDist * 13.0f) * 0.45f;
    col += float3(0.42f, 0.58f, 0.85f) * moonGlow;
    col = lerp(col, moonCol * 1.25f, moonDisc);

    // Santa's Sleigh silhouette + golden magic trail gliding across the moonlit sky
    float sleighSil = 0.0f;
    float sleighTrail = 0.0f;
    santaSleigh(skyP, time, sleighSil, sleighTrail);
    col += float3(1.0f, 0.82f, 0.38f) * sleighTrail * 0.95f;
    col = lerp(col, float3(0.015f, 0.025f, 0.055f), sleighSil * 0.92f);

    // Soft moonlit winter clouds drifting slowly across the upper sky
    float cloudN = fbm(float2(skyP.x * 1.9f - time * 0.028f, skyP.y * 4.2f + 1.3f));
    float cloudMask = smoothstep(0.48f, 0.82f, cloudN) * smoothstep(0.38f, 0.65f, skyP.y) * smoothstep(0.98f, 0.72f, skyP.y);
    float moonRim = exp(-moonDist * 3.0f);
    float3 cloudCol = lerp(float3(0.06f, 0.10f, 0.20f), float3(0.55f, 0.68f, 0.88f), moonRim * 0.75f);
    col = lerp(col, cloudCol, cloudMask * 0.42f);

    // =========================================================================
    // 2. FAR MOONLIT ALPINE MOUNTAINS
    // =========================================================================
    float2 mtnP = p + mOff * float2(0.045f, 0.018f);
    float farRidge = 0.34f
                   + 0.14f * fbm(float2(mtnP.x * 1.75f + 2.3f, 0.5f))
                   + 0.05f * sin(mtnP.x * 3.2f + 0.6f);
    float farMask = smoothstep(farRidge + 0.004f, farRidge - 0.004f, mtnP.y);

    float ridgeShade = fbm(float2(mtnP.x * 7.5f, mtnP.y * 9.0f));
    float snowCap = smoothstep(farRidge - 0.12f, farRidge - 0.005f, mtnP.y);
    float3 farMtnCol = lerp(float3(0.045f, 0.075f, 0.145f), float3(0.24f, 0.34f, 0.52f), snowCap * (0.55f + 0.45f * ridgeShade));
    farMtnCol += aurora * 0.18f;
    col = lerp(col, farMtnCol, farMask);

    // =========================================================================
    // 3. MIDGROUND SNOWY HILLSIDES, COZY ALPINE CABIN & GRAND CHRISTMAS TREE
    // =========================================================================
    float2 midP = p + mOff * float2(0.075f, 0.028f);

    // Rolling snow hills (slightly dipped in the center for the frozen pond)
    float hillHeight = 0.225f
                     + 0.048f * cos(midP.x * 2.1f - 0.4f)
                     + 0.024f * sin(midP.x * 4.5f + 1.2f)
                     + 0.018f * fbm(float2(midP.x * 4.0f, 1.5f));
    float hillMask = smoothstep(hillHeight + 0.003f, hillHeight - 0.003f, midP.y);

    // Distant pine tree line along the ridge
    float bgTreeLine = 0.0f;
    [unroll]
    for (int tIdx = 0; tIdx < 7; ++tIdx) {
        float ft = (float)tIdx;
        float tx = -0.78f + ft * 0.26f + (hash11(ft * 17.3f) - 0.5f) * 0.08f;
        // Leave clear view around the main Christmas tree and cabin
        float skipClear = step(0.14f, abs(tx - (-0.16f))) * step(0.18f, abs(tx - 0.28f));
        float ty = 0.215f + 0.045f * cos(tx * 2.1f - 0.4f);
        float th = 0.13f + hash11(ft * 9.1f) * 0.07f;
        float sway = sin(time * 1.1f + ft * 2.0f) * 0.004f * windGust;
        bgTreeLine = max(bgTreeLine, pineTreeMask(midP - float2(tx, ty - 0.01f), th, th * 0.38f, sway) * skipClear);
    }
    col = lerp(col, float3(0.025f, 0.050f, 0.092f), bgTreeLine);

    // Warm fireplace flicker value (drives cabin windows, snow glow & reflections!)
    float hearthFlicker = 0.88f
                        + 0.07f * sin(time * 6.3f)
                        + 0.05f * sin(time * 13.7f + 1.2f);

    // Cozy Alpine Cabin coordinates (right hillside)
    float2 cabinPos = float2(0.30f, 0.225f);
    float2 cp = midP - cabinPos;

    // Rising, curling animated Chimney Smoke!
    float2 chimneyTop = float2(0.068f, 0.148f);
    float2 smokeP = cp - chimneyTop;
    if (smokeP.y > -0.01f && smokeP.y < 0.42f) {
        float rise = smokeP.y;
        float driftX = rise * (0.38f * windGust) + sin(rise * 14.0f - time * 1.6f) * 0.018f * rise * 4.0f;
        float smokeDistX = abs(smokeP.x - driftX);
        float smokeWidth = 0.012f + rise * 0.22f;
        float smokeShape = smoothstep(smokeWidth, 0.0f, smokeDistX)
                         * smoothstep(-0.005f, 0.025f, rise)
                         * smoothstep(0.40f, 0.04f, rise);
        float puff = fbm(float2(smokeP.x * 16.0f - time * 0.35f, smokeP.y * 12.0f - time * 0.85f));
        float smokeAlpha = smokeShape * smoothstep(0.28f, 0.78f, puff) * 0.55f;
        float3 smokeCol = lerp(float3(0.28f, 0.36f, 0.52f), float3(0.68f, 0.75f, 0.86f), exp(-rise * 4.5f));
        col = lerp(col, smokeCol, smokeAlpha);
    }

    // Snow hillside surface with moonlit shading + warm light pools from Cabin & Christmas Tree
    float2 treePos = float2(-0.18f, 0.185f);
    float treeSnowGlow = exp(-length((midP - float2(treePos.x, treePos.y + 0.02f)) * float2(3.6f, 7.5f)));
    float cabinSnowGlow = exp(-length((midP - float2(cabinPos.x, cabinPos.y + 0.01f)) * float2(3.8f, 7.2f)));

    float snowSparkle = pow(saturate(noise2D(midP * 115.0f + float2(sin(time * 0.6f) * 0.2f, 0.0f))), 10.0f) * 2.5f;
    float3 hillCol = lerp(float3(0.11f, 0.17f, 0.30f), float3(0.32f, 0.44f, 0.64f), smoothstep(0.06f, hillHeight, midP.y));
    hillCol += float3(0.65f, 0.80f, 1.0f) * snowSparkle * 0.22f;
    hillCol += float3(1.00f, 0.58f, 0.20f) * cabinSnowGlow * 0.55f * hearthFlicker;
    hillCol += float3(0.95f, 0.68f, 0.30f) * treeSnowGlow * 0.48f;
    col = lerp(col, hillCol, hillMask);

    // Draw the Cozy Alpine Cabin
    {
        float chimney = smoothstep(0.003f, 0.0f, sdBox(cp - float2(0.068f, 0.120f), float2(0.014f, 0.028f)));
        float walls   = smoothstep(0.003f, 0.0f, sdBox(cp - float2(0.0f, 0.044f), float2(0.105f, 0.048f)));

        // Pitched gable roof
        float roofY = 0.155f - abs(cp.x) * 0.52f;
        float roofMask = step(0.082f, cp.y) * smoothstep(roofY + 0.004f, roofY - 0.003f, cp.y) * step(abs(cp.x), 0.132f);
        float roofSnow = step(roofY - 0.016f, cp.y) * roofMask;

        float cabinBody = max(chimney, max(walls, roofMask));
        float3 woodCol = float3(0.055f, 0.040f, 0.045f);
        float3 cabinCol = lerp(woodCol, float3(0.58f, 0.70f, 0.88f), roofSnow * 0.85f);
        col = lerp(col, cabinCol, cabinBody);

        // Glowing warm hearth windows (left big window, right window, attic triangular window)
        float win1 = smoothstep(0.002f, 0.0f, sdBox(cp - float2(-0.048f, 0.046f), float2(0.022f, 0.020f)));
        float win2 = smoothstep(0.002f, 0.0f, sdBox(cp - float2( 0.045f, 0.046f), float2(0.020f, 0.020f)));
        float winAttic = smoothstep(0.002f, 0.0f, sdBox(cp - float2(0.0f, 0.108f), float2(0.013f, 0.013f)));
        float door = smoothstep(0.002f, 0.0f, sdBox(cp - float2(0.0f, 0.030f), float2(0.015f, 0.030f)));

        // Window mullion crossbars
        float mullion1 = step(0.0028f, abs(cp.x - (-0.048f))) * step(0.0028f, abs(cp.y - 0.046f));
        float mullion2 = step(0.0028f, abs(cp.x -   0.045f))  * step(0.0028f, abs(cp.y - 0.046f));
        float litWindows = saturate(win1 * mullion1 + win2 * mullion2 + winAttic);

        float3 warmLight = float3(1.45f, 0.84f, 0.28f) * hearthFlicker;
        col = lerp(col, float3(0.09f, 0.05f, 0.03f), door * 0.85f);
        col = lerp(col, warmLight, litWindows);

        // Soft volumetric window glow bleeding into the winter night air
        float winHalo = exp(-length(cp - float2(-0.048f, 0.046f)) * 13.0f)
                      + exp(-length(cp - float2( 0.045f, 0.046f)) * 13.0f)
                      + exp(-length(cp - float2( 0.000f, 0.108f)) * 18.0f) * 0.7f;
        col += float3(1.0f, 0.56f, 0.16f) * winHalo * 0.28f * hearthFlicker;
    }

    // =========================================================================
    // 4. GRAND ILLUMINATED CHRISTMAS TREE (CENTER-LEFT HERO!)
    // =========================================================================
    {
        float2 tp = midP - treePos;
        float treeH = 0.34f;
        float treeW = 0.135f;
        float treeSway = sin(time * 0.95f) * 0.006f * windGust;
        float tMask = pineTreeMask(tp, treeH, treeW, treeSway);

        // Deep festive evergreen with soft moonlight rim & subtle snow dusting on branch tips
        float normY = saturate(tp.y / treeH);
        float branchSnow = smoothstep(0.45f, 0.85f, fbm(tp * 42.0f)) * smoothstep(0.15f, 0.95f, normY);
        float3 evergreenCol = lerp(float3(0.022f, 0.068f, 0.055f), float3(0.055f, 0.145f, 0.105f), normY * 0.7f);
        evergreenCol = lerp(evergreenCol, float3(0.48f, 0.62f, 0.80f), branchSnow * 0.42f);
        col = lerp(col, evergreenCol, tMask);

        // Animated twinkling fairy light garlands spiraling up the tree!
        float3 lightsAccum = float3(0.0f, 0.0f, 0.0f);
        [unroll]
        for (int b = 0; b < 22; ++b) {
            float fb = (float)b;
            float fracH = (fb + 0.6f) / 22.0f;
            float by = 0.055f + fracH * (treeH - 0.085f);
            float maxX = treeW * (1.0f - fracH * 0.85f) * 0.78f;
            float bx = sin(fb * 2.15f + 0.5f) * maxX + treeSway * fracH * fracH;

            float dBulb = length(tp - float2(bx, by));
            float pulse = 0.52f + 0.48f * sin(time * (2.2f + hash11(fb * 7.1f) * 2.6f) + fb * 1.3f);

            // Warm gold, crimson, emerald, sapphire & amber festive palette
            int cIdx = b % 4;
            float3 bulbCol = float3(1.0f, 0.78f, 0.28f); // warm gold
            if (cIdx == 1) bulbCol = float3(1.0f, 0.22f, 0.20f); // ruby red
            if (cIdx == 2) bulbCol = float3(0.24f, 0.95f, 0.52f); // festive emerald
            if (cIdx == 3) bulbCol = float3(0.32f, 0.72f, 1.0f);  // ice sapphire

            float core = exp(-dBulb * 155.0f) * 1.45f;
            float halo = exp(-dBulb * 36.0f) * 0.26f;
            lightsAccum += bulbCol * (core + halo) * pulse;
        }
        col += lightsAccum;

        // Radiant Golden Christmas Star Topper with pulsing star-rays!
        float2 starPos = float2(treeSway, treeH + 0.012f);
        float2 sp = tp - starPos;
        float starDist = length(sp);
        float starPulse = 0.85f + 0.15f * sin(time * 3.2f);
        float starCore = exp(-starDist * 75.0f) * 1.8f;
        float starHalo = exp(-starDist * 16.0f) * 0.48f;
        float starRays = exp(-abs(sp.x) * 120.0f) * exp(-abs(sp.y) * 18.0f)
                       + exp(-abs(sp.y) * 120.0f) * exp(-abs(sp.x) * 18.0f);
        float diagA = (sp.x + sp.y) * 0.7071f;
        float diagB = (sp.x - sp.y) * 0.7071f;
        starRays += (exp(-abs(diagA) * 140.0f) * exp(-abs(diagB) * 28.0f)
                   + exp(-abs(diagB) * 140.0f) * exp(-abs(diagA) * 28.0f)) * 0.55f;

        col += float3(1.0f, 0.86f, 0.42f) * (starCore + starHalo + starRays * 0.65f) * starPulse;
    }

    // =========================================================================
    // 5. FROZEN POND WITH SHIMMERING LIGHT REFLECTIONS (BOTTOM FOREGROUND)
    // =========================================================================
    float pondEdge = 0.115f + 0.018f * sin(midP.x * 4.2f - 0.5f) - abs(midP.x) * 0.05f;
    float pondMask = smoothstep(pondEdge + 0.008f, pondEdge - 0.008f, midP.y) * smoothstep(0.68f, 0.35f, abs(midP.x));
    if (pondMask > 0.001f) {
        float ripple = fbm(float2(midP.x * 16.0f, midP.y * 55.0f + time * 0.25f));
        float3 iceBase = float3(0.05f, 0.11f, 0.22f) + float3(0.08f, 0.14f, 0.24f) * ripple;

        // Shimmering vertical light reflections of Christmas tree, cabin & moon on the frozen ice!
        float reflTree  = exp(-abs(midP.x - treePos.x + (ripple - 0.5f) * 0.06f) * 14.0f) * smoothstep(0.0f, pondEdge, midP.y);
        float reflCabin = exp(-abs(midP.x - cabinPos.x + (ripple - 0.5f) * 0.05f) * 15.0f) * smoothstep(0.0f, pondEdge, midP.y);
        float reflMoon  = exp(-abs(midP.x - moonPos.x + (ripple - 0.5f) * 0.07f) * 9.0f);

        iceBase += float3(0.95f, 0.68f, 0.28f) * reflTree  * (0.35f + 0.25f * ripple);
        iceBase += float3(1.00f, 0.56f, 0.18f) * reflCabin * (0.40f + 0.20f * ripple) * hearthFlicker;
        iceBase += float3(0.55f, 0.72f, 0.96f) * reflMoon  * 0.28f;

        col = lerp(col, iceBase, pondMask * 0.82f);
    }

    // =========================================================================
    // 6. FOREGROUND FRAMING PINE SILHOUETTES (LEFT & RIGHT COZY DEPTH)
    // =========================================================================
    float2 fgP = p + mOff * float2(0.13f, 0.045f);
    float fgSway = sin(time * 1.25f + 0.8f) * 0.010f * windGust;
    float fgTrees = 0.0f;
    fgTrees = max(fgTrees, pineTreeMask(fgP - float2(-0.48f * aspect, -0.04f), 0.56f, 0.22f, fgSway));
    fgTrees = max(fgTrees, pineTreeMask(fgP - float2(-0.37f * aspect, -0.05f), 0.36f, 0.14f, fgSway * 0.8f));
    fgTrees = max(fgTrees, pineTreeMask(fgP - float2( 0.49f * aspect, -0.04f), 0.58f, 0.23f, fgSway * 1.1f));
    fgTrees = max(fgTrees, pineTreeMask(fgP - float2( 0.39f * aspect, -0.06f), 0.34f, 0.13f, fgSway * 0.7f));
    col = lerp(col, float3(0.010f, 0.022f, 0.045f), fgTrees * 0.94f);

    // =========================================================================
    // 7. 5-LAYER VOLUMETRIC PARALLAX SNOWFALL (CRISP FAR -> DREAMY BOKEH NEAR!)
    // =========================================================================
    float2 snowP1 = p + mOff * float2(0.04f, 0.02f);
    float2 snowP2 = p + mOff * float2(0.07f, 0.03f);
    float2 snowP3 = p + mOff * float2(0.11f, 0.05f);
    float2 snowP4 = p + mOff * float2(0.16f, 0.07f);
    float2 snowP5 = p + mOff * float2(0.22f, 0.10f);

    float sFar1 = snowBokehLayer(snowP1, 24.0f, 0.65f, 0.24f, 0.04f, 0.60f, time, 11.3f);
    float sFar2 = snowBokehLayer(snowP2, 16.0f, 0.95f, 0.36f, 0.05f, 0.72f, time, 37.9f);
    float sMid  = snowBokehLayer(snowP3, 10.5f, 1.35f, 0.54f, 0.06f, 0.85f, time, 71.5f);
    float sNear = snowBokehLayer(snowP4,  6.2f, 1.85f, 0.78f, 0.10f, 1.05f, time, 113.1f);
    float sLens = snowBokehLayer(snowP5,  3.6f, 2.35f, 1.05f, 0.16f, 1.30f, time, 197.7f);

    // Snowflakes pick up warm golden light when drifting near the Christmas tree & cabin!
    float warmZone = saturate(
        exp(-length((p - float2(treePos.x, treePos.y + 0.15f)) * 2.6f)) * 0.9f
      + exp(-length((p - float2(cabinPos.x, cabinPos.y + 0.08f)) * 2.8f)) * 0.85f
    );
    float3 snowCool = float3(0.84f, 0.92f, 1.00f);
    float3 snowWarm = float3(1.00f, 0.88f, 0.68f);
    float3 snowTint = lerp(snowCool, snowWarm, warmZone * 0.65f);

    col += snowCool * sFar1 * 0.32f;
    col += snowCool * sFar2 * 0.44f;
    col += snowTint * sMid  * 0.58f;
    col += snowTint * sNear * 0.52f;
    col += snowTint * sLens * 0.32f; // soft foreground camera-lens bokeh flakes

    // =========================================================================
    // 8. COZY CINEMATIC VIGNETTE & ACES FILMIC TONE MAPPING
    // =========================================================================
    float vignette = 1.0f - dot((uv - 0.5f) * 1.15f, (uv - 0.5f) * 1.15f);
    col *= saturate(vignette + 0.38f);

    // ACES filmic tone mapping (keeps golden lights glowing warmly without harsh clipping)
    col = (col * (2.51f * col + 0.03f)) / (col * (2.43f * col + 0.59f) + 0.14f);
    col = pow(saturate(col), 1.0f / 2.2f);

    return float4(col, 1.0f);
}
