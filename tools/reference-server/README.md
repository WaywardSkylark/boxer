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
