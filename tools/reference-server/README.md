# Server comparison

Set `REF` to the ioquake3 source root. Run from the repository root.

```sh
mkdir -p build
odin test src/net -thread-count:2 -define:ODIN_TEST_THREADS=2 -out:build/net-tests
sh tools/reference-server/build.sh "$REF"
```

The comparison compiles SVC_Info and SVC_Status from sv_main.c with the
reference info-string implementation. Both drivers use the same settings,
client slot, score, ping and challenge. The records contain the entire
connectionless reply in hex, including its four-byte prefix. The C fixture
bypasses rate limiting so the packet comparison can run at a fixed clock.

The network package lives at src/net and is named network to coexist with
core:net. Use a separate nonblocking socket per address family. A nil address
denotes engine loopback. Supply a receive buffer with one extra byte to detect
truncation. The UDP test binds only IPv4 loopback. The IPv6 test covers address
parsing and formatting without opening a socket.

The source limiter ignores the UDP port. A ten-request burst drains by one
per second per source. The shared outbound burst drains by one every 100 ms.
Only getinfo, getstatus and getchallenge share this outbound limit. Remote
console checks the source limit and uses a separate global budget for failed
passwords. Connect and unrecognized commands consume neither bucket.
Oversized packets, incomplete compressed connects and overlong request lines
are discarded. Remote-console command text is only available after successful
authentication.

## Server messages

```sh
odin test src/server -thread-count:2 -define:ODIN_TEST_THREADS=2 -out:build/server-tests
sh tools/reference-server/messages.sh "$REF"
```

The message driver builds the original SV_SendConfigstring,
SV_SendClientGameState, SV_UpdateServerCommandsToClient, SV_EmitPacketEntities
and SV_WriteSnapshotToClient against deterministic server state. It compares
short and chunked configstrings, gamestates and both full and delta snapshots.
The capture writes the final service EOF that normally precedes transmission.
The C build initializes padding to zero for reproducible comparisons.

The receiver validates complete client messages, including their EOF, before
applying reliable commands or moves. Bad sequence numbers and acknowledgments
are ignored. Challenges use fresh random values and a successful connection
consumes its challenge. The host owns the send callback and must use or copy
the supplied datagram before returning. Remote-console output is limited to
one bounded reply. The server supports protocol 71 without legacy encoding,
voice or file downloads.

## Game session

Set `Q3_ROOT` to the installation directory containing baseq3.

```sh
odin build tools/reference-server/smoke -thread-count:2 -o:speed -out:build/server-smoke
build/server-smoke "$Q3_ROOT"
```

The fixture reads qagame through the filesystem and runs it in the interpreter.
It supplies two synthetic spawn records and an empty world. It disables game
logging and opens no sockets. A protocol client exchanges datagrams through the
server callback, completes the challenge and compressed connect, reads the
gamestate, sends a pure response and moves, decodes snapshots, disconnects and
waits for the slot to expire. The output gives the number of ticks, simulated
milliseconds, total snapshots and delta snapshots. No game files are copied.

Call init and begin_level before start_game. Keep the Game, filesystem and map
alive until stop_game returns. Stop the game before clearing map memory or
destroying the server. Supply a complete World callback table for a loaded
map. The first parameter borrows the map, leaf reads its cluster and area,
model_count includes model zero, and the trace callbacks translate collision
results to the 56-byte game ABI. The server maintains links, applies ownership
and visibility filters and walks portal views. Collision and PVS data come
from the map callbacks. An empty World is for fixtures only.

Guest spans mask the starting address and reject a range crossing the memory
boundary. Typed arguments also require proper alignment, shared entity
pointers must identify a complete registered record, and output strings need
room for a terminator. File handles are per game. Writes are restricted to
mutable home files, buffered up to 64 MiB and flushed on each write. Seeks
outside the current contents are refused. Bot allocation returns -1 and
bot library and debug drawing services are disabled.

## Dedicated program

