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
Bad remote-console passwords also consume a separate global budget. To bound
work before decompression the source check includes malformed requests and
connect packets. All connectionless reply types share the outbound limit.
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
