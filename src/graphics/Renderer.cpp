#include "graphics/Renderer.hpp"

#include <d3dcompiler.h>
#include <wincodec.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <iostream>
#include <vector>

namespace graphics {

namespace {

struct alignas(16) FrameConstants {
    float time;
    float deltaTime;
    float resolution[2];
    float mouse[2];
    float padding[2];
    float interactive0[4];
    float interactive1[4];
    float interactive2[4];
    float interactive3[4];
};

static_assert(sizeof(FrameConstants) == 96, "FrameConstants must be 16-byte aligned");

bool compileShaderFromFile(
    const std::wstring& path,
    const char* entryPoint,
    const char* target,
    Microsoft::WRL::ComPtr<ID3DBlob>& outBlob
) {
    UINT compileFlags = D3DCOMPILE_ENABLE_STRICTNESS;
#if defined(_DEBUG)
    compileFlags |= D3DCOMPILE_DEBUG | D3DCOMPILE_SKIP_OPTIMIZATION;
#else
    compileFlags |= D3DCOMPILE_OPTIMIZATION_LEVEL3;
#endif

    Microsoft::WRL::ComPtr<ID3DBlob> errorBlob;
    HRESULT hr = D3DCompileFromFile(
        path.c_str(),
        nullptr,
        D3D_COMPILE_STANDARD_FILE_INCLUDE,
        entryPoint,
        target,
        compileFlags,
        0,
        outBlob.GetAddressOf(),
        errorBlob.GetAddressOf()
    );

    if (FAILED(hr)) {
        if (errorBlob) {
            std::cerr << "[Shader Compile Error - " << entryPoint << "]\n"
                      << static_cast<const char*>(errorBlob->GetBufferPointer()) << '\n';
        } else {
            std::cerr << "[Shader Load Error] Could not open or compile shader ("
                      << entryPoint << "), HRESULT=0x" << std::hex << hr << std::dec << '\n';
        }
        return false;
    }

    return true;
}

} // namespace

Renderer::~Renderer() {
    shutdown();
}

bool Renderer::initialize(HWND windowHandle) {
    shutdown();

    RECT clientRect{};
    GetClientRect(windowHandle, &clientRect);
    const UINT initialWidth = static_cast<UINT>(std::max<LONG>(1, clientRect.right - clientRect.left));
    const UINT initialHeight = static_cast<UINT>(std::max<LONG>(1, clientRect.bottom - clientRect.top));

    UINT createFlags = 0;
#if defined(_DEBUG)
    createFlags |= D3D11_CREATE_DEVICE_DEBUG;
#endif

    auto tryCreate = [&](DXGI_SWAP_EFFECT swapEffect, UINT bufferCount, UINT flags) -> HRESULT {
        DXGI_SWAP_CHAIN_DESC desc{};
        desc.BufferCount = bufferCount;
        desc.BufferDesc.Width = initialWidth;
        desc.BufferDesc.Height = initialHeight;
        desc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        desc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.OutputWindow = windowHandle;
        desc.SampleDesc.Count = 1;
        desc.SampleDesc.Quality = 0;
        desc.Windowed = TRUE;
        desc.SwapEffect = swapEffect;

        return D3D11CreateDeviceAndSwapChain(
            nullptr,
            D3D_DRIVER_TYPE_HARDWARE,
            nullptr,
            flags,
            nullptr,
            0,
            D3D11_SDK_VERSION,
            &desc,
            swapChain.GetAddressOf(),
            device.GetAddressOf(),
            nullptr,
            context.GetAddressOf()
        );
    };

    HRESULT hr = tryCreate(DXGI_SWAP_EFFECT_FLIP_DISCARD, 2, createFlags);
    if (FAILED(hr) && (createFlags & D3D11_CREATE_DEVICE_DEBUG) != 0) {
        createFlags &= ~D3D11_CREATE_DEVICE_DEBUG;
        hr = tryCreate(DXGI_SWAP_EFFECT_FLIP_DISCARD, 2, createFlags);
    }
    if (FAILED(hr)) {
        hr = tryCreate(DXGI_SWAP_EFFECT_DISCARD, 1, createFlags);
    }
    if (FAILED(hr)) {
        shutdown();
        return false;
    }

    if (!createRenderTarget() || !createConstantBuffer()) {
        shutdown();
        return false;
    }

    return true;
}

bool Renderer::createRenderTarget() {
    Microsoft::WRL::ComPtr<ID3D11Texture2D> backBuffer;
    HRESULT hr = swapChain->GetBuffer(
        0,
        __uuidof(ID3D11Texture2D),
        reinterpret_cast<void**>(backBuffer.GetAddressOf())
    );
    if (FAILED(hr)) {
        return false;
    }

    D3D11_TEXTURE2D_DESC backBufferDesc{};
    backBuffer->GetDesc(&backBufferDesc);
    viewportWidth = std::max<UINT>(1, backBufferDesc.Width);
    viewportHeight = std::max<UINT>(1, backBufferDesc.Height);

    hr = device->CreateRenderTargetView(
        backBuffer.Get(),
        nullptr,
        renderTarget.GetAddressOf()
    );
    return SUCCEEDED(hr);
}

bool Renderer::createConstantBuffer() {
    D3D11_BUFFER_DESC cbDesc{};
    cbDesc.ByteWidth = sizeof(FrameConstants);
    cbDesc.Usage = D3D11_USAGE_DYNAMIC;
    cbDesc.BindFlags = D3D11_BIND_CONSTANT_BUFFER;
    cbDesc.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;

    HRESULT hr = device->CreateBuffer(&cbDesc, nullptr, constantBuffer.GetAddressOf());
    return SUCCEEDED(hr);
}

bool Renderer::loadShader(const std::wstring& shaderPath) {
    if (!device) {
        return false;
    }

    Microsoft::WRL::ComPtr<ID3DBlob> vsBlob;
    Microsoft::WRL::ComPtr<ID3DBlob> psBlob;

    if (!compileShaderFromFile(shaderPath, "VSMain", "vs_5_0", vsBlob)) {
        return false;
    }
    if (!compileShaderFromFile(shaderPath, "PSMain", "ps_5_0", psBlob)) {
        return false;
    }

    Microsoft::WRL::ComPtr<ID3D11VertexShader> newVS;
    Microsoft::WRL::ComPtr<ID3D11PixelShader> newPS;

    if (FAILED(device->CreateVertexShader(
            vsBlob->GetBufferPointer(),
            vsBlob->GetBufferSize(),
            nullptr,
            newVS.GetAddressOf()))) {
        return false;
    }

    if (FAILED(device->CreatePixelShader(
            psBlob->GetBufferPointer(),
            psBlob->GetBufferSize(),
            nullptr,
            newPS.GetAddressOf()))) {
        return false;
    }

    vertexShader = std::move(newVS);
    pixelShader = std::move(newPS);
    return true;
}

bool Renderer::loadImage(const std::wstring& imagePath, UINT slot) {
    if (!device || !context || slot >= kImageSlots) {
        return false;
    }

    // WIC needs COM on this thread; balance the call only if we initialized it here.
    const HRESULT coHr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    const bool coInitialized = SUCCEEDED(coHr);

    UINT width = 0;
    UINT height = 0;
    std::vector<BYTE> pixels;
    {
        Microsoft::WRL::ComPtr<IWICImagingFactory> factory;
        Microsoft::WRL::ComPtr<IWICBitmapDecoder> decoder;
        Microsoft::WRL::ComPtr<IWICBitmapFrameDecode> frame;
        Microsoft::WRL::ComPtr<IWICFormatConverter> converter;
        HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
        if (SUCCEEDED(hr)) {
            hr = factory->CreateDecoderFromFilename(imagePath.c_str(), nullptr, GENERIC_READ,
                                                    WICDecodeMetadataCacheOnDemand, &decoder);
        }
        if (SUCCEEDED(hr)) {
            hr = decoder->GetFrame(0, &frame);
        }
        if (SUCCEEDED(hr)) {
            hr = factory->CreateFormatConverter(&converter);
        }
        if (SUCCEEDED(hr)) {
            hr = converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppRGBA, WICBitmapDitherTypeNone,
                                       nullptr, 0.0, WICBitmapPaletteTypeCustom);
        }
        if (SUCCEEDED(hr)) {
            hr = converter->GetSize(&width, &height);
        }
        if (SUCCEEDED(hr) && width > 0 && height > 0) {
            pixels.resize(static_cast<size_t>(width) * height * 4);
            hr = converter->CopyPixels(nullptr, width * 4, static_cast<UINT>(pixels.size()), pixels.data());
        }
        if (FAILED(hr) || pixels.empty()) {
            pixels.clear();
            std::wcerr << L"[Image Load Error] " << imagePath << L" (HRESULT=0x" << std::hex << hr << std::dec << L")\n";
        }
    }
    if (coInitialized) {
        CoUninitialize();
    }
    if (pixels.empty()) {
        return false;
    }

