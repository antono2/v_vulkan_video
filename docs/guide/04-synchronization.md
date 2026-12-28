# 4. Make queue order and image reuse explicit

Video decode and graphics may use different Vulkan queues. Recording commands
in source order does not, by itself, make data visible across queues. This
chapter follows the synchronization path and the output-image reuse rule.

## Follow one submission

[`update_decode_video`](../../player_decode.v#L8) waits on the upload slot's
fence before filling its mapped bitstream buffer. It flushes the encoded bytes,
records the decode and tags the output with its display order. At a loop
boundary, a separate session reset waits for the previous copy to finish.

[`VideoPlayer.update`](../../player_presentation.v#L112) submits the decode on
the video queue. A semaphore makes the graphics queue wait for decoding before
it copies the result to the display image. The copy restores the source layout,
prepares the display image for sampling and signals a second semaphore. The
next decode waits for that signal before reusing the reference image. The
copy fence also protects host access to the slot's readback buffer.

[`VideoDecodeApp.run`](../../app.v#L362) submits rendering on the same graphics
queue after the copy. Swapchain acquisition and presentation use separate
semaphores. The [acquire call](../../app.v#L381) passes the image-available
semaphore and the graphics submission [signals render completion](../../app.v#L485).

```mermaid
sequenceDiagram
    participant CPU
    participant Video as Video queue
    participant Graphics as Graphics queue
    CPU->>CPU: Wait for slot fence, write and flush bitstream
    CPU->>Video: Submit decode
    Video-->>Graphics: Signal decode completion
    Graphics->>Graphics: Copy picture and transition layouts
    Graphics-->>Video: Signal copy completion for next decode
    Graphics-->>CPU: Signal upload-slot fence
    Graphics->>Graphics: Sample display image and render swapchain
```

Image barriers in [`video_decode_pre_barrier`](../../player_decode.v#L334) and
[`copy_decoded_frame_to_output`](../../player_decode.v#L183) describe access and
layout transitions. The semaphores order work between queues. These solve
different problems: a layout name alone does not wait for a prior queue's
writes, and a semaphore alone does not describe the next image layout.

## Retire rather than immediately recycle

Presentation may replace the current output view while an earlier graphics
submission still samples it. [`retire_current_output`](../../player_presentation.v#L30)
marks that image for later reuse; [`reclaim_output_textures`](../../player_presentation.v#L15)
returns it to the free pool only after enough later render submissions have
begun. This design relies on the app's one fence per swapchain image and
ordered graphics submissions. [Resize](../../app.v#L502) waits for the device to become idle
before rebuilding swapchain-dependent resources.

**Invariant:** neither a mapped bitstream region nor an output image is
reused until the submissions that consume it are complete. Preserve this rule
if you change the number of frames in flight or introduce another queue.

## Alternatives for another renderer

A timeline semaphore can attach explicit completion values to frames and
make image retirement independent of a fixed swapchain image count. A render
graph can own barriers and resource lifetimes if it models video decode and
cross-queue dependencies. A single-queue design can simplify ordering on
devices that support the required operations together, but it still needs
correct image access and layout transitions. Pick one completion model and
make every reusable resource refer to it; mixing an old frame-count heuristic
with a new submission scheme invites premature reuse.
