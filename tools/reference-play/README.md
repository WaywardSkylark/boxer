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
