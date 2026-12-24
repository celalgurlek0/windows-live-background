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

float hash21(float2 p) {
    p = frac(p * float2(123.34f, 456.21f));
    p += dot(p, p + 45.32f);
    return frac(p.x * p.y);
}

float noise2D(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0f - 2.0f * f);

    float a = hash21(i + float2(0.0f, 0.0f));
    float b = hash21(i + float2(1.0f, 0.0f));
    float c = hash21(i + float2(0.0f, 1.0f));
    float d = hash21(i + float2(1.0f, 1.0f));

    return lerp(lerp(a, b, u.x), lerp(c, d, u.x), u.y);
}

float fbm(float2 p) {
    float value = 0.0f;
    float amp = 0.5f;
    float2x2 rot = float2x2(0.80f, -0.60f, 0.60f, 0.80f);
    for (int i = 0; i < 5; ++i) {
        value += amp * noise2D(p);
        p = mul(rot, p) * 2.03f + float2(17.1f, 31.7f);
        amp *= 0.5f;
    }
    return value;
}

float starLayer(float2 uv, float scale, float t) {
    float2 gv = frac(uv * scale) - 0.5f;
    float2 id = floor(uv * scale);
    float rnd = hash21(id);

    if (rnd < 0.965f) {
        return 0.0f;
    }

    float2 offset = float2(hash21(id + 11.3f), hash21(id + 27.9f)) - 0.5f;
    float dist = length(gv - offset * 0.65f);
    float twinkle = 0.65f + 0.35f * sin(t * (1.5f + rnd * 4.0f) + rnd * 60.0f);
    float star = smoothstep(0.08f, 0.0f, dist) * twinkle;
    return star;
}

float4 PSMain(VSOutput input) : SV_TARGET {
    float2 uv = float2(input.uv.x, 1.0f - input.uv.y);
    float aspect = resolution.x / max(resolution.y, 1.0f);

    float2 mouseOffset = (mouse - 0.5f) * 0.14f;
    float2 p = (uv - 0.5f) * float2(aspect, 1.0f);

    // Deep midnight sky gradient
    float3 skyBottom = float3(0.015f, 0.032f, 0.068f);
    float3 skyMid    = float3(0.020f, 0.050f, 0.110f);
    float3 skyTop    = float3(0.008f, 0.015f, 0.042f);
    float3 col = lerp(skyBottom, skyMid, smoothstep(0.0f, 0.48f, uv.y));
    col = lerp(col, skyTop, smoothstep(0.45f, 1.0f, uv.y));

    // Subtle stars in upper sky
    float2 starUv = (p + mouseOffset * 0.15f);
    float stars = starLayer(starUv, 26.0f, time) * 0.9f
                + starLayer(starUv + float2(3.7f, 1.9f), 48.0f, time * 0.8f) * 0.55f;
    stars *= smoothstep(0.18f, 0.85f, uv.y);
    col += stars * float3(0.78f, 0.88f, 1.0f);

    // Layered volumetric aurora curtains
    float3 auroraAccum = float3(0.0f, 0.0f, 0.0f);
    float t = time * 0.22f;

    [unroll]
    for (int i = 0; i < 4; ++i) {
        float fi = (float)i;
        float depth = 1.0f + fi * 0.35f;
        float2 ap = p + mouseOffset * (0.35f / depth);

        float wave = sin(ap.x * (1.8f + fi * 0.45f) + t * (1.1f + fi * 0.25f) + fi * 2.1f) * 0.14f;
        wave += cos(ap.x * (3.1f - fi * 0.3f) - t * 0.85f + fi) * 0.06f;

        float n = fbm(float2(ap.x * (1.5f + fi * 0.3f) + t * 0.45f, fi * 3.7f + t * 0.18f));
        float bandY = ap.y - (-0.06f + fi * 0.075f) - wave - (n - 0.5f) * 0.24f;

        // Vertical curtain stretch: sharp bottom edge, soft upward fade
        float lowerEdge = smoothstep(-0.08f, 0.02f, bandY);
        float upperFade = exp(-max(bandY, 0.0f) * (5.5f - fi * 0.45f));
        float verticalStreaks = 0.55f + 0.45f * noise2D(float2(ap.x * 9.0f + n * 3.0f, t * 0.7f + fi * 5.0f));
        float ribbon = lowerEdge * upperFade * verticalStreaks;

        // Emerald -> Cyan -> Violet-Magenta vertical color shift
        float3 cLow  = float3(0.05f, 0.88f, 0.62f);
        float3 cMid  = float3(0.10f, 0.68f, 0.95f);
        float3 cHigh = float3(0.56f, 0.22f, 0.88f);

        float heightT = saturate(bandY * 2.6f);
        float3 bandCol = lerp(cLow, cMid, smoothstep(0.0f, 0.45f, heightT));
        bandCol = lerp(bandCol, cHigh, smoothstep(0.40f, 1.0f, heightT));

        // Slight hue variation per curtain
        bandCol = lerp(bandCol, float3(0.18f, 0.92f, 0.78f), (i == 0) ? 0.25f : 0.0f);
        bandCol = lerp(bandCol, float3(0.68f, 0.26f, 0.92f), (i == 3) ? 0.35f : 0.0f);

        auroraAccum += bandCol * ribbon * (0.42f / (1.0f + fi * 0.22f));
    }

    // Soft horizon glow reflection
    float horizonGlow = exp(-abs(uv.y - 0.12f) * 6.5f) * 0.22f;
    col += auroraAccum * smoothstep(0.04f, 0.35f, uv.y);
    col += float3(0.04f, 0.28f, 0.30f) * horizonGlow;

    // Gentle distant mountain silhouette at very bottom
    float mHeight = 0.085f
                  + 0.045f * fbm(float2(p.x * 2.2f + mouseOffset.x * 0.4f + 4.0f, 1.2f))
                  + 0.020f * sin(p.x * 3.0f + 1.1f);
    float mountainMask = smoothstep(mHeight + 0.004f, mHeight - 0.003f, uv.y);
    float3 mountainCol = float3(0.007f, 0.014f, 0.028f) + auroraAccum * 0.04f;
    col = lerp(col, mountainCol, mountainMask);

    // Subtle vignette & filmic tone mapping
    float vignette = 1.0f - dot(p * 0.48f, p * 0.48f);
    col *= saturate(vignette + 0.18f);

    // ACES-like soft rolloff so highlights never clip harshly
    col = (col * (2.51f * col + 0.03f)) / (col * (2.43f * col + 0.59f) + 0.14f);
    col = pow(saturate(col), 1.0f / 2.2f);

    return float4(col, 1.0f);
}
