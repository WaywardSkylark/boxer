# Vulkan start

From the project root, use Odin with vendor:vulkan, vendor:sdl3 and a
matching SDL3 library. The application requires a Vulkan 1.2 loader and
device. The window path uses SDL's required surface extensions and
VK_KHR_swapchain. The PNG path loads Vulkan directly and opens no window.

## Build

The committed SPIR-V is embedded at compile time. After editing GLSL run
`sh src/render/shaders/build.sh`. Its commands, run in src/render/shaders,
are

```sh
glslc --target-env=vulkan1.2 scene.vert -o scene.vert.spv
glslc --target-env=vulkan1.2 scene.frag -o scene.frag.spv
glslc --target-env=vulkan1.2 map.vert -o map.vert.spv
glslc --target-env=vulkan1.2 map.frag -o map.frag.spv
```

```sh
sh tools/render-check/build.sh
sh tools/render-check/test.sh
tools/render-check/build/render-check --png frame.png
```

The CPU tests and spirv-val need no display or GPU. They exercise the
three decoders with generated images in a temporary files mount, name
precedence, the missing grid, mip filtering, zero-size frames and the
device error latch.

For a native build on Windows with SDL3.lib available to the linker and
SDL3.dll on the search path, use `odin build tools/render-check
-thread-count:2 -out:render-check.exe`. Use the same flags below.

## Run

With no arguments the program opens a window. F11 toggles fullscreen,
V toggles vsync and Escape exits.
Pass `--root DIR` to use two virtual game pictures from
DIR/baseq3 in place of the landscape cards. No game files are needed by
default. Missing or undecodable images show the grid. The classic
renderer lookup order is an explicit supported extension first, then
TGA, JPG, JPEG and PNG, skipping the failed loader.

`--png FILE` renders a fixed 960 by 600 frame to an optimal RGBA8 image,
copies it into coherent host memory and writes it with core:image/png.
`--stress` requests 1,000 successful presentations, a size change every
50 frames including frame zero, two fullscreen round trips, two vsync
changes, a minimize/restore request and a forced device restart midway.
The compositor may ignore minimize. The program also submits a zero-size
frame to the skip path. The restart injects a loss result before drawing
on a healthy device. It checks the renderer restart branch only. It leaves
loss during submission or presentation, client menu recovery, loading the
next map and physical device loss untested.

Use `--validation` to explicitly request VK_LAYER_KHRONOS_validation.
The Linux check enables synchronization validation and runs both PNGs and the window stress test, captures the
layer's output, compares the files with cmp, and checks the frame counts.

```sh
bash tools/render-check/validate.sh
```

It creates its own headless sway socket and removes desktop display
variables before starting any graphics process. It expects the local
validation-layer installation under ~/.local/opt/vulkan-layers/usr.
Logs and images are local to the ignored tools/render-check/build folder.

## Recording client frame times

The frame recorder is off in normal builds. To measure the game client
on Linux, run these commands from the repository root with `Q3_ROOT` set
to the directory containing `baseq3`. This opens a game window.

```sh
mkdir -p build/frame-home
odin build src -o:speed -thread-count:2 -define:FRAME_RECORD=600 -out:build/frame-test
./build/frame-test +set fs_basepath "$Q3_ROOT" +set fs_homepath "$PWD/build/frame-home" \
    +set r_swapInterval 0 +set com_maxfps 125 +map q3dm1 >build/frames.log
```

After 120 active warm-up frames, the client collects 600 frames, writes
the results to standard output and quits. Each `FRAME` row gives the total
interval and time in events, server, client game, drawing, waiting and
other work in microseconds. `STATS` reports each column's median, 95th
and 99th percentiles, worst time and count above 1.5 times its median.
These are CPU-side elapsed times. They include waits and cannot directly
measure when the display shows a frame.

## Lifetimes

One renderer owns the process-wide Vulkan dispatch at a time. The caller
retains the window, error latch and CPU source pictures. Call shutdown
after any start attempt. Device-lost results latch a Drop. After unwinding,
the outer loop destroys the renderer, calls finish_frame, starts a new
device and uploads the retained pictures again. Other Vulkan failures
return Fatal. A missing file is an ordinary lookup miss. Engine file
errors propagate through the existing latch.

The graphics and presentation queues may share a family. With vsync on,
the renderer uses FIFO. With vsync off, it prefers immediate, then mailbox,
then FIFO. FIFO requests `max(3, surface minimum)` swapchain images.
Immediate and mailbox request `max(3, surface minimum + 1)`. A nonzero
surface maximum caps either request.

All modes rotate through two command slots, each with a command buffer
and submission fence. The game loop acquires an image before reading
the frame clock and sampling input. In FIFO the CPU waits on an acquire
fence for the display to release the image. In immediate and mailbox
modes the GPU waits on a per-slot acquire semaphore at color output,
so the CPU can prepare the frame in the meantime. Each swapchain image
has its own presentation semaphore and depth attachment.

An out-of-date acquisition skips submission and leaves the submission
fence signaled. A suboptimal image can still be drawn before the swapchain
is rebuilt. Resize waits for idle before retiring the target resources.
The pipeline cache lasts until the device is destroyed.

Optimal images are suballocated by memory type and alignment in blocks
of at least 16 MiB, grouped by target or texture lifetime. Descriptor
pools grow in batches of 1,024 picture sets. Three 4 MiB ranges in one coherent staging
buffer rotate under separate fences. Large mips are split by rows.
One ring submission batches copies across pictures and mip levels.
Filtering on the CPU avoids depending on optional blit support. Decode
checks headers first and caps images at 8,192 per side and 16 Mi pixels.
