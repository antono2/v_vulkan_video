# Quick start

The shortest route is the pre-built Ubuntu 24.04 x86-64 ZIP from the GitHub
release. Extract it and run `./v_vulkan_video`. The archive includes the player and its
ordinary user-space libraries; the Vulkan loader and GPU driver remain system
components because they must match the machine.

Before building from source, install the [V compiler](https://github.com/vlang/v),
then check the build tools and GPU driver:

```sh
v run scripts/setup_linux.vsh --check
```

The important result is not merely that Vulkan works. The selected driver must
advertise `VK_KHR_video_queue`, `VK_KHR_video_decode_queue` and
`VK_KHR_video_decode_h264`.

## Ubuntu 24.04 and Debian-based Linux

Install the native build dependencies (the script prints the command before it
uses `sudo`):

```sh
v run scripts/setup_linux.vsh --install
```

Build and launch the player from this checkout:

```sh
v run scripts/build_linux.vsh
v run .
```

For a development build with dependency diagnostics, run `./run.vsh` or
`./run.vsh video.mp4`. It uses the V compiler on PATH and prints the repair
command for recognized build failures.

Use `v run . --imgui-demo` to overlay Dear ImGui's interactive demo
during playback. This opt-in diagnostic exercises the UI renderer and input;
close the demo window to return to unobstructed video. Normal playback is unchanged.

Use `v run scripts/build_linux.vsh --compiler v3` to build the full player with V3.
Current V master builds the complete player with V3 and TinyCC on Linux, and
the ID-7 and multislice fixtures have passed decoded-frame comparisons with
FFmpeg on a GTX 1060. Broader V3 hardware coverage remains incomplete. Use the
stable compiler for release builds. The V3 build uses TinyCC by default; pass
`--cc gcc` for more detailed C diagnostics. See [build options](BUILDING.md#shared-dear-imgui-default)
for static ImGui linkage and bundled GLFW.

## Fedora

Install `@development-tools`, `cmake`, `git`, `luajit`, `glfw-devel`,
`vulkan-loader-devel`, `vulkan-headers`, `volk-devel` and `vulkan-tools`, then use the same
`v install`, ImGui build and player build commands shown above. Package names
can vary between Fedora releases, so `v run scripts/setup_linux.vsh --install` currently
limits automatic installation to Debian-family systems.

## Windows 10/11 x64

Install:

- the V compiler and Git;
- Visual Studio 2022 Build Tools with **Desktop development with C++**;
- CMake;
- the LunarG Vulkan SDK; and
- for playback, a current GPU driver with Vulkan Video H.264 decode support.

From a 64-bit Windows shell with `v`, `git` and `cmake` on PATH, run:

```text
v run scripts/setup_windows.vsh
```

Setup finds the installed Visual Studio x64 tools and Vulkan SDK, installs the
dependencies declared in `v.mod`, verifies their revisions and initializes the
ImGui submodules. It produces `dist\vkvideo-windows-x64.zip`. It configures the
current process without changing persistent environment variables or installing
system tools.

Pass `--check` for build-tool diagnostics, `--prepare-only` to install dependencies
without compiling, or `--modules "D:\V modules"` to choose a separate module
directory. Use `--compiler v3` with a compatible V3 compiler. The original
`setup_windows.ps1` command still accepts its PowerShell flags.

Build-tool checks do not require a GPU capable of video decoding. After building,
check the selected video's compatibility using the packaged player:

```powershell
.\dist\vkvideo-windows-x64\v_vulkan_video.exe --list-gpus
```

Windows compilation and unsupported-device diagnostics are tested; playback validation on a
Vulkan-Video-capable Windows GPU remains a release TODO.

Setup places VPM's temporary checkouts on the same drive as the module directory.
This avoids released VPM's cross-drive move failure when Windows temporary files
are on `C:` and modules are on `D:`. Dependency installation also enables Git's
long-path handling for its subprocesses, preserving the existing Git configuration.
Rerunning setup rechecks the dependency graph
and rebuilds. It refuses to install over checkouts with local changes or
unpublished commits; choose an empty module directory to keep those separately.
Each run uses a separate temporary staging directory so a failed clone does not
poison the next attempt.

Use the stable V compiler for release builds. A source-built V master at
`b99970bd438a7bdcdfbe38f74d9364db801d5439` also passed the Windows V3/MSVC
build, software tests, help, GPU enumeration and package verification. To
exercise V3 with that compiler, run `v run scripts/build_windows.vsh --compiler v3`
from an x64 Visual Studio developer PowerShell in the source bundle. CI checks
both stable and pinned V3 packages. Windows hardware decoding remains unverified.

## macOS

The player is not currently supported. MoltenVK provides Vulkan graphics
portability, but not the Vulkan Video H.264 decode path required by this app.

## Running and troubleshooting

```sh
./v_vulkan_video --list-gpus video.mp4
./v_vulkan_video --gpu 0 video.mp4
```

The player currently accepts progressive 8-bit 4:2:0 H.264 in MP4. A GPU may
be excellent at Vulkan graphics and still lack Vulkan Video decoding. On a
laptop with multiple GPUs, `--list-gpus` distinguishes the compatible device
from graphics-only devices. See [PLATFORM_SUPPORT.md](PLATFORM_SUPPORT.md) for
the tested matrix and media limitations.
