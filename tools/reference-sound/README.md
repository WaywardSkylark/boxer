# Sound and cinematic checks

Run from the project root through the build queue. All tests are silent.
The C drivers use the pinned source in reference without modifying it.

```sh
sh tools/reference-sound/check.sh
SDL_AUDIODRIVER=dummy odin test src/sound -thread-count:2 -define:ODIN_TEST_THREADS=2
```

The mixer fixture uses deterministic sample bytes. It compares two resampling
ratios, stereo output across paint blocks, four raw formats, local and spatial
effects, merged and moving loops and the order of replacement in a full pool.
The C allocator zeroes its chunks. The port treats unused Doppler padding as
zero rather than reading uninitialized memory.

Initialize a Mixer before use. Keep each Effect at a stable address until
all its channels are stopped. Call listen after updating entity positions
and loops. Pass elapsed milliseconds to start and absolute sample-pair
positions to raw and mix. Submit raw blocks no larger than the 16384-frame
ring after conversion. Call stop_all before releasing effects or discarding
the mixer. The mixer has no device dependency.

The WAV reader checks the RIFF envelope, chunk bounds, PCM format, complete
frames, channel count and rate. These checks intentionally reject malformed
inputs the old reader could misinterpret. Effects are mono. Stream sources
can also be stereo.