Run from the project root. Set Q3_ROOT to the directory containing baseq3.
The default bind address is 127.0.0.1. Select another numeric address with
`+set net_ip ADDRESS`. Set fs_homepath explicitly to enable home file writes.

```sh
./build.sh
build/iodinquake3 +set fs_basepath "$Q3_ROOT" +set net_port 27960 +map q3dm17
```

The terminal accepts map, devmap, map_restart, killserver, kick, clientkick,
status, serverinfo, systeminfo, dumpuser and quit. Ctrl+C and SIGTERM request
clean shutdown on Linux. Windows handles Ctrl+C and Break, and allows up
to 4.5 seconds for cleanup on close, logoff or shutdown if the OS permits.
EOF stops terminal reads and leaves the process serving packets. A final
unterminated command runs once. The process sleeps between polls. Commands longer than 1023 bytes,
including lines containing a NUL, are discarded. A map load from inside a
running game syscall drops the map to avoid unloading an active interpreter.
Queue map changes with the command buffer.

A normal map change checks existence before shutdown, applies latched server
settings and keeps occupied slots. Each connected client receives a fresh
gamestate on its next packet. Fast restarts retain the map, checksum feed,
baselines and channel state. They restore a saved copy of the VM data in
place and advance the server ID. A change to sv_maxclients or g_gametype
forces a full load. The VM image consumes one extra data segment in the hunk.

```sh
sh tools/reference-server/admin.sh "$REF"
python3 tools/reference-server/program.py
python3 tools/reference-server/program.py "$Q3_ROOT"
build/server-smoke "$Q3_ROOT" maps
```

The first check compares console text from the original status, dumpuser and
clientkick commands with identical synthetic clients. The Python checks run
the dedicated executable with partial input, EOF, quit, a malformed map and
an invalid bind. On POSIX they also send SIGINT and SIGTERM. With an installation supplied
they query the running program over loopback UDP while a terminal line is
incomplete, then request a restart, map change and shutdown. On POSIX a second run
checks getinfo after EOF before ending the server with SIGINT.

The maps variant of the protocol client drives the server directly with the
same packets as the empty-world fixture. It checks a grounded player on
q3dm17, chooses a level route using BSP traces, then sends movement commands
and verifies the wall stop in decoded snapshots. It checks a delayed restart
without another gamestate, the new server ID, a change to q3dm1, a second pure
handshake and disconnection.

## Long-running servers

At the 0x70000000 ms guard, shutdown releases clients, clears challenges,
rate limits, clocks and ID counters, then queues the current map for a fresh
load. The frame clock and ID counter have their own guard in case they run
ahead of game ticks. An idle process resets its clock without loading a map.
This keeps the signed 32-bit frame clock from wrapping at 24.9 days. IDs
increase within a session and start again at the new frame time (at least
one). The game seed uses the new frame time. Both can repeat across a full
shutdown. The checksum feed is drawn independently on each full load.
The maps fixture forces rollover with an active client and verifies that a
fresh client can join the reloaded map.

## Timed session for a stock client

After building the executable, run the following for a 90-second session.

```sh
python3 tools/reference-server/timed.py "$Q3_ROOT" 90
```

Connect to 127.0.0.1:27960 or select another port with `--port N`. The script
starts q3dm17 with sv_pure enabled, sends status every three seconds from map
startup and ends with quit.

## Server play test

Run on Linux from the repository root. Set Q3_ROOT to the installation
directory and RELEASE to the reference directory containing ioq3ded and
ioquake3. These runs use temporary homes and pure mode. Every local UDP
socket binds to 127.0.0.1. Build both programs before starting a test.

```sh
mkdir -p build
odin build src -thread-count:2 -o:speed -out:build/iodinquake3
odin build tools/reference-server/players -thread-count:2 -out:build/players
play() { python3 tools/reference-server/play.py "$Q3_ROOT" "$@"; }
play duel
play controls
play tdm
play ctf
play stock --client "$RELEASE/ioquake3"
play bench
```

