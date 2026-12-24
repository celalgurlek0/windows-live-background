// Offline renderer for the procedural wallpaper scenes in art/.
//
// Progressive path tracing on the GPU: every pass adds one sample per pixel into a
// float render target (additive blending). The image is split into tiles so no
// single draw runs long enough to trigger a GPU timeout. After the last pass the
// HDR result gets bloom, filmic tone mapping, a light vignette and dithering on
// the CPU and is written as PNG.
//
// usage: scene_render <scene.hlsl> <out.png> [--size W H] [--spp N] [--tile N]
//                     [--exposure E] [--bloom B] [--no-snow] [--fx] [--preview] [--crop X Y W H]

#include <windows.h>
#include <d3d11.h>
#include <d3dcompiler.h>
#include <dxgi1_6.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <string>
#include <vector>

using Microsoft::WRL::ComPtr;

// Hint hybrid GPU drivers (NVIDIA Optimus / AMD Switchable) to use the discrete GPU.
extern "C" {
    __declspec(dllexport) DWORD NvOptimusEnablement = 0x00000001;
    __declspec(dllexport) int AmdPowerXpressRequestHighPerformance = 1;
}

namespace {

ComPtr<IDXGIAdapter1> pickHighPerformanceAdapter() {
    ComPtr<IDXGIFactory6> factory6;
    if (SUCCEEDED(CreateDXGIFactory1(IID_PPV_ARGS(&factory6)))) {
        for (UINT i = 0;; ++i) {
            ComPtr<IDXGIAdapter1> adapter;
            if (factory6->EnumAdapterByGpuPreference(
                    i, DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE, IID_PPV_ARGS(&adapter)) == DXGI_ERROR_NOT_FOUND) {
                break;
            }
            DXGI_ADAPTER_DESC1 desc{};
            if (SUCCEEDED(adapter->GetDesc1(&desc)) && (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) == 0) {
                return adapter;
            }
        }
    }

    ComPtr<IDXGIFactory1> factory1;
    ComPtr<IDXGIAdapter1> best;
    SIZE_T bestVram = 0;
    if (SUCCEEDED(CreateDXGIFactory1(IID_PPV_ARGS(&factory1)))) {
        for (UINT i = 0;; ++i) {
            ComPtr<IDXGIAdapter1> adapter;
            if (factory1->EnumAdapters1(i, &adapter) == DXGI_ERROR_NOT_FOUND) {
                break;
            }
            DXGI_ADAPTER_DESC1 desc{};
            if (SUCCEEDED(adapter->GetDesc1(&desc)) && (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) == 0) {
                if (!best || desc.DedicatedVideoMemory > bestVram) {
                    best = adapter;
                    bestVram = desc.DedicatedVideoMemory;
                }
            }
        }
    }
    return best;
}

constexpr char kFullscreenVS[] = R"(
float4 main(uint id : SV_VertexID) : SV_POSITION {
    float2 uv = float2((id << 1) & 2, id & 2);
    return float4(uv * float2(2.0f, -2.0f) + float2(-1.0f, 1.0f), 0.0f, 1.0f);
}
)";

struct alignas(16) RenderConstants {
    float resolution[2];
    uint32_t frameIndex;
    uint32_t sampleCount;
    float options[4];
};
static_assert(sizeof(RenderConstants) == 32, "must match the HLSL cbuffer");

struct Settings {
    std::wstring scenePath;
    std::wstring outPath;
    UINT width = 2560;
    UINT height = 1600;
    UINT spp = 256;
    UINT tile = 160;
    UINT coolMs = 0; // optional per-pass sleep (ms) to keep GPU cool and desktop silky-smooth
    float exposure = 1.0f;
    float bloom = 1.0f;
    bool snow = true;
    bool fx = false; // write the effect map instead of the image
    UINT cropX = 0, cropY = 0, cropW = 0, cropH = 0; // optional region (for quick detail checks)
};