    // Full mip chain so the image stays crisp when scaled down to the screen.
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = width;
    desc.Height = height;
    desc.MipLevels = 0;
    desc.ArraySize = 1;
    desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    desc.SampleDesc.Count = 1;
    desc.Usage = D3D11_USAGE_DEFAULT;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_RENDER_TARGET;
    desc.MiscFlags = D3D11_RESOURCE_MISC_GENERATE_MIPS;

    Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
    Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> view;
    if (FAILED(device->CreateTexture2D(&desc, nullptr, texture.GetAddressOf())) ||
        FAILED(device->CreateShaderResourceView(texture.Get(), nullptr, view.GetAddressOf()))) {
        return false;
    }
    context->UpdateSubresource(texture.Get(), 0, nullptr, pixels.data(), width * 4, 0);
    context->GenerateMips(view.Get());

    if (!ensureSampler()) {
        return false;
    }

    imageViews[slot] = std::move(view);
    imageAspects[slot] = static_cast<float>(width) / static_cast<float>(std::max<UINT>(height, 1));
    return true;
}

bool Renderer::ensureSampler() {
    if (imageSampler) {
        return true;
    }
    if (!device) {
        return false;
    }
    D3D11_SAMPLER_DESC sd{};
    sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    sd.AddressU = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.AddressV = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
    sd.MaxLOD = D3D11_FLOAT32_MAX;
    return SUCCEEDED(device->CreateSamplerState(&sd, imageSampler.GetAddressOf()));
}

