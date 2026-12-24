
#pragma once

#include <d3d11.h>
#include <windows.h>
#include <wrl/client.h>

namespace graphics {

class Renderer {
public:
    bool initialize(HWND windowHandle);
    void render();
    void shutdown();

private:
    Microsoft::WRL::ComPtr<ID3D11Device> device;
    Microsoft::WRL::ComPtr<ID3D11DeviceContext> context;
    Microsoft::WRL::ComPtr<IDXGISwapChain> swapChain;
    Microsoft::WRL::ComPtr<ID3D11RenderTargetView> renderTarget;
};

}
