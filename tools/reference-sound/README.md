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
For music and movie samples the C driver uses unity effects volume to
match the original independent raw gain. Spatial streams keep ioquake3's
effects gain. The sound tests check music smoothing and the movie slider
independently of that comparison.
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
the application side. Pass a sample cursor and audibility to pump. It
queues stereo S16 frames, clears queued data on a mute transition and
advances the mixer silently while muted. The client reads s_initsound before opening
the device. s_muteWhenMinimized and s_muteWhenUnfocused both default to 0. A dry queue increments
underruns. Pass device removal events to lost. The next pump reopens the
default device. Close the stream before shutting down SDL.

## RoQ video

```sh
SDL_AUDIODRIVER=dummy odin test src/video -thread-count:2 -define:ODIN_TEST_THREADS=2
sh tools/reference-sound/video.sh "$Q3_ROOT"
```

The Linux comparison takes the installed baseq3 directory's parent. It uses
anonymous memory for each compressed input. The unmodified cl_cin.c interrupt
and the Odin decoder each emit hex records into pipes. cmp checks every RGBA
byte and every sample delivered to the raw mixer, including the channel count.
No audio device, video window or decoded output file is used. Supply only
trusted original archives to the C reference driver.

Pass open a zero-initialized Decoder and the complete compressed file. Retain
those bytes until close. Call next until Frame, Samples, Held, End or Invalid.
Frame exposes width, height and rgba in row order. Samples exposes pcm at
22050 Hz, width 2, with channels set for sound.raw. Both views borrow decoder
storage. The caller schedules output using fps. Setting hold takes precedence
over looping. JPEG and hang chunks are skipped as in the reference.

Two details matter at EOF. The reference counts the initial payload as eight
bytes. With an eight-byte first payload it stops before displaying the final
chunk. A larger first payload can leave room for repeat frames when consecutive
equal-sized VQ chunks leave the final header in the lookahead buffer. The
decoder bounds this replay by the reference byte count, with no reads beyond
the file. It does not attempt to interpret stale memory as arbitrary chunks.
Zero codebook flags with exactly 1536 payload bytes denote a small-only table.
Dimensions must be positive multiples of 16, with at most 512 times 512 pixels.
