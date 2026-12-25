cmake_minimum_required(VERSION 3.20)
project(BackgroundEngine LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_executable(background_engine
    src/main.cpp
    src/engine/ISceneController.hpp
    src/engine/SceneManifest.hpp
    src/engine/SceneManifest.cpp
    src/engine/SceneRegistry.hpp
    src/engine/SceneRegistry.cpp
    src/platform/AppSettings.hpp
    src/platform/AppSettings.cpp
    src/platform/DesktopHost.hpp
    src/platform/DesktopHost.cpp
    src/platform/DesktopInput.hpp
    src/platform/DesktopInput.cpp
    src/platform/TrayIcon.hpp
    src/platform/TrayIcon.cpp
    src/graphics/Renderer.hpp
    src/graphics/Renderer.cpp
    resources/app.rc
)

if(EXISTS "${CMAKE_SOURCE_DIR}/src/scenes/CozyCabinController.cpp")
    target_sources(background_engine PRIVATE
        src/scenes/CozyCabinController.hpp
        src/scenes/CozyCabinController.cpp
    )
    target_compile_definitions(background_engine PRIVATE DESKTOP_ENGINE_HAS_COZY_CABIN)
endif()

target_include_directories(background_engine PRIVATE src resources)

target_compile_definitions(background_engine PRIVATE
    UNICODE
    _UNICODE
    NOMINMAX
    WIN32_LEAN_AND_MEAN
    _WIN32_WINNT=0x0A00
)

if(MSVC)
    target_compile_options(background_engine PRIVATE /utf-8 /W4)
    target_link_options(background_engine PRIVATE
        $<$<NOT:$<CONFIG:Debug>>:/SUBSYSTEM:WINDOWS>
        $<$<NOT:$<CONFIG:Debug>>:/ENTRY:mainCRTStartup>
    )
endif()

target_link_libraries(background_engine PRIVATE
    advapi32
    user32
    gdi32
    shell32
    dwmapi
    d3d11
    dxgi
    d3dcompiler
    windowscodecs
    ole32
)

add_custom_command(TARGET background_engine POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_directory
        "${CMAKE_SOURCE_DIR}/shaders"
        "$<TARGET_FILE_DIR:background_engine>/shaders"
    COMMENT "Copying HLSL shaders to output directory"
)

# Optional offline renderer for procedural wallpaper art in art/ (path traced stills).
if(EXISTS "${CMAKE_SOURCE_DIR}/tools/scene_render/scene_render.cpp")
    add_executable(scene_render tools/scene_render/scene_render.cpp)
    target_compile_definitions(scene_render PRIVATE UNICODE _UNICODE NOMINMAX WIN32_LEAN_AND_MEAN _WIN32_WINNT=0x0A00)
    if(MSVC)
        target_compile_options(scene_render PRIVATE /utf-8 /W4)
    endif()
    target_link_libraries(scene_render PRIVATE d3d11 dxgi d3dcompiler windowscodecs ole32)
endif()

# Optional background images used by image presets (e.g. assets/cozy_cabin.png).
if(EXISTS "${CMAKE_SOURCE_DIR}/assets")
    add_custom_command(TARGET background_engine POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_directory
            "${CMAKE_SOURCE_DIR}/assets"
            "$<TARGET_FILE_DIR:background_engine>/assets"
        COMMENT "Copying image assets to output directory"
    )
endif()

# Data-driven scene manifests discovered at runtime (scenes/*.ini and scenes/*/scene.ini).
if(EXISTS "${CMAKE_SOURCE_DIR}/scenes")
    add_custom_command(TARGET background_engine POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_directory
            "${CMAKE_SOURCE_DIR}/scenes"
            "$<TARGET_FILE_DIR:background_engine>/scenes"
        COMMENT "Copying scene manifests to output directory"
    )
endif()
