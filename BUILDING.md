# Building and packaging

New users should start with [QUICKSTART.md](QUICKSTART.md). This document is
the reference for build variants and release packaging.

The application supports either a shared or static Dear ImGui binding. The
shared configuration is the distribution default because it keeps C++ and
Vulkan backend symbols isolated and can be relocated with `$ORIGIN`.

Release candidate CI uses V 0.5.2 and fixed revisions of the graphics modules
on Linux and Windows. See `v.mod` and `.github/workflows/release-ci.yml` for the
current dependency pins. Its separate
advisory job checks current V and dependency master branches; release packages
are built only from the pinned lane.

Developer setup and release CI verify direct and transitive module revisions
against the pins in `v.mod`, including the allocator's Vulkan requirement.
Older published tags are not changed.

`antono2.minimp4@v2.0.0` declares MP4 I/O callback results as `i32`, matching C's 32-bit
status result. Refresh older module checkouts before building this player;
the player reader uses that explicit type so strict V3 can safely forward it.

`antono2.h264@v2.0.0` fixes custom scaling-list storage and the default-matrix flag's
pointer handling, with stable and strict V3 regression coverage.

## Shared Dear ImGui (default)

The player uses the docking variant through its existing `antono2.imgui`
import. The tested release is recorded in `compatibility.json`.

