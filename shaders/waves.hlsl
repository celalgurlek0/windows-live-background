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

float4 PSMain(VSOutput input) : SV_TARGET {
    float2 uv = float2(input.uv.x, 1.0f - input.uv.y);
    float aspect = resolution.x / max(resolution.y, 1.0f);
    float2 p = (uv - 0.5f) * float2(aspect, 1.0f);
    float2 mOff = (mouse - 0.5f) * 0.18f;

    // Ultra-clean dark obsidian gradient
    float3 bgTop    = float3(0.018f, 0.024f, 0.048f);
    float3 bgBottom = float3(0.008f, 0.012f, 0.024f);
    float3 col = lerp(bgBottom, bgTop, uv.y);

    // Subtle ambient radial bloom
    float radial = exp(-length(p - mOff * 0.35f) * 1.9f);
    col += float3(0.03f, 0.08f, 0.16f) * radial;

    // Flowing minimalist bioluminescent silk ribbons
    float t = time * 0.55f;

    [unroll]
    for (int i = 0; i < 6; ++i) {
        float fi = (float)i;
        float phase = fi * 0.85f;
        float freq = 1.6f + fi * 0.32f;
        float speed = 0.75f + fi * 0.14f;

        float2 wp = p + mOff * (0.08f + fi * 0.04f);

        float yWave = 0.0f;
        yWave += sin(wp.x * freq + t * speed + phase) * 0.15f;
        yWave += cos(wp.x * (freq * 0.65f) - t * (speed * 0.7f) + phase * 1.7f) * 0.08f;
        yWave += sin(wp.x * 0.8f + t * 0.3f) * 0.06f;

        float offsetY = (fi - 2.5f) * 0.055f;
        float dist = abs(wp.y - yWave - offsetY);

        // Crisp silk core + soft bioluminescent halo
        float core = 0.0028f / (dist + 0.0035f);
        float halo = exp(-dist * 11.0f) * 0.32f;

        float blend = fi / 5.0f;
        float3 cA = float3(0.05f, 0.82f, 0.95f); // electric cyan
        float3 cB = float3(0.24f, 0.44f, 0.98f); // cobalt blue
        float3 cC = float3(0.68f, 0.24f, 0.92f); // soft violet

        float3 ribbonCol = lerp(cA, cB, smoothstep(0.0f, 0.55f, blend));
        ribbonCol = lerp(ribbonCol, cC, smoothstep(0.45f, 1.0f, blend));

        // Gentle horizontal shimmer
        float shimmer = 0.75f + 0.25f * sin(wp.x * 2.5f - t * 1.4f + fi * 1.3f);
        col += ribbonCol * (core * 0.16f + halo) * shimmer * 0.55f;
    }

    // Subtle vignette & filmic tone map
    float vignette = 1.0f - dot(p * 0.42f, p * 0.42f);
    col *= saturate(vignette + 0.24f);

    col = (col * (2.51f * col + 0.03f)) / (col * (2.43f * col + 0.59f) + 0.14f);
    col = pow(saturate(col), 1.0f / 2.2f);

    return float4(col, 1.0f);
}
