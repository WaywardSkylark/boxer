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

## Music and device output

`sh tools/reference-sound/audio.sh` tests WAV streaming, SDL3 on its dummy
driver and Vorbis decode and rewind on a short file of zero samples. It
needs SDL3, ffmpeg, cc and ar. The optional src/sound/vorbis adapter uses
Odin's own STB binding. The script builds its missing native archive locally
and stages the binding under build/sound/stb. Use
`-collection:stb=build/sound/stb` for this adapter after that step. The
mixer and SDL output build without this collection.

Use wav_source or vorbis.open, then start_track. These sources borrow the
compressed or PCM file bytes. Decoding and queueing are incremental. Keep
the underlying memory live through stop_track, then close each Vorbis handle
once. An omitted loop reuses the intro. Stream zero is shared with cinematics.
Stop the track before switching it to cinematic audio.

The optional src/sound/output layer expects SDL audio initialization on
the application side. Pass a sample cursor and focus state to pump. It
queues stereo S16 frames, clears queued data on a focus transition and
advances the mixer silently while unfocused. A dry queue increments
underruns. Pass device removal events to lost. The next pump reopens the
default device. Close the stream before shutting down SDL.
