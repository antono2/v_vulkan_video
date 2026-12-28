# Changelog

## Unreleased

- Give each upload slot its own mapped H.264 bitstream buffer. Wait for the
  previous graphics copy before reusing a slot or resetting the decode session
  at a loop boundary. Wait for the copy fence before reading back a frame.
- Add sampled-image and sampler descriptors to the existing ImGui descriptor
  pool for the docking backend.
- Document the Visual C++ x64 Redistributable required by the Windows package
  and provide a PowerShell helper for validating Vulkan Video playback.
