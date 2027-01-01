# Changelog

## 0.3.0

- Give each upload slot its own mapped H.264 bitstream buffer. Wait for the
  previous graphics copy before reusing a slot or resetting the decode session
  at a loop boundary. Wait for the copy fence before reading back a frame.
- Add sampled-image and sampler descriptors to the existing ImGui descriptor
  pool for the docking backend.
- Document the Visual C++ x64 Redistributable required by the Windows package
  and provide a PowerShell helper for validating Vulkan Video playback.
- Complete H.264 reference marking and scaling-list handling for additional
  streams, and select coincident or distinct decode output when supported by
  the driver.
- Recover from a missed X11 window mapping notification. The Ubuntu package
  uses X11 or XWayland and requires a working `DISPLAY`.
- Use Dear ImGui docking v0.4.0 and provide an opt-in `--imgui-demo` playback
  overlay.
- Verify dependencies and package contents during fresh Linux and Windows
  setup, and include build provenance with the packaged player.
