cmake_minimum_required(VERSION 3.20)
project(DesktopEngine LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(desktop_engine
    src/main.cpp
    src/platform/DesktopHost.cpp
    src/graphics/Renderer.cpp
)

target_include_directories(desktop_engine PRIVATE src)
target_link_libraries(desktop_engine PRIVATE
    user32
    d3d11
    dxgi
    d3dcompiler
)