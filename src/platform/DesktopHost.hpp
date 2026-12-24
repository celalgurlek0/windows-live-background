#pragma once
#include <cstdint>

namespace platform {

struct DesktopProbeResult {
    int screenWidth = 0;
    int screenHeight = 0;
    std::uintptr_t progman = 0;
    std::uintptr_t defView = 0;
    std::uintptr_t defViewParent = 0;
    std::uintptr_t childWorkerW = 0;    
    std::uintptr_t siblingWorkerW = 0;  
};

void setProcDpi();
DesktopProbeResult probeDesktopLayers();

} // namespace platform