void printUsage() {
    std::fprintf(stderr,
        "usage: scene_render <scene.hlsl> <out.png> [--size W H] [--spp N] [--tile N] [--cool MS]\n"
        "                    [--exposure E] [--bloom B] [--no-snow] [--fx] [--preview] [--crop X Y W H]\n");
}

bool parseArgs(int argc, wchar_t** argv, Settings& s) {
    if (argc < 3) {
        return false;
    }
    s.scenePath = argv[1];
    s.outPath = argv[2];
    for (int i = 3; i < argc; ++i) {
        const std::wstring a = argv[i];
        if (a == L"--size" && i + 2 < argc) {
            s.width = static_cast<UINT>(_wtoi(argv[++i]));
            s.height = static_cast<UINT>(_wtoi(argv[++i]));
        } else if (a == L"--spp" && i + 1 < argc) {
            s.spp = static_cast<UINT>(_wtoi(argv[++i]));
        } else if (a == L"--tile" && i + 1 < argc) {
            s.tile = static_cast<UINT>(_wtoi(argv[++i]));
        } else if (a == L"--cool" && i + 1 < argc) {
            s.coolMs = static_cast<UINT>(_wtoi(argv[++i]));
        } else if (a == L"--exposure" && i + 1 < argc) {
            s.exposure = static_cast<float>(_wtof(argv[++i]));
        } else if (a == L"--bloom" && i + 1 < argc) {
            s.bloom = static_cast<float>(_wtof(argv[++i]));
        } else if (a == L"--crop" && i + 4 < argc) {
            s.cropX = static_cast<UINT>(_wtoi(argv[++i]));
            s.cropY = static_cast<UINT>(_wtoi(argv[++i]));
            s.cropW = static_cast<UINT>(_wtoi(argv[++i]));
            s.cropH = static_cast<UINT>(_wtoi(argv[++i]));
        } else if (a == L"--fx") {
            s.fx = true;
        } else if (a == L"--no-snow") {
            s.snow = false;
        } else if (a == L"--preview") {
            s.width = 960;
            s.height = 600;
            s.spp = 48;
        } else {
            std::fwprintf(stderr, L"unknown option: %ls\n", a.c_str());
            return false;
        }
    }
    if (s.cropW == 0 || s.cropH == 0) {
        s.cropX = 0;
        s.cropY = 0;
        s.cropW = s.width;
        s.cropH = s.height;
    }
    return s.width > 0 && s.height > 0 && s.spp > 0 && s.tile > 0 &&
           s.cropX + s.cropW <= s.width && s.cropY + s.cropH <= s.height;
}

bool compileScene(const std::wstring& path, ComPtr<ID3DBlob>& out) {
    ComPtr<ID3DBlob> errors;
    const HRESULT hr = D3DCompileFromFile(
        path.c_str(), nullptr, D3D_COMPILE_STANDARD_FILE_INCLUDE, "PSMain", "ps_5_0",
        D3DCOMPILE_ENABLE_STRICTNESS | D3DCOMPILE_OPTIMIZATION_LEVEL3, 0,
        out.GetAddressOf(), errors.GetAddressOf());
    if (errors) {
        std::fprintf(stderr, "%s\n", static_cast<const char*>(errors->GetBufferPointer()));
    }
    return SUCCEEDED(hr);
}

bool compileVertexShader(ComPtr<ID3DBlob>& out) {
    ComPtr<ID3DBlob> errors;
    const HRESULT hr = D3DCompile(
        kFullscreenVS, sizeof(kFullscreenVS) - 1, "fullscreen_vs", nullptr, nullptr,
        "main", "vs_5_0", 0, 0, out.GetAddressOf(), errors.GetAddressOf());
    if (errors) {
        std::fprintf(stderr, "%s\n", static_cast<const char*>(errors->GetBufferPointer()));
    }
    return SUCCEEDED(hr);
}

