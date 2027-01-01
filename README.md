# Vulkan Video player in V

[Project portfolio](https://oreskin.de/projects_en.php)

An H.264/AVC MP4 video player written in V using Vulkan Video decode. It uses
the video's display metadata for aspect ratio and rotation, selects a capable
GPU by its advertised Vulkan Video profile and loops by default.

The current release baseline supports progressive 8-bit 4:2:0 H.264 Baseline,
Main and High profiles, including streams with B-frames. Decoding remains in
H.264 reference order while a bounded output-image queue presents pictures in
display order. It has been exercised on Ubuntu 24.04 with an NVIDIA GeForce GTX
1060, including repeated resizing, looping and orderly shutdown.
The Vulkan loader and installed GPU driver must expose H.264 Vulkan Video
decode; an ordinary Vulkan graphics implementation is not sufficient.

## Run
For Ubuntu 24.04 x86-64, download and extract `vkvideo-ubuntu24-amd64.zip` from the
[v0.3.0 release](https://github.com/antono2/v_vulkan_video/releases/tag/v0.3.0).
The packaged player needs an X11 session or XWayland in a Wayland session,
with `DISPLAY` set to a working X server. Run `./v_vulkan_video` from the
extracted directory to play the bundled sample on a loop.

On Windows x64, extract `vkvideo-windows-x64.zip` from the same release and
open `run.bat`. The player requires the
[Microsoft Visual C++ x64 Redistributable](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist).

For other platforms or a source build, follow the
[quick start](QUICKSTART.md).


```sh
./v_vulkan_video [--list-gpus] [--gpu INDEX] [--decode-output-mode MODE] [video.mp4]
```

To compile and run directly from a source checkout, target the repository root:

```sh
v run . [--list-gpus] [--gpu INDEX] [--decode-output-mode MODE] [video.mp4]
```

The player is one V application. `main.v` handles command-line options;
`app.v` owns the window and rendering loop; `device_context.v` selects the GPU.
`mp4_parser.v`, `decoder_session.v`, `player_decode.v` and
`player_presentation.v` implement the media path. Shared player state and
resource ownership are in `video_player.v`.

Without a video path, the bundled self-recorded and metadata-sanitized sample
is used. `--list-gpus` reports compatibility against the selected video's
actual H.264 profile.

`--decode-output-mode auto|coincident|distinct` selects how decoded pictures
are stored. `auto` prefers coincident DPB/output images and falls back to
distinct images. The forced modes are useful for driver validation and fail
with an explanatory error when the selected device does not advertise them.

For a known-supported landscape example, use the bundled 720p Elephants Dream
excerpt:

```sh
v run . res/Elephants_Dream_720p30_8s_CC-BY.mp4
```

This fixture uses H.264 High Profile at 1280x720 and 30 fps with limited-range BT.709 colour. It contains no B-frames. Its source and CC BY attribution are documented in
[res/README.md](res/README.md).

The bundled Big Buck Bunny fixtures exercise B-frame playback at 360p, 720p
and 1080p. For example:

```sh
v run . res/Big_Buck_Bunny_720_10s_1MB.mp4
```

## Build and packages

For a first install, start with [QUICKSTART.md](QUICKSTART.md). It has short
paths for Ubuntu/Debian, Fedora and Windows, plus read-only prerequisite
checks and an opt-in Ubuntu dependency installer.

See [BUILDING.md](BUILDING.md) for shared/static ImGui choices, system or
bundled GLFW selection, Ubuntu 24 binary packaging and the Windows x64 source
workflow.

See [PLATFORM_SUPPORT.md](PLATFORM_SUPPORT.md) for tested hardware, known
limitations and the release-validation matrix.

## Learn from the implementation

The [design guide](docs/learning-path.md) traces an encoded picture through
MP4 parsing, GPU capability selection, Vulkan Video decoding, synchronization
and presentation. It explains the underlying decisions, their tradeoffs and
how to apply the same concepts in another project. Start with its system map
and follow the chapters that match the problem you are solving.

## Tests

```sh
v test .
```

The software-only tests cover MP4 metadata and validation, H.264 parameter sets,
multi-slice pictures, picture order, malformed and truncated inputs, playback
timing, looping and command-line parsing. Vulkan decode, synchronization,
resize and presentation still require hardware with Vulkan Video support.

## License

The source is available under the MIT License. Test-media attribution and
provenance are documented in [res/README.md](res/README.md).

## Source navigation and generated data

[`decoder_session.v`](decoder_session.v) owns the decode path; the player and presentation files
coordinate frame timing and swapchain use. The purpose comments in each source
identify parsing, GPU resources, readback and CPU-only tests. Build, package and
validation scripts live under [`scripts/`](scripts/).

`vertex_shader.v` and `fragment_shader.v` embed SPIR-V arrays generated from
[`video.vert`](video.vert) and [`video.frag`](video.frag). Their purpose and
regeneration comments are emitted by [`scripts/generate_shaders.vsh`](scripts/generate_shaders.vsh).
Follow [shader regeneration](BUILDING.md#shader-regeneration) when updating them;
do not edit the words by hand. The local
[`include/video_bridge.h`](include/video_bridge.h) is a maintained native bridge,
not an upstream dependency to replace during a binding update.


## Compatibility and diagnostics

See [tested profiles and read-only diagnostics](docs/compatibility.md) for
compiler/dependency versions, setup recovery actions and upgrade checks.
See the [validation archive](docs/validation/README.md) for results from earlier releases.
