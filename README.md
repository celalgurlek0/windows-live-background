# Windows Live Background

A lightweight, **100% offline** C++20 and Direct3D 11 live wallpaper & interactive desktop scene engine for Windows 10 and Windows 11 (including **Windows 11 24H2+ Raised Desktop**).

Built with **zero external dependencies** — only standard Windows SDK libraries (`Win32`, `D3D11`, `DXGI`, `D3DCompiler`, `WIC`, `DWM`).

---

## Features

- **Windows 10 & Windows 11 24H2+ Support:** Automatically detects Classic `WorkerW` and Win11 24H2+ Raised Desktop (`Progman` child + `WS_EX_LAYERED`) layers and attaches safely behind desktop icons.
- **Data-Driven Scene System (`scenes/`):** Add new HLSL shaders or textured wallpapers by dropping a `.ini` manifest into `scenes/` — no C++ changes required.
- **Dynamic System Tray Menu & EN/TR Support:** Right-click the preview window or click the tray icon to switch scenes, attach/detach, toggle pause, auto-pause, interactive mode, **Start with Windows**, switch English/Turkish live, or rescan `scenes/`. Preferences (last scene, language, toggles) are remembered automatically.
- **Smart Auto-Pause & Single Instance:** Automatically pauses GPU rendering when a fullscreen or maximized app covers the desktop, and prevents duplicate instances via a session mutex.
- **Safe Desktop Input & Interactive Controller API:** Includes a hook-free desktop pointer reader (`DesktopInput`) and `engine::ISceneController` interface for building interactive wallpapers or background mini-games.

---

## Included Example Scenes

Three procedural HLSL example scenes ship with the repository and run immediately out of the box (no image assets required):

- **Aurora** (`scenes/03_aurora.ini`)
- **Nebula** (`scenes/04_nebula.ini`)
- **Silk Waves** (`scenes/05_waves.ini`)

---

## Quick Start (No Compiler Needed)

1. Download the latest **`BackgroundEngine-v1.0.0-win64.zip`** from the [GitHub Releases](https://github.com/celalgurlek0/windows-live-background/releases/latest) page.
2. Extract the ZIP archive anywhere on your PC.
3. Run **`background_engine.exe`** (standalone static build — no Visual C++ runtime or extra DLLs required).
4. **Right-click anywhere inside the preview window** — or click the **System Tray icon** (`^` in the bottom-right corner of the Windows taskbar) — to apply it to your desktop, switch scenes, or toggle Auto-Pause / Interactive Mode.
   - Once applied to the desktop, all controls remain accessible anytime from the **System Tray icon (`^`)**.

> [!NOTE]
> Because this is a free open-source project without a paid Windows code-signing certificate, **Windows SmartScreen** may show an *"Unknown publisher"* warning on first launch (**More info → Run anyway**). If you prefer, you can inspect the full source code and build `background_engine.exe` yourself using the instructions below.

---

## Building from Source

### Requirements
- Windows 10 or Windows 11 (x64)
- Visual Studio 2022 (MSVC C++20) and CMake 3.20+
- Direct3D 11 compatible GPU

### Build with CMake
```powershell
cmake -S . -B build -G "Visual Studio 17 2022" -A x64
cmake --build build --config Release --parallel
```

### Run
```powershell
.\build\Release\background_engine.exe
```

Optional CLI flags:
- `--desktop` — Attach directly to the desktop wallpaper layer on startup.
- `--scene <id>` — Launch a specific scene by its manifest `id` (e.g. `--scene nebula`).

---

## Adding Your Own Scenes & Using `assets/`

The engine keeps core code separate from scene data. At startup (or via **Tray → Rescan Scenes**), it scans:
- `scenes/*.ini`
- `scenes/<folder>/scene.ini`

### 1. Shader-Only Scene (No C++ Needed)
Create a shader in `shaders/my_scene.hlsl` and a manifest in `scenes/my_scene.ini`:

```ini
id=my_scene
name=My Custom Scene
category=Live Wallpaper
order=10
shader=shaders/my_scene.hlsl
```

### 2. Image / Texture-Backed Scenes (`assets/` Folder)
To keep this repository lightweight and code-only, **binary image assets (`assets/`) are intentionally excluded from Git**.

If your scene uses images, masks, or depth maps:
1. Create an `assets/` folder in the project root (or put the images directly inside a self-contained folder like `scenes/my_scene/`).
2. Reference up to three texture slots in your `.ini` manifest (`t0`, `t1`, and `t3` in HLSL; `t2` is reserved for dynamic runtime masks):

```ini
id=my_photo_scene
name=My Textured Scene
category=Live Wallpaper
order=20
shader=shaders/my_photo_scene.hlsl
texture0=assets/background.png
texture1=assets/fx_mask.png
texture2=assets/depth.png
texture2_optional=true
```

When an `assets/` directory exists in the repository root, CMake automatically copies it next to `background_engine.exe` on build.

### 3. Custom Interactive Scenes / Mini-Games (Optional C++)
To add interactive logic or physics behind desktop icons:
1. Implement `engine::ISceneController` (`src/engine/ISceneController.hpp`).
2. Register your controller ID in `src/engine/SceneRegistry.cpp`.
3. Add `controller=<your_id>` to your scene's `.ini` manifest.

---

## Project Layout

```text
CMakeLists.txt
resources/               # App icon (.ico) and Win32 version resource (.rc)
scenes/                  # Scene manifests (*.ini) discovered at runtime
shaders/                 # Real-time HLSL shaders (vs_5_0 / ps_5_0)
assets/                  # (Optional, local/gitignored) PNG textures, FX & depth maps
src/
  main.cpp               # Scene-agnostic application & main loop
  engine/                # ISceneController, SceneManifest loader, SceneRegistry
  graphics/              # Direct3D 11 Renderer (swap chain, shaders, textures, dynamic mask)
  platform/              # DesktopHost (Win10/11 24H2+), DesktopInput, TrayIcon, AppSettings
```

---

## License

Copyright (C) 2026 Celal Gürlek

This project is licensed under the **GNU General Public License v3.0 (GPLv3)** — see the [LICENSE](LICENSE) file for details.