Each invocation creates one dedicated process. Append `--ref "$RELEASE/ioq3ded"`
to substitute the reference server, `--bad` to enable the packet relay, or
`-v` to show received commands and connection transitions. The stock check
starts one offscreen client with software rendering alongside one scripted
peer. It checks chat delivery and the disconnect log. The other checks use
src/client with a separate UDP socket, sequence space, command history and
snapshot history for each player.

* **duel** checks both players' movement, machine-gun hits, ammunition,
  deaths, a 2–1 result, the fraglimit exit in games.log, intermission in
  both snapshots and entry to q3dm17 without reconnecting.
* **controls** checks the warmup countdown and automatic restart, an explicit
  restart, two vote results, full-server refusal, a voluntary departure and
  rejoin, a silent player's timeout and a name-based kick.
* **tdm** checks balanced automatic assignment and a team frag.
* **ctf** reads the two flag origins from the installed BSP. It checks the flag
  state on both clients, the capture award and the resulting team score.

These are short rules tests. The servers run devmap so setviewpos can stage
close-range firing and flag touches. The aim calculation follows the other
player's last decoded position. Weapon input, damage, respawn, flag touches
and scoring go through the normal game VM. The CTF test does not navigate
between bases. Chat flood protection and the reconnect delay are disabled
for the scripted bursts.

The relay uses seed 7143, delays packets by 12–33 ms, adds 97 ms to every
eleventh packet, drops every nineteenth and duplicates every thirteenth.
Connectionless packets get the base delay only. Each direction must observe
actual drops, duplicates and out-of-order deliveries. In each impaired
two-player scenario the script also checks six numbered chats at both ends,
each delivered exactly once, and acknowledgment of the client commands.
Packet counts vary with scheduling. The checks compare match outcomes,
not identical packet timings or random spawn choices.

### Comparison criteria

Compare the tab-separated play lines from the same scenario on the two
executables. The four gameplay results match both directly and through the
relay. A 2–1 duel, warmup and voting sequence, 1–0 team frag and 1–0 flag
capture are checked as outcomes. Two differences in the control transcript
are expected with the current server.

* The refusal in connect.odin ends with a period. SV_DirectConnect in
  sv_client.c sends the same text without the period.
* SV_DropClient broadcasts a print command before removing the client. The
  Odin drop path notifies the departing player directly and omits the
  broadcast. It immediately transmits a final snapshot, so the silent
  player can receive the timeout reason. The C timeout path frees the slot
  before its next scheduled snapshot. The test checks the server's
  ClientDisconnect log for all three departures.

Server IDs use different clock origins. The Odin frame clock starts after
binding, while the C common frame clock includes startup. The script checks
advancement across a restart. Initial IDs, slots assigned in arrival order,
shot counts, packet counts and the order of independent player messages can
vary with real time, spawn selection, weapon spread and delivery order.

### Timing

Use `play bench` followed by `play bench --ref "$RELEASE/ioq3ded"` on the
same idle system. Both use q3dm1 at 20 Hz with eight pure connections
sending movement commands. Allow two seconds to settle, then measure 15
seconds. Divide scheduled main-thread CPU nanoseconds from Linux
/proc/PID/schedstat by the frame count from the first player's snapshot
time advance. This includes packet work and game execution, excludes sleep
and the separate player process, and is an average over the run. The wall
interval includes sleep. All eight clients must continue advancing and
acknowledging commands. Use the reference defaults (vm_game 2) and an
optimized Odin build. The comparison does not isolate interpreter cost or
measure worst-case frame latency.

One paired run with the settings above gave the following measurements.

| Server | Frames | Mean CPU ms/frame | Mean wall ms/frame |
| --- | ---: | ---: | ---: |
| Odin | 301 | 3.5245 | 49.840 |
| ioq3ded | 300 | 1.8365 | 50.012 |

Both kept the target cadence. The CPU ratio was 1.92 in this sample.
The offscreen client also joined, chatted and disconnected on both servers.
