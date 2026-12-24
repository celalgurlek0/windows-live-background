
#include <windows.h>
#include "graphics/Renderer.hpp"

namespace graphics {

bool Renderer::initialize(HWND windowHandle) {

    DXGI_SWAP_CHAIN_DESC swapChainDesc{};

    swapChainDesc.BufferCount = 1;
    swapChainDesc.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    swapChainDesc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    swapChainDesc.OutputWindow = windowHandle;
    swapChainDesc.SampleDesc.Count = 1;
    swapChainDesc.Windowed = TRUE;
    swapChainDesc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;

    HRESULT result = D3D11CreateDeviceAndSwapChain(
        nullptr,
        D3D_DRIVER_TYPE_HARDWARE,
        nullptr,
        0,
        nullptr,
        0,
        D3D11_SDK_VERSION,
        &swapChainDesc,
        swapChain.GetAddressOf(),
        device.GetAddressOf(),
        nullptr,
        context.GetAddressOf()
    );

    if (FAILED(result)) {
        return false;
    }

    Microsoft::WRL::ComPtr<ID3D11Texture2D> backBuffer;

    result = swapChain->GetBuffer(
        0,
        __uuidof(ID3D11Texture2D),
        reinterpret_cast<void**>(backBuffer.GetAddressOf())
    );

    if (FAILED(result)) {
        return false;
    }

    result = device->CreateRenderTargetView(
        backBuffer.Get(),
        nullptr,
        renderTarget.GetAddressOf()
    );

    if (FAILED(result)) {
        return false;
    }

    RECT clientRect{};
    GetClientRect(windowHandle, &clientRect);

    D3D11_VIEWPORT viewport{};
    viewport.Width = static_cast<float>(clientRect.right - clientRect.left);
    viewport.Height = static_cast<float>(clientRect.bottom - clientRect.top);
    viewport.MinDepth = 0.0f;
    viewport.MaxDepth = 1.0f;

    context->RSSetViewports(1, &viewport);

    return true;
}

void Renderer::render() {

    if (!context || !renderTarget || !swapChain) {
        return;
    }

    const float backgroundColor[] = {
        0.05f,
        0.08f,
        0.15f,
        1.0f
    };

    context->ClearRenderTargetView(
        renderTarget.Get(),
        backgroundColor
    );

    swapChain->Present(1, 0);
}

void Renderer::shutdown() {

    renderTarget.Reset();
    swapChain.Reset();
    context.Reset();
    device.Reset();
}

}