// ----------------------------------------------------------------------------
// Post processing (CPU)
// ----------------------------------------------------------------------------
struct Image {
    int w = 0;
    int h = 0;
    std::vector<float> px; // RGB

    float* at(int x, int y) { return &px[(static_cast<size_t>(y) * w + x) * 3]; }
    const float* at(int x, int y) const { return &px[(static_cast<size_t>(y) * w + x) * 3]; }
};

Image downsample(const Image& src, int factor) {
    Image dst;
    dst.w = std::max(1, src.w / factor);
    dst.h = std::max(1, src.h / factor);
    dst.px.assign(static_cast<size_t>(dst.w) * dst.h * 3, 0.0f);
    const float norm = 1.0f / static_cast<float>(factor * factor);
    for (int y = 0; y < dst.h; ++y) {
        for (int x = 0; x < dst.w; ++x) {
            float* d = dst.at(x, y);
            for (int j = 0; j < factor; ++j) {
                for (int i = 0; i < factor; ++i) {
                    const float* s = src.at(std::min(x * factor + i, src.w - 1), std::min(y * factor + j, src.h - 1));
                    d[0] += s[0];
                    d[1] += s[1];
                    d[2] += s[2];
                }
            }
            d[0] *= norm;
            d[1] *= norm;
            d[2] *= norm;
        }
    }
    return dst;
}

void gaussianBlur(Image& img, float sigma) {
    const int radius = std::max(1, static_cast<int>(std::ceil(sigma * 3.0f)));
    std::vector<float> kernel(static_cast<size_t>(radius) * 2 + 1);
    float sum = 0.0f;
    for (int i = -radius; i <= radius; ++i) {
        const float v = std::exp(-0.5f * static_cast<float>(i * i) / (sigma * sigma));
        kernel[static_cast<size_t>(i + radius)] = v;
        sum += v;
    }
    for (float& v : kernel) {
        v /= sum;
    }

    Image tmp = img;
    for (int pass = 0; pass < 2; ++pass) {
        const Image& src = (pass == 0) ? img : tmp;
        Image& dst = (pass == 0) ? tmp : img;
        for (int y = 0; y < img.h; ++y) {
            for (int x = 0; x < img.w; ++x) {
                float acc[3] = { 0.0f, 0.0f, 0.0f };
                for (int k = -radius; k <= radius; ++k) {
                    const int sx = (pass == 0) ? std::clamp(x + k, 0, img.w - 1) : x;
                    const int sy = (pass == 0) ? y : std::clamp(y + k, 0, img.h - 1);
                    const float* s = src.at(sx, sy);
                    const float wgt = kernel[static_cast<size_t>(k + radius)];
                    acc[0] += s[0] * wgt;
                    acc[1] += s[1] * wgt;
                    acc[2] += s[2] * wgt;
                }
                float* d = dst.at(x, y);
                d[0] = acc[0];
                d[1] = acc[1];
                d[2] = acc[2];
            }
        }
    }
}

void sampleBilinear(const Image& img, float u, float v, float out[3]) {
    const float fx = std::clamp(u * img.w - 0.5f, 0.0f, static_cast<float>(img.w - 1));
    const float fy = std::clamp(v * img.h - 0.5f, 0.0f, static_cast<float>(img.h - 1));
    const int x0 = static_cast<int>(fx);
    const int y0 = static_cast<int>(fy);
    const int x1 = std::min(x0 + 1, img.w - 1);
    const int y1 = std::min(y0 + 1, img.h - 1);
    const float tx = fx - x0;
    const float ty = fy - y0;
    for (int c = 0; c < 3; ++c) {
        const float a = img.at(x0, y0)[c] * (1.0f - tx) + img.at(x1, y0)[c] * tx;
        const float b = img.at(x0, y1)[c] * (1.0f - tx) + img.at(x1, y1)[c] * tx;
        out[c] = a * (1.0f - ty) + b * ty;
    }
}