void Renderer::clearImage() {
    for (UINT i = 0; i < kImageSlots; ++i) {
        imageViews[i].Reset();
        imageAspects[i] = 1.6f;
    }
}

bool Renderer::updateDynamicMask(UINT width, UINT height, const std::uint8_t* data) {
    if (!device || !context || !data || width == 0 || height == 0) {
        return false;
    }

    if (!dynamicMaskTexture || dynamicMaskWidth != width || dynamicMaskHeight != height) {
        dynamicMaskView.Reset();
        dynamicMaskTexture.Reset();

        D3D11_TEXTURE2D_DESC desc{};
        desc.Width = width;
        desc.Height = height;
        desc.MipLevels = 1;
        desc.ArraySize = 1;
        desc.Format = DXGI_FORMAT_R8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.Usage = D3D11_USAGE_DYNAMIC;
        desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
        desc.CPUAccessFlags = D3D11_CPU_ACCESS_WRITE;

        if (FAILED(device->CreateTexture2D(&desc, nullptr, dynamicMaskTexture.GetAddressOf())) ||
            FAILED(device->CreateShaderResourceView(dynamicMaskTexture.Get(), nullptr, dynamicMaskView.GetAddressOf()))) {
            dynamicMaskTexture.Reset();
            dynamicMaskView.Reset();
            dynamicMaskWidth = 0;
            dynamicMaskHeight = 0;
            return false;
        }
        dynamicMaskWidth = width;
        dynamicMaskHeight = height;
    }

    if (!ensureSampler()) {
        return false;
    }

    D3D11_MAPPED_SUBRESOURCE mapped{};
    if (FAILED(context->Map(dynamicMaskTexture.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
        return false;
    }

    auto* dst = static_cast<std::uint8_t*>(mapped.pData);
    for (UINT y = 0; y < height; ++y) {
        std::memcpy(dst + static_cast<size_t>(y) * mapped.RowPitch, data + static_cast<size_t>(y) * width, width);
    }
    context->Unmap(dynamicMaskTexture.Get(), 0);
    return true;
}

void Renderer::clearDynamicMask() {
    dynamicMaskView.Reset();
    dynamicMaskTexture.Reset();
    dynamicMaskWidth = 0;
    dynamicMaskHeight = 0;
}

void Renderer::setInteractiveUniforms(const InteractiveUniforms& uniforms) {
    interactiveUniforms = uniforms;
}

void Renderer::resetInteractiveUniforms() {
    interactiveUniforms = InteractiveUniforms{};
}

float Renderer::getImageAspect(UINT slot) const {
    if (slot >= kImageSlots) {
        return 1.6f;
    }
    return imageAspects[slot];
}

void Renderer::resize(UINT width, UINT height) {
    if (!swapChain || !device || !context || width == 0 || height == 0) {
        return;
    }

    context->OMSetRenderTargets(0, nullptr, nullptr);
    renderTarget.Reset();
    context->Flush();

    HRESULT hr = swapChain->ResizeBuffers(0, width, height, DXGI_FORMAT_UNKNOWN, 0);
    if (SUCCEEDED(hr)) {
        createRenderTarget();
    }
}

void Renderer::setMousePosition(float normX, float normY) {
    targetMouseX = std::clamp(normX, 0.0f, 1.0f);
    targetMouseY = std::clamp(normY, 0.0f, 1.0f);
}

void Renderer::render(float elapsedSeconds, float deltaSeconds) {
    if (!context || !renderTarget || !swapChain) {
        return;
    }

    const float clampedDt = std::clamp(deltaSeconds, 0.0f, 0.1f);
    const float alpha = 1.0f - std::exp(-clampedDt * 5.0f);
    smoothMouseX += (targetMouseX - smoothMouseX) * alpha;
    smoothMouseY += (targetMouseY - smoothMouseY) * alpha;

    if (constantBuffer) {
        D3D11_MAPPED_SUBRESOURCE mapped{};
        if (SUCCEEDED(context->Map(constantBuffer.Get(), 0, D3D11_MAP_WRITE_DISCARD, 0, &mapped))) {
            auto* data = static_cast<FrameConstants*>(mapped.pData);
            data->time = elapsedSeconds;
            data->deltaTime = clampedDt;
            data->resolution[0] = static_cast<float>(viewportWidth);
            data->resolution[1] = static_cast<float>(viewportHeight);
            data->mouse[0] = smoothMouseX;
            data->mouse[1] = smoothMouseY;
            data->padding[0] = 0.0f;
            data->padding[1] = 0.0f;
            std::memcpy(data->interactive0, interactiveUniforms.slot0, sizeof(data->interactive0));
            std::memcpy(data->interactive1, interactiveUniforms.slot1, sizeof(data->interactive1));
            std::memcpy(data->interactive2, interactiveUniforms.slot2, sizeof(data->interactive2));
            std::memcpy(data->interactive3, interactiveUniforms.slot3, sizeof(data->interactive3));
            context->Unmap(constantBuffer.Get(), 0);
        }
    }

    D3D11_VIEWPORT viewport{};
    viewport.TopLeftX = 0.0f;
    viewport.TopLeftY = 0.0f;
    viewport.Width = static_cast<float>(viewportWidth);
    viewport.Height = static_cast<float>(viewportHeight);
    viewport.MinDepth = 0.0f;
    viewport.MaxDepth = 1.0f;

    ID3D11RenderTargetView* rtv = renderTarget.Get();
    context->OMSetRenderTargets(1, &rtv, nullptr);
    context->RSSetViewports(1, &viewport);

    const float fallbackColor[4] = { 0.02f, 0.04f, 0.09f, 1.0f };
    context->ClearRenderTargetView(rtv, fallbackColor);

    if (vertexShader && pixelShader && constantBuffer) {
        ID3D11Buffer* cb = constantBuffer.Get();
        context->IASetInputLayout(nullptr);
        context->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
        context->VSSetShader(vertexShader.Get(), nullptr, 0);
        context->PSSetShader(pixelShader.Get(), nullptr, 0);
        context->PSSetConstantBuffers(0, 1, &cb);
        ID3D11ShaderResourceView* srvs[kImageSlots + 1] = {
            imageViews[0].Get(),
            imageViews[1].Get(),
            dynamicMaskView.Get(),
            imageViews[2].Get()
        };
        ID3D11SamplerState* sampler = imageSampler.Get();
        context->PSSetShaderResources(0, kImageSlots + 1, srvs);
        context->PSSetSamplers(0, 1, &sampler);
        context->Draw(3, 0);
    }

    swapChain->Present(1, 0);
}

void Renderer::shutdown() {
    if (context) {
        context->ClearState();
    }
    for (auto& view : imageViews) {
        view.Reset();
    }
    clearDynamicMask();
    imageSampler.Reset();
    constantBuffer.Reset();
    pixelShader.Reset();
    vertexShader.Reset();
    renderTarget.Reset();
    swapChain.Reset();
    context.Reset();
    device.Reset();
}

} // namespace graphics
