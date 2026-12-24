#pragma once

#include <d3d11.h>
#include <windows.h>
#include <wrl/client.h>

#include <cstdint>
#include <string>

namespace graphics {

// Extra per-frame interactive parameters appended to FrameConstants (slots 2..5).
// Existing shaders that only read the first 32 bytes remain 100% compatible.
struct InteractiveUniforms {
    float slot0[4] = { 1.0f, 0.0f, 99.0f, 0.0f };
    float slot1[4] = { 1.0f, 99.0f, 1.0f, 1.0f };
    float slot2[4] = { 99.0f, 99.0f, 0.0f, 0.0f };
    float slot3[4] = { 1.0f, 1.0f, 1.6f, 0.0f };
};

class Renderer {
public:
    Renderer() = default;
    ~Renderer();

    Renderer(const Renderer&) = delete;
    Renderer& operator=(const Renderer&) = delete;

    bool initialize(HWND windowHandle);
    bool loadShader(const std::wstring& shaderPath);
    // Optional images, bound to the pixel shader as t0, t1 with a trilinear sampler at s0.
    static constexpr UINT kImageSlots = 2;
    bool loadImage(const std::wstring& imagePath, UINT slot = 0);
    void clearImage();

    // Optional dynamic 8-bit mask texture bound to t2 (e.g. live interactive window frost).
    bool updateDynamicMask(UINT width, UINT height, const std::uint8_t* data);
    void clearDynamicMask();

    void setInteractiveUniforms(const InteractiveUniforms& uniforms);
    void resetInteractiveUniforms();

    UINT getViewportWidth() const { return viewportWidth; }
    UINT getViewportHeight() const { return viewportHeight; }
    float getImageAspect(UINT slot = 0) const;

    void resize(UINT width, UINT height);
    void setMousePosition(float normX, float normY);
    void render(float elapsedSeconds, float deltaSeconds);
    void shutdown();

private:
    bool createRenderTarget();
    bool createConstantBuffer();
    bool ensureSampler();

    Microsoft::WRL::ComPtr<ID3D11Device> device;
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> context;
    Microsoft::WRL::ComPtr<IDXGISwapChain> swapChain;
    Microsoft::WRL::ComPtr<ID3D11RenderTargetView> renderTarget;
    Microsoft::WRL::ComPtr<ID3D11VertexShader> vertexShader;
    Microsoft::WRL::ComPtr<ID3D11PixelShader> pixelShader;
    Microsoft::WRL::ComPtr<ID3D11Buffer> constantBuffer;
    Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> imageViews[kImageSlots];
    float imageAspects[kImageSlots] = { 1.6f, 1.6f };
    Microsoft::WRL::ComPtr<ID3D11Texture2D> dynamicMaskTexture;
    Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> dynamicMaskView;
    UINT dynamicMaskWidth = 0;
    UINT dynamicMaskHeight = 0;
    Microsoft::WRL::ComPtr<ID3D11SamplerState> imageSampler;

    UINT viewportWidth = 1;
    UINT viewportHeight = 1;

    float targetMouseX = 0.5f;
    float targetMouseY = 0.5f;
    float smoothMouseX = 0.5f;
    float smoothMouseY = 0.5f;
    InteractiveUniforms interactiveUniforms{};
};

} // namespace graphics