float acesFilm(float x) {
    return std::clamp((x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f), 0.0f, 1.0f);
}

float linearToSrgb(float x) {
    return (x <= 0.0031308f) ? 12.92f * x : 1.055f * std::pow(x, 1.0f / 2.4f) - 0.055f;
}

float ditherNoise(int x, int y) {
    uint32_t h = static_cast<uint32_t>(x) * 374761393u + static_cast<uint32_t>(y) * 668265263u;
    h = (h ^ (h >> 13)) * 1274126177u;
    h ^= h >> 16;
    return static_cast<float>(h & 0xFFFFu) / 65535.0f - 0.5f;
}

std::vector<BYTE> finishImage(const Image& hdr, const Settings& s) {
    // Two bloom levels: a tight glow around lights and a wide, soft halo.
    Image tight = downsample(hdr, 4);
    Image wide = downsample(tight, 4);
    gaussianBlur(tight, std::max(1.0f, tight.w * 0.004f));
    gaussianBlur(wide, std::max(1.0f, wide.w * 0.012f));

    std::vector<BYTE> bgra(static_cast<size_t>(hdr.w) * hdr.h * 4);
    const float aspect = static_cast<float>(hdr.w) / static_cast<float>(hdr.h);
    for (int y = 0; y < hdr.h; ++y) {
        for (int x = 0; x < hdr.w; ++x) {
            const float u = (x + 0.5f) / hdr.w;
            const float v = (y + 0.5f) / hdr.h;
            float a[3];
            float b[3];
            sampleBilinear(tight, u, v, a);
            sampleBilinear(wide, u, v, b);
            const float* c = hdr.at(x, y);

            const float du = (u - 0.5f) * aspect;
            const float dv = v - 0.5f;
            const float vignette = 1.0f - 0.28f * std::min(1.0f, (du * du + dv * dv) * 1.2f);

            BYTE* out = &bgra[(static_cast<size_t>(y) * hdr.w + x) * 4];
            for (int ch = 0; ch < 3; ++ch) {
                float val = c[ch] + s.bloom * (0.045f * a[ch] + 0.035f * b[ch]);
                val = acesFilm(val * s.exposure * vignette);
                val = linearToSrgb(val) * 255.0f + ditherNoise(x * 3 + ch, y);
                out[2 - ch] = static_cast<BYTE>(std::clamp(val + 0.5f, 0.0f, 255.0f));
            }
            out[3] = 255;
        }
    }
    return bgra;
}

// Effect map for the live wallpaper: R = outdoors seen through the glass,
// G = share of fire/candle light, B = share of fairy light. The shares are
// blurred a little so leftover sampling noise does not shimmer when animated.
std::vector<BYTE> encodeEffectMap(const Image& fxImage) {
    Image shares = fxImage;
    gaussianBlur(shares, 1.5f);
    std::vector<BYTE> bgra(static_cast<size_t>(fxImage.w) * fxImage.h * 4);
    for (int y = 0; y < fxImage.h; ++y) {
        for (int x = 0; x < fxImage.w; ++x) {
            BYTE* out = &bgra[(static_cast<size_t>(y) * fxImage.w + x) * 4];
            const float outside = fxImage.at(x, y)[0];
            const float* sh = shares.at(x, y);
            out[2] = static_cast<BYTE>(std::clamp(outside, 0.0f, 1.0f) * 255.0f + 0.5f);
            out[1] = static_cast<BYTE>(std::clamp(sh[1], 0.0f, 1.0f) * 255.0f + 0.5f);
            out[0] = static_cast<BYTE>(std::clamp(sh[2], 0.0f, 1.0f) * 255.0f + 0.5f);
            out[3] = 255;
        }
    }
    return bgra;
}

