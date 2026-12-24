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
    p = frac(p * float2(234.34f, 435.345f));
    p += dot(p, p + 34.23f);
    return frac(p.x * p.y);
}

float noise2D(float2 p) {
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0f - 2.0f * f);

    return lerp(
        lerp(hash21(i), hash21(i + float2(1.0f, 0.0f)), u.x),
        lerp(hash21(i + float2(0.0f, 1.0f)), hash21(i + float2(1.0f, 1.0f)), u.x),
        u.y
    );
}

float fbm(float2 p) {
    float v = 0.0f;
    float a = 0.5f;
    float2x2 rot = float2x2(0.80f, -0.60f, 0.60f, 0.80f);
    for (int i = 0; i < 6; ++i) {
        v += a * noise2D(p);
        p = mul(rot, p) * 2.02f + float2(13.7f, 9.2f);
        a *= 0.5f;
    }
    return v;
}

float3 starField(float2 p, float scale, float t) {
    float2 gv = frac(p * scale) - 0.5f;
    float2 id = floor(p * scale);
    float n = hash21(id);
    if (n < 0.94f) {
        return float3(0.0f, 0.0f, 0.0f);
    }

    float2 offs = float2(hash21(id + 7.1f), hash21(id + 19.3f)) - 0.5f;
    float d = length(gv - offs * 0.7f);
    float size = lerp(0.035f, 0.095f, frac(n * 37.3f));
    float core = smoothstep(size, 0.0f, d);
    float glow = exp(-d * 18.0f) * 0.35f;
    float twinkle = 0.72f + 0.28f * sin(t * (1.2f + frac(n * 19.0f) * 3.5f) + n * 100.0f);

    float3 tint = lerp(float3(0.70f, 0.82f, 1.0f), float3(1.0f, 0.86f, 0.72f), frac(n * 73.1f));
    return tint * (core + glow) * twinkle;
}

float4 PSMain(VSOutput input) : SV_TARGET {
    float2 uv = float2(input.uv.x, 1.0f - input.uv.y);
    float aspect = resolution.x / max(resolution.y, 1.0f);
    float2 p = (uv - 0.5f) * float2(aspect, 1.0f);
    float2 mOff = (mouse - 0.5f) * 0.16f;

    float t = time * 0.06f;

    // Domain-warped cosmic nebula
    float2 q = float2(
        fbm(p * 1.4f + mOff * 0.4f + float2(t, t * 0.5f)),
        fbm(p * 1.4f + mOff * 0.4f + float2(5.2f - t * 0.6f, 1.3f + t * 0.4f))
    );

    float2 r = float2(
        fbm(p * 2.1f + 2.6f * q + float2(1.7f, 9.2f) + t * 0.5f),
        fbm(p * 2.1f + 2.6f * q + float2(8.3f, 2.8f) - t * 0.4f)
    );

    float f = fbm(p * 1.8f + 2.2f * r);

    // Rich cosmic palette: deep void -> sapphire -> magenta-violet -> warm core dust
    float3 col = float3(0.010f, 0.012f, 0.032f);
    col = lerp(col, float3(0.045f, 0.110f, 0.280f), saturate(f * 1.35f));
    col = lerp(col, float3(0.320f, 0.095f, 0.360f), saturate(length(q) * 0.85f));
    col = lerp(col, float3(0.100f, 0.480f, 0.680f), smoothstep(0.45f, 0.88f, r.x) * 0.65f);
    col += float3(0.85f, 0.42f, 0.25f) * pow(saturate(f * r.y * 1.45f), 3.0f) * 0.55f;

    // Dark cosmic dust lanes for depth
    float dust = smoothstep(0.32f, 0.68f, fbm(p * 2.7f - q * 1.2f + t * 0.2f));
    col *= lerp(0.55f, 1.15f, dust);

    // Multi-layer parallax starfield
    col += starField(p + mOff * 0.12f + float2(t * 0.05f, 0.0f), 16.0f, time) * 0.85f;
    col += starField(p + mOff * 0.24f + float2(t * 0.10f, 0.03f), 28.0f, time * 1.2f) * 0.65f;
    col += starField(p + mOff * 0.40f + float2(t * 0.16f, -0.02f), 46.0f, time * 0.9f) * 0.45f;

    // Vignette & filmic tone map
    float vignette = 1.0f - dot(p * 0.45f, p * 0.45f);
    col *= saturate(vignette + 0.22f);

    col = (col * (2.51f * col + 0.03f)) / (col * (2.43f * col + 0.59f) + 0.14f);
    col = pow(saturate(col), 1.0f / 2.2f);

    return float4(col, 1.0f);
}
