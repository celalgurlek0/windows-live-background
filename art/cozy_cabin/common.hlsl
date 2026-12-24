// Shared helpers: constants from the renderer, random numbers, noise, SDF shapes.

cbuffer RenderConstants : register(b0)
{
    float2 g_resolution;
    uint   g_frameIndex;
    uint   g_sampleCount;
    float4 g_options;      // x: falling snow outside (1 = on)
};

static const float PI  = 3.14159265;
static const float TAU = 6.28318531;

// ---- Random numbers (per path) ----------------------------------------------
static uint g_seed;

uint pcgHash(uint v)
{
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

float rand()
{
    g_seed = pcgHash(g_seed);
    return float(g_seed >> 8) * (1.0 / 16777216.0);
}

float2 rand2() { return float2(rand(), rand()); }

// ---- Hashes and noise ---------------------------------------------------------
float hash11(float p)
{
    p = frac(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return frac(p);
}

float hash21(float2 p)
{
    float3 p3 = frac(p.xyx * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return frac((p3.x + p3.y) * p3.z);
}

float2 hash22(float2 p)
{
    float3 p3 = frac(p.xyx * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return frac((p3.xx + p3.yz) * p3.zy);
}

float hash31(float3 p3)
{
    p3 = frac(p3 * 0.1031);
    p3 += dot(p3, p3.zyx + 31.32);
    return frac((p3.x + p3.y) * p3.z);
}

float noise2(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return lerp(lerp(hash21(i), hash21(i + float2(1, 0)), u.x),
                lerp(hash21(i + float2(0, 1)), hash21(i + float2(1, 1)), u.x), u.y);
}

float noise3(float3 p)
{
    float3 i = floor(p);
    float3 f = frac(p);
    float3 u = f * f * (3.0 - 2.0 * f);
    float a = lerp(hash31(i),                  hash31(i + float3(1, 0, 0)), u.x);
    float b = lerp(hash31(i + float3(0, 1, 0)), hash31(i + float3(1, 1, 0)), u.x);
    float c = lerp(hash31(i + float3(0, 0, 1)), hash31(i + float3(1, 0, 1)), u.x);
    float d = lerp(hash31(i + float3(0, 1, 1)), hash31(i + float3(1, 1, 1)), u.x);
    return lerp(lerp(a, b, u.y), lerp(c, d, u.y), u.z);
}

float fbm2(float2 p)
{
    float v = 0.0;
    float a = 0.5;
    [unroll] for (int i = 0; i < 4; ++i)
    {
        v += a * noise2(p);
        p = p * 2.03 + 17.1;
        a *= 0.5;
    }
    return v;
}

float fbm3(float3 p)
{
    float v = 0.0;
    float a = 0.5;
    [unroll] for (int i = 0; i < 3; ++i)
    {
        v += a * noise3(p);
        p = p * 2.07 + 11.3;
        a *= 0.5;
    }
    return v;
}

// Voronoi on a plane: x = distance to the cell border, y = cell id hash.
float2 voronoiEdge(float2 p)
{
    float2 ip = floor(p);
    float2 fp = frac(p);
    float2 bestOffset = 0;
    float2 bestCell = 0;
    float best = 8.0;
    [unroll] for (int j = -1; j <= 1; ++j)
    [unroll] for (int i = -1; i <= 1; ++i)
    {
        float2 g = float2(i, j);
        float2 o = g + 0.15 + 0.7 * hash22(ip + g) - fp;
        float d = dot(o, o);
        if (d < best) { best = d; bestOffset = o; bestCell = ip + g; }
    }
    float edge = 8.0;
    [unroll] for (int j2 = -1; j2 <= 1; ++j2)
    [unroll] for (int i2 = -1; i2 <= 1; ++i2)
    {
        float2 g = float2(i2, j2);
        float2 o = g + 0.15 + 0.7 * hash22(ip + g) - fp;
        float2 diff = o - bestOffset;
        if (dot(diff, diff) > 1e-5)
            edge = min(edge, dot(0.5 * (bestOffset + o), normalize(diff)));
    }
    return float2(edge, hash21(bestCell));
}

// ---- SDF primitives ---------------------------------------------------------------
float sdBox(float3 p, float3 b)
{
    float3 q = abs(p) - b;
    return length(max(q, 0.0)) + min(max(q.x, max(q.y, q.z)), 0.0);
}

float sdRoundBox(float3 p, float3 b, float r)
{
    return sdBox(p, b - r) - r;
}

float sdBox2(float2 p, float2 b)
{
    float2 q = abs(p) - b;
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
}

// cylinder along y, centered at the origin
float sdCylinder(float3 p, float halfHeight, float r)
{
    float2 d = abs(float2(length(p.xz), p.y)) - float2(r, halfHeight);
    return min(max(d.x, d.y), 0.0) + length(max(d, 0.0));
}

float sdCapsule(float3 p, float3 a, float3 b, float r)
{
    float3 pa = p - a;
    float3 ba = b - a;
    float h = saturate(dot(pa, ba) / dot(ba, ba));
    return length(pa - ba * h) - r;
}

float sdEllipsoid(float3 p, float3 r)
{
    float k0 = length(p / r);
    float k1 = length(p / (r * r));
    return k0 * (k0 - 1.0) / max(k1, 1e-6);
}

// torus in the xy plane (axis along z)
float sdTorusZ(float3 p, float R, float r)
{
    return length(float2(length(p.xy) - R, p.z)) - r;
}

float smin(float a, float b, float k)
{
    float h = saturate(0.5 + 0.5 * (b - a) / k);
    return lerp(b, a, h) - k * h * (1.0 - h);
}

float2 rot2(float2 p, float a)
{
    float c = cos(a);
    float s = sin(a);
    return float2(c * p.x - s * p.y, s * p.x + c * p.y);
}

void opU(inout float2 res, float d, float mat)
{
    if (d < res.x) res = float2(d, mat);
}

float luminance(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