The preview CI builds use the exact ImGui #145 commit from `imgui_preview` in
`compatibility.json`. The release manifest and fresh VPM setup still select the
published ImGui tag. For a local preview build, install the released dependency
graph in a separate module directory, then fetch and check out the preview
commit in its `antono2/imgui` checkout. Run the Linux build with
`--skip-install` so it builds the native library from that checkout. On Windows,
pass the staged module directory to `scripts/build_windows.vsh --modules`.
Rebuild and replace the player and native ImGui library together.
[ImGui migration guide](https://github.com/antono2/imgui/blob/8899b956d592eb0c6987880344b7da4b71456eb5/docs/migrating-0.4.0.md)

```sh
v run scripts/build_linux.vsh
```

With native dependencies installed, use `v run .` to build and launch the
player. On Linux, `./run.vsh [player arguments]` builds in debug mode and
reports repair commands for recognized dependency failures. It accepts a
compatible installed toolchain and leaves dependency updates to the caller.

| Option | Default | Use |
| --- | --- | --- |
| `--compiler stable\|v3` | `stable` | Select the V frontend. |
| `--cc gcc\|tcc` | `gcc` for stable, `tcc` for V3 | Override the C compiler. |
| `--linkage shared\|static` | `shared` | Select the Dear ImGui linkage. |
| `--glfw system\|bundled` | `system` | Use the system GLFW or build it from source. |
| `--glfw-version VERSION` | The pin in `compatibility.json` | Select the bundled GLFW release. |
| `--skip-install` | Install V modules | Reuse prepared module checkouts. |

## Static Dear ImGui

```sh
v run scripts/build_linux.vsh --linkage static
```

`imgui_static` hides the executable's Volk dispatch variables from dynamic
symbol lookup. Without that visibility rule, the Vulkan loader can resolve a
function name back to the application's same-named pointer slot.

This option statically links Dear ImGui/ImPlot. It does not promise a fully
static Linux executable: GLFW, libc, the Vulkan loader and the GPU driver are
platform runtime components.

## GLFW provider and version

Use the distribution GLFW package:

```sh
v run scripts/build_linux.vsh --glfw system
```

Or build a selected upstream release:

```sh
v run scripts/build_linux.vsh --glfw bundled --glfw-version 3.4
```

The same `--glfw` and `--glfw-version` options work with either ImGui linkage.

## Platform status

See [PLATFORM_SUPPORT.md](PLATFORM_SUPPORT.md) for the tested platform and the
requirements for other operating systems and GPU/driver combinations. The
portable ZIP below is specifically an Ubuntu 24.04 x86-64/X11 build; it is not
a platform-independent archive.

## Player command line

```sh
./v_vulkan_video [--list-gpus] [--gpu INDEX] [--decode-output-mode MODE] [video.mp4]
```

GPU compatibility is evaluated against the input stream's H.264 profile,
coded extent, DPB slots, active references, output mode and image formats.
Without `--gpu`, the first fully compatible presentation/decode device
is selected. Unsupported codecs and profiles, missing slice parameter-set
references, truncated MP4 samples and incompatible or out-of-range devices
return a non-zero exit status with a diagnostic. Arbitrarily corrupted SPS/PPS
bitstreams are not fully validated by the pinned H.264 parser.
`--decode-output-mode auto|coincident|distinct` selects an advertised DPB and
output-image mode; `auto` is the default.

## Ubuntu 24.04 binary package

Linux and Windows binary archives retain `BUILD-INFO.txt` with source,
compiler and module revisions, plus `LICENSE`, `MEDIA.txt` and dependency
notices under `licenses/`. Linux also includes the distribution copyright
files for its bundled libstdc++ and libgcc runtimes. Binary and Windows source
archives have accompanying `.sha256` files; binary package verifiers require
a matching checksum and nonempty build/license records.

The V packaging script uses Bubblewrap to build inside the configured Ubuntu 24 root filesystem,
sets relative runtime paths, bundles compatible C++/GLFW libraries, tests the
ZIP and prints its SHA-256 digest:

```sh
v run scripts/package_ubuntu24.vsh ~/workspace/vkvideo_ubuntu24_amd64.zip
```

| Environment override | Purpose |
| --- | --- |
| `V_BIN` | V compiler for both the player and ImGui. Defaults to the compiler running the script. |
| `UBUNTU24_ROOTFS` | Ubuntu root filesystem with the native build tools and runtime libraries. Defaults to `.buildroots/ubuntu-24.04` in the parent workspace. |
| `VMODULES`, `VIMGUI_DIR` | Module installation and optional ImGui checkout. |
| `VULKAN_SDK` | Vulkan SDK path inside the build environment. |
| `VIMGUI_BUILD_TYPE` | CMake build type. Defaults to `Release`. |
| `VIMGUI_GLFW_PROVIDER`, `VIMGUI_GLFW_VERSION` | GLFW provider and version settings. Default to `system` and `3.3`. |

The Vulkan loader and GPU driver are deliberately not bundled; they must match
the target machine and provide Vulkan Video H.264 decoding.

The package verifier checks its SHA-256 checksum, archive layout, x86-64 ELF
type, relative RUNPATHs and bundled-library resolution. It rejects ELF loader
metadata containing absolute build paths under `/home/USER`. To check an
existing archive, run:

```sh
v run scripts/verify_ubuntu24_package.vsh ~/workspace/vkvideo_ubuntu24_amd64.zip
```

If `patchelf` is not installed on the host, set `PATCHELF` to a compatible
executable (the packaging script does this automatically from its rootfs).

## Windows x64 source bundle

The Windows bundle contains the project and its exact V module dependencies.
From a checkout with the dependencies installed, build it with
`v run scripts/package_windows_source.vsh [OUTPUT.zip]`. The command reads
the checkout's committed files and includes initialized submodules at their
recorded revisions. The script verifies the ZIP, its SHA-256 checksum,
the recorded source revisions and the bundled cimgui header before publication.
Source export uses Git and tar. V handles the ZIP and checksum.

For an ordinary Windows checkout, run `v run scripts/setup_windows.vsh` from a
64-bit shell. The script discovers the installed x64 Visual Studio environment
and Vulkan SDK, prepares the dependencies in `v.mod`, and calls the V build
script. Set `VULKAN_SDK` explicitly to select a different installed SDK.
Use `--check` for read-only build-tool diagnostics and `--prepare-only` to
install modules without building. Pass `--verify` to build and then run
the player tests, help and device probes, and archive verification.
The original PowerShell setup command forwards its existing flags to V.
If the pinned modules are already available, run
`v run scripts/build_windows.vsh --verify` directly.

`v run scripts/build_windows.vsh` resolves `--modules`, then `VMODULES`, then a sibling
bundle directory, then the default `%USERPROFILE%\.vmodules`. The source bundle's
`build.bat` explicitly selects its bundled modules so an unrelated `VMODULES`
setting cannot override the packaged stack.

Setup gives VPM a temporary `VTMP` directory beside the selected modules to avoid
released VPM's cross-drive directory-move limitation. It removes the staging
directory when setup ends. When calling `v install` manually, use a writable
`VTMP` directory on the same drive as `VMODULES`.

Extract it, open `v_vulkan_video\packaging\windows\build.bat` and run it. The
script locates Visual Studio automatically, builds shared ImGui and GLFW 3.4,
compiles the player with MSVC and creates
`dist\vkvideo-windows-x64.zip`. It requires V 0.5.2+, CMake, Visual Studio C++
x64 tools and the Vulkan SDK.

The archive and its SHA-256 file can be checked from any host with V. Run
`v run scripts/package_windows.vsh verify` from the project directory, or pass
an archive path after `verify`.

To test the V3 compiler from current V master, run
`v run scripts/build_windows.vsh --compiler v3` from a Visual Studio x64 developer
PowerShell. The MSVC build defines `WIN32_LEAN_AND_MEAN` so Windows headers do
not introduce legacy Winsock declarations before V's Winsock2 headers.

Windows unit tests, the MSVC build and the archive layout run in CI on a
Windows Server 2022 runner. Startup and clean unsupported-device handling were
also tested on a GeForce GTX 765M. Playback testing on a Vulkan Video-capable
GPU is currently deferred; the hardware-dependent checks are tracked in
`PLATFORM_SUPPORT.md`.

## Shader regeneration

The checked-in V arrays are generated build inputs, so normal player builds do
not need shader compilers. To change shaders, edit `video.vert` or `video.frag`
and use V with `glslc`, `glslangValidator` and `spirv-val` on `PATH`:

```sh
v run scripts/generate_shaders.vsh
v run scripts/generate_shaders.vsh --check
v run scripts/generate_shaders.vsh --self-test
```

The generator uses `glslc --target-env=vulkan1.0` for the vertex shader and
`glslangValidator -V --target-env vulkan1.0` for the fragment shader, matching
the original snapshots' compiler families. Both outputs are validated before
either tracked file is replaced. `--check` reports drift without writing them.
`--glslc`, `--glslang` and `--spirv-val` accept explicit executable paths.

The recorded generation toolchain reports `shaderc v2026.1 v2026.1` from
`glslc --version`, `Glslang Version: 11:16.2.0` from
`glslangValidator --version` and SPIRV-Tools v2026.1. Use those versions for
byte-for-byte checks. Other compiler versions can change encoding or metadata;
review their generated diff deliberately instead of treating it as formatting.
The generator itself owns each V file's purpose and regeneration introduction.

`video.frag` was recovered from the previously committed SPIR-V. The initial
UV-color assignment and unused color input are retained to preserve correspondence
with that snapshot. Regeneration reproduces the vertex words exactly; for the
fragment, only the order of the independent binding and descriptor-set decoration
records changes. Instruction bodies and decoration values are unchanged.

CI exercises regeneration, drift detection and failed-build preservation using
its distro shader tools; it does not enforce byte identity across compiler
versions. GPU decode and presentation still require the hardware validation
listed in [PLATFORM_SUPPORT.md](PLATFORM_SUPPORT.md).
