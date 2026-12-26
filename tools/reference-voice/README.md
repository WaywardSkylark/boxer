# Voice chat with ioquake3

Two clients join a server on 127.0.0.1 and speak in turn. Tones of 500 and
800 Hz stand in for their voices. SDL's disk driver reads each microphone
from a file and writes what the client hears to another, so the check needs
no microphone and makes no sound. It passes when each client hears the
other's tone for two to four seconds and never its own.

The server and both clients can be of either engine. Build the reference as
in [docs/reference.md](../../docs/reference.md), with `USE_VOIP=ON` and
`USE_CODEC_OPUS=ON`. Its client opens a small window, for which a virtual
display will do. `voice-client` is this engine's client without a window.

```sh
./build.sh
odin build tools/reference-voice -thread-count:2 -out:build/voice-client
export DISPLAY=:99
R=reference-build/Release
for server in build/iodinquake3 "$R/ioq3ded"; do
    python3 tools/reference-voice/voice.py "$GAME" "$PWD/$server" "$PWD/build/voice-client" "$PWD/build/voice-client"
    python3 tools/reference-voice/voice.py "$GAME" "$PWD/$server" "$PWD/$R/ioquake3" "$PWD/build/voice-client"
done
```

ioquake3 puts arriving speech at the current time, which its mixer may
already have passed. With its default `s_mixahead` and `s_mixPreStep` its
player hears gaps, also when an ioquake3 client speaks. The check sets both
low. This engine starts at the first sample not yet mixed.

A run takes under a minute. It is timed, so run it on a machine that is not
busy. `VERBOSE=1` prints the messages about sound from every program.
