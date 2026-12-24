#pragma once

#include <d3d11.h>
#include <windows.h>
#include <wrl/client.h>

#include <string>

namespace graphics {

class Renderer {
public:
    Renderer() = default;
    ~Renderer();

    Renderer(const Renderer&) = delete;
    Renderer& operator=(const Renderer&) = delete;

    bool initialize(HWND windowHandle);
    bool loadShader(const std::wstring& shaderPath);
    // Optional images, bound to the pixel shader as t0, t1, ... with a trilinear sampler at s0.
    static constexpr UINT kImageSlots = 2;
    bool loadImage(const std::wstring& imagePath, UINT slot = 0);
    void clearImage();
    void resize(UINT width, UINT height);
    void setMousePosition(float normX, float normY);
    void render(float elapsedSeconds, float deltaSeconds);
    void shutdown();

private:
    bool createRenderTarget();
    bool createConstantBuffer();

    Microsoft::WRL::ComPtr<ID3D11Device> device;
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> context;
    Microsoft::WRL::ComPtr<IDXGISwapChain> swapChain;
    Microsoft::WRL::ComPtr<ID3D11RenderTargetView> renderTarget;
    Microsoft::WRL::ComPtr<ID3D11VertexShader> vertexShader;
    Microsoft::WRL::ComPtr<ID3D11PixelShader> pixelShader;
    Microsoft::WRL::ComPtr<ID3D11Buffer> constantBuffer;
    Microsoft::WRL::ComPtr<ID3D11ShaderResourceView> imageViews[kImageSlots];
    Microsoft::WRL::ComPtr<ID3D11SamplerState> imageSampler;

    UINT viewportWidth = 1;
    UINT viewportHeight = 1;

    float targetMouseX = 0.5f;
    float targetMouseY = 0.5f;
    float smoothMouseX = 0.5f;
    float smoothMouseY = 0.5f;
};

} // namespace graphics