bool savePng(const std::wstring& path, const std::vector<BYTE>& bgra, UINT w, UINT h) {
    ComPtr<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) {
        return false;
    }
    ComPtr<IWICStream> stream;
    if (FAILED(factory->CreateStream(&stream)) || FAILED(stream->InitializeFromFilename(path.c_str(), GENERIC_WRITE))) {
        return false;
    }
    ComPtr<IWICBitmapEncoder> encoder;
    if (FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
        FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) {
        return false;
    }
    ComPtr<IWICBitmapFrameEncode> frame;
    if (FAILED(encoder->CreateNewFrame(&frame, nullptr)) || FAILED(frame->Initialize(nullptr))) {
        return false;
    }
    frame->SetSize(w, h);
    WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
    frame->SetPixelFormat(&format);
    if (format != GUID_WICPixelFormat32bppBGRA) {
        return false;
    }
    const UINT stride = w * 4;
    if (FAILED(frame->WritePixels(h, stride, stride * h, const_cast<BYTE*>(bgra.data())))) {
        return false;
    }
    return SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit());
}

} // namespace

int wmain(int argc, wchar_t** argv) {
    Settings s;
    if (!parseArgs(argc, argv, s)) {
        printUsage();
        return 2;
    }

    if (FAILED(CoInitializeEx(nullptr, COINIT_MULTITHREADED))) {
        return 1;
    }

    ComPtr<ID3D11Device> device;
    ComPtr<ID3D11DeviceContext> ctx;
    ComPtr<IDXGIAdapter1> adapter = pickHighPerformanceAdapter();
    if (adapter) {
        DXGI_ADAPTER_DESC1 desc{};
        if (SUCCEEDED(adapter->GetDesc1(&desc))) {
            std::wprintf(L"Using GPU: %ls (%zu MB VRAM)\n",
                         desc.Description,
                         static_cast<size_t>(desc.DedicatedVideoMemory / (1024 * 1024)));
        }
    }

    const HRESULT devHr = adapter
        ? D3D11CreateDevice(adapter.Get(), D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0,
                            D3D11_SDK_VERSION, &device, nullptr, &ctx)
        : D3D11CreateDevice(nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr, 0, nullptr, 0,
                            D3D11_SDK_VERSION, &device, nullptr, &ctx);
    if (FAILED(devHr)) {
        std::fprintf(stderr, "D3D11CreateDevice failed\n");
        return 1;
    }

    using Clock = std::chrono::steady_clock;
    auto t0 = Clock::now();
    ComPtr<ID3DBlob> vsBlob;
    ComPtr<ID3DBlob> psBlob;
    if (!compileVertexShader(vsBlob) || !compileScene(s.scenePath, psBlob)) {
        std::fprintf(stderr, "shader compilation failed\n");
        return 1;
    }
    std::printf("Shader compiled in %.1f s\n", std::chrono::duration<double>(Clock::now() - t0).count());

    ComPtr<ID3D11VertexShader> vs;
    ComPtr<ID3D11PixelShader> ps;
    device->CreateVertexShader(vsBlob->GetBufferPointer(), vsBlob->GetBufferSize(), nullptr, &vs);
    device->CreatePixelShader(psBlob->GetBufferPointer(), psBlob->GetBufferSize(), nullptr, &ps);

    D3D11_TEXTURE2D_DESC td{};
    td.Width = s.width;
    td.Height = s.height;
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = DXGI_FORMAT_R32G32B32A32_FLOAT;
    td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_DEFAULT;
    td.BindFlags = D3D11_BIND_RENDER_TARGET;
    ComPtr<ID3D11Texture2D> accum;
    if (FAILED(device->CreateTexture2D(&td, nullptr, &accum))) {
        std::fprintf(stderr, "could not create the %ux%u accumulation target\n", s.width, s.height);
        return 1;
    }
    ComPtr<ID3D11RenderTargetView> rtv;
    device->CreateRenderTargetView(accum.Get(), nullptr, &rtv);

    td.Usage = D3D11_USAGE_STAGING;
    td.BindFlags = 0;
    td.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    ComPtr<ID3D11Texture2D> staging;
    device->CreateTexture2D(&td, nullptr, &staging);

    D3D11_BUFFER_DESC bd{};
    bd.ByteWidth = sizeof(RenderConstants);
    bd.Usage = D3D11_USAGE_DYNAMIC;
    bd.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    bd.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;
    ComPtr<ID3D11Buffer> cb;
    device->CreateBuffer(&bd, nullptr, &cb);

    D3D11_BLEND_DESC blend{};
    blend.RenderTarget[0].BlendEnable = TRUE;
    blend.RenderTarget[0].SrcBlend = D3D11_BLEND_ONE;
    blend.RenderTarget[0].DestBlend = D3D11_BLEND_ONE;
    blend.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
    blend.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE;
    blend.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_ONE;
    blend.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
    blend.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
    ComPtr<ID3D11BlendState> additive;
    device->CreateBlendState(&blend, &additive);

    D3D11_RASTERIZER_DESC rs{};
    rs.FillMode = D3D11_FILL_SOLID;
    rs.CullMode = D3D11_CULL_NONE;
    rs.ScissorEnable = TRUE;
    rs.DepthClipEnable = TRUE;
    ComPtr<ID3D11RasterizerState> scissorState;
    device->CreateRasterizerState(&rs, &scissorState);

    D3D11_QUERY_DESC qd{ D3D11_QUERY_EVENT, 0 };
    ComPtr<ID3D11Query> fence;
    device->CreateQuery(&qd, &fence);

    const float zero[4] = { 0.0f, 0.0f, 0.0f, 0.0f };
    ctx->ClearRenderTargetView(rtv.Get(), zero);

    ID3D11RenderTargetView* rtvs[] = { rtv.Get() };
    ID3D11Buffer* cbs[] = { cb.Get() };
    const D3D11_VIEWPORT viewport{ 0.0f, 0.0f, static_cast<float>(s.width), static_cast<float>(s.height), 0.0f, 1.0f };
    ctx->OMSetRenderTargets(1, rtvs, nullptr);
    ctx->OMSetBlendState(additive.Get(), nullptr, 0xFFFFFFFFu);
    ctx->RSSetState(scissorState.Get());
    ctx->RSSetViewports(1, &viewport);
    ctx->IASetInputLayout(nullptr);
    ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
    ctx->VSSetShader(vs.Get(), nullptr, 0);
    ctx->PSSetShader(ps.Get(), nullptr, 0);
    ctx->PSSetConstantBuffers(0, 1, cbs);

    std::printf("Rendering %ux%u, %u samples per pixel (tile %u, cool %u ms)...\n",
                s.width, s.height, s.spp, s.tile, s.coolMs);
    std::fflush(stdout);
    t0 = Clock::now();
    const UINT reportEvery = std::max(1u, s.spp / 25u);
    for (UINT pass = 0; pass < s.spp; ++pass) {
        D3D11_MAPPED_SUBRESOURCE mapped{};
        if (SUCCEEDED(ctx->Map(cb.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
            auto* rc = static_cast<RenderConstants*>(mapped.pData);
            rc->resolution[0] = static_cast<float>(s.width);
            rc->resolution[1] = static_cast<float>(s.height);
            rc->frameIndex = pass;
            rc->sampleCount = s.spp;
            rc->options[0] = s.snow ? 1.0f : 0.0f;
            rc->options[1] = s.fx ? 1.0f : 0.0f;
            rc->options[2] = 0.0f;
            rc->options[3] = 0.0f;
            ctx->Unmap(cb.Get(), 0);
        }

        UINT tileIdx = 0;
        for (UINT ty = s.cropY; ty < s.cropY + s.cropH; ty += s.tile) {
            for (UINT tx = s.cropX; tx < s.cropX + s.cropW; tx += s.tile) {
                const D3D11_RECT rect{
                    static_cast<LONG>(tx), static_cast<LONG>(ty),
                    static_cast<LONG>(std::min(tx + s.tile, s.cropX + s.cropW)),
                    static_cast<LONG>(std::min(ty + s.tile, s.cropY + s.cropH))
                };
                ctx->RSSetScissorRects(1, &rect);
                ctx->Draw(3, 0);
                ctx->Flush();
                ++tileIdx;
                // Yield briefly between small tile batches so Windows DWM stays smooth and GPU stays cool.
                if (s.coolMs > 0 && (tileIdx % 4u) == 0u) {
                    Sleep(s.coolMs);
                }
            }
        }

        ctx->End(fence.Get());
        BOOL done = FALSE;
        while (ctx->GetData(fence.Get(), &done, sizeof(done), 0) != S_OK || !done) {
            Sleep(1);
        }
        if (s.coolMs > 0) {
            Sleep(s.coolMs * 2u);
        }
        if (FAILED(device->GetDeviceRemovedReason())) {
            std::fprintf(stderr, "GPU device was removed (timeout?). Try a smaller --tile, e.g. --tile 128.\n");
            return 1;
        }

        if ((pass + 1) % reportEvery == 0 || pass + 1 == s.spp) {
            const double elapsed = std::chrono::duration<double>(Clock::now() - t0).count();
            const double eta = elapsed / (pass + 1) * (s.spp - pass - 1);
            const UINT pct = (pass + 1) * 100 / s.spp;
            const UINT filled = pct / 5u; // 20-char bar
            char bar[21];
            for (UINT bi = 0; bi < 20u; ++bi) {
                bar[bi] = (bi < filled) ? '#' : '-';
            }
            bar[20] = '\0';
            std::printf("  [%s] %3u%%  (%u/%u spp)  %.1f s elapsed, ~%.0f s left\n",
                        bar, pct, pass + 1, s.spp, elapsed, eta);
            std::fflush(stdout);
        }
    }

    ctx->CopyResource(staging.Get(), accum.Get());
    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(ctx->Map(staging.Get(), 0, D3D11_MAP_READ, 0, &mapped))) {
        std::fprintf(stderr, "readback failed\n");
        return 1;
    }
    Image hdr;
    hdr.w = static_cast<int>(s.cropW);
    hdr.h = static_cast<int>(s.cropH);
    hdr.px.resize(static_cast<size_t>(hdr.w) * hdr.h * 3);
    const float inv = 1.0f / static_cast<float>(s.spp);
    for (int y = 0; y < hdr.h; ++y) {
        const float* row = reinterpret_cast<const float*>(static_cast<const BYTE*>(mapped.pData) + static_cast<size_t>(y + s.cropY) * mapped.RowPitch) + s.cropX * 4;
        for (int x = 0; x < hdr.w; ++x) {
            float* d = hdr.at(x, y);
            const float total = row[x * 4 + 3] * inv;
            d[0] = row[x * 4 + 0] * inv;
            d[1] = row[x * 4 + 1] * inv;
            d[2] = row[x * 4 + 2] * inv;
            if (s.fx) {
                // outdoors coverage stays as is; light amounts become shares of the pixel's brightness
                d[1] = (total > 1e-5f) ? d[1] / total : 0.0f;
                d[2] = (total > 1e-5f) ? d[2] / total : 0.0f;
            }
        }
    }
    ctx->Unmap(staging.Get(), 0);

    const std::vector<BYTE> bgra = s.fx ? encodeEffectMap(hdr) : finishImage(hdr, s);

    const std::filesystem::path outDir = std::filesystem::path(s.outPath).parent_path();
    if (!outDir.empty()) {
        std::error_code ec;
        std::filesystem::create_directories(outDir, ec);
    }
    if (!savePng(s.outPath, bgra, s.cropW, s.cropH)) {
        std::fwprintf(stderr, L"could not write %ls\n", s.outPath.c_str());
        return 1;
    }
    std::wprintf(L"Saved %ls\n", s.outPath.c_str());
    CoUninitialize();
    return 0;
}
