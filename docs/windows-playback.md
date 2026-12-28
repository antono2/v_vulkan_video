# Windows playback qualification

These results cover the Windows x64 player at `b625ca3`, built with MSVC
14.44 and the Vulkan 1.4.309 SDK. The GeForce RTX 5060 ran NVIDIA driver
610.88 with coincident H.264 output and separate graphics and decode queues.

## Reproduce the frame comparison

From the project root, use a Visual Studio x64 developer PowerShell with
the [Windows build prerequisites](../BUILDING.md#windows-x64-source-bundle),
PowerShell 7.4 or newer, FFmpeg on PATH and the Khronos validation layer.
Choose an unused evidence directory and allow about 1 GiB for raw frames.

```powershell
$env:V_C_ERROR_BUG_REPORT_DISABLED = '1'
v run scripts/build_windows.vsh --verify
pwsh -File scripts/verify_windows_playback.ps1 -Player .\dist\vkvideo-windows-x64\v_vulkan_video.exe -EvidenceDirectory .\dist\playback-evidence
```

For release verification, point `-Player` at the executable extracted from
the release ZIP. The script checks that the validation DLL loaded, requests
synchronization validation, checks diagnostics and compares each display-order
NV12 frame to FFmpeg without display rotation. It leaves the frames and logs
in the evidence directory. Separately check rendered orientation, colour,
loop timing, minimize/restore and shutdown on the desktop.

## Results and limitations

- Both V 0.5.2 and 0.5.3 passed the Windows package audit and all eight
  software test files. The 0.5.2 executable imports `VCRUNTIME140.dll`
  from the system. Include the [Microsoft Visual C++ v14 x64 runtime](https://learn.microsoft.com/en-us/cpp/windows/latest-supported-vc-redist)
  in the prerequisites for that ZIP. The 0.5.3 executable had no direct
  dependency on this DLL.
- The extracted 0.5.3 package matched 1,306 frames with validation enabled.
  Alongside the two script fixtures, the extended run covered the rotated
  default clip (737 frames), nonzero parameter ID (5) and multislice (24).
  The 0.5.2 package launched via `run.bat` from a different working directory
  with spaces, loaded the bundled GLFW and ImGui DLLs, displayed the rotated
  sample upright at 125% scaling and exited cleanly on Escape and window close.
- Both V 0.5.2 and 0.5.3 builds matched all 240 Elephants Dream frames and
  300 Big Buck Bunny 360p frames under validation. The latter also passed
  with all layers disabled. The comparison covers decoded pixels before
  colour conversion and display transforms.
- In ordinary runs each clip played for 45 minutes with its expected 8- or
  10-second loop and a clean exit. A separate campaign verified changing
  frames and clean exits in 100 launches. Earlier intermittent access
  violations in the NVIDIA driver during video submission have no confirmed
  cause. Retain crash and driver details if they recur.
- Keep handle wrapping disabled on Windows. The player requests
  `unique_handles=false` when validation is requested and the layer exposes
  `VK_EXT_layer_settings`. Core and synchronization checks can stay enabled.
  Layer 1.4.370 crashed in all eight explicit wrapping trials and all eight
  default trials. Layer 1.4.309 sometimes crashed or returned incorrect frames.
  Check the layer's startup diagnostics when changing versions or settings.
- Remaining checks include distinct decode output on compatible hardware,
  limited/full-range BT.601 and BT.709 comparison with VLC, and running
  the ZIP on a Windows machine without development tools. Repeat Linux
  hardware playback before publishing because queue and buffer changes
  apply on both platforms.

## TODO — investigate the long-term heap ceiling

Measure allocation rate and private bytes beyond 45 minutes. From the
one-minute baseline, private bytes grew by 34.52 MiB for Elephants Dream
and 45.52 MiB for Big Buck Bunny. In matched instrumented runs, Boehm heap
growth accounted for 33.38 and 43.54 MiB respectively. Estimated occupancy
after five natural collections per clip stayed near 2.6 and 4.6 MiB.
ImGui and Vulkan live allocation counts and GPU memory stayed stable.

A control that held the last frame for the remainder of a 25-minute run
also grew its heap by 16 MiB. Compare that control with continuous looping
and profile per-frame allocations before changing collection policy. No
application leak was confirmed, and the long-term ceiling remains unknown.
