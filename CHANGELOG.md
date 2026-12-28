# Changelog

## Unreleased

- Synchronize H.264 decode and graphics copies explicitly. Wait for the
  previous copy before resetting the decode session at a loop boundary, and
  wait for a copy to complete before reading its host-visible buffer.
- Allocate an ImGui texture descriptor pool that meets the docking backend's
  image and sampler requirements.
