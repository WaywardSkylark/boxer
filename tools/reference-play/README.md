# Client program comparison

From the repository root, with an unmodified ioquake3 source directory and an installed game directory containing baseq3:

```sh
odin build tools/reference-play -thread-count:2 -o:speed -out:build/play-test
sh tools/reference-play/check.sh "$REFERENCE" "$GAME"
```

The test opens a temporary home, runs the menu and local q3dm1 with a recording renderer, moves forward, restarts the level during 300 active frames, plays the recording through the end marker and quits. The tracking allocator panics on invalid frees and the test fails on outstanding allocations. The fixture uses 16 ms frames and 50 ms timedemo steps.

Each sequenced datagram through frame 300 gets two records, the client state and the bytes. The harness supplies C with the observed server IDs, feed, acknowledgments, command ring, reliable strings, qport, snapshot flags and message numbers. C runs CL_FirstSnapshot for the active transition and CL_WritePacket with its own outgoing history and network channel. The connected and primed transitions are inferred from the first packet and gamestate message number. This checks serialization and state at send time. It excludes the connectionless handshake and teardown and does not independently measure real-time input or server scheduling. The state file is a local, native-layout test fixture for this run only.

## Frame order

The host waits for com_maxfps, pumps input and packets, executes commands, scales elapsed time, steps the server, pumps events and executes commands again. Loopback drains client-bound messages before server-bound messages in each pass. The client advances realtime, sends commands, checks retries and timeout, sets snapshot time and draws. Unlike C, the server has a separate console, filesystem and hunk. Map commands copy server settings into it. This lets the UI survive a server hunk reset. Client teardown releases the game module before restoring the UI mark and clears the hunk after UI shutdown. UDP polling is bounded per pass. The connection parser identifies an active snapshot at receive time and the client clock adopts it after sending the frame's command. The timeout check shares the resend step so the last command can precede a timeout.

Pass a third argument `scene` to check.sh to send the same module calls through the CPU renderer, including late resource registration and video slots. Neither variant creates a window or a graphics device. Both use SDL's dummy audio output, require submitted audio, restart sound and play the installed logo through the video decoder.

## Window and dedicated modes

```sh
odin build src -thread-count:2 -o:speed -out:build/iodinquake3
build/iodinquake3 +set fs_basepath "$GAME" +set fs_homepath "$TEST_HOME" +set r_validation 1
build/iodinquake3 +set fs_basepath "$GAME" +set fs_homepath "$TEST_HOME" +set r_validation 1 +map q3dm1
build/iodinquake3 +set dedicated 1 +set fs_basepath "$GAME" +set net_port 0 +set g_log "" +map q3dm1
```

Use a fresh writable directory for TEST_HOME. Without an override, the client uses its own iodinquake3 directory under the per-user local data directory on Linux or APPDATA on Windows. It writes q3config.cfg on changes to archived variables or key bindings. The browser uses the native servercache.dat layout for IPv4 global and favourite entries. The browser requests the master list on globalservers. The default IPv4 socket also carries LAN broadcasts, ping and status requests.

The client restarts the renderer on level registration, including transitions to the menu. The window survives, with resize events coalesced before restarting so the modules receive updated dimensions. Loading is synchronous. The console appears immediately and uses the fixed-width character atlas. The mixer uses installed WAV assets and PCM from RoQ files. Cinematic frames are uploaded by slot, with wall video names supplied by the scene.

## UDP reference server

```sh
python3 tools/reference-play/remote.py "$GAME" "$IOQ3DED"
```

The optional check starts the reference dedicated server on 127.0.0.1 and uses temporary homes. It checks the favourite cache on disk, info and status replies, archived settings, two pure client sessions with vid_restart, disconnect and reconnect, and recovery to the menu after a missing demo. Dual-protocol servers can advertise 68 in the browser while accepting protocol 71 connections. The test never queries a public master.
