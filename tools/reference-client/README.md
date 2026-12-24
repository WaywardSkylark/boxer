# Protocol 71 client checks

Run from the project root, with the pinned engine source at reference and its Release
binaries in build/Release. Q3_ROOT is the installed game directory.

```sh
odin test src/client -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:build/client-tests
sh tools/reference-client/check.sh
sh tools/reference-client/live.sh "$Q3_ROOT"
```

The comparison extracts unchanged packet and snapshot functions into the build
directory. C writes a synthetic stream containing full frames and deltas. Both
clients consume those same bytes. Compare the compressed connect request, every
player and entity state and each datagram, including the channel header. The
fixture varies packet duplication and the number of moves sent each frame.

The live test binds only to IPv4 loopback. It starts the reference dedicated
server with a temporary home on port 28971, opens the referenced files, sends
the pure reply and waits for acknowledgment and twenty delta frames.

Allocate Client at a stable address. Its buffers and config strings are borrowed
until the next update. Supply a synchronous send callback and call tick with
monotonic milliseconds. Feed datagrams through packet, enqueue reliable text
with queue, and push input samples before write_packet. After a gamestate,
open the required files before calling send_pure. The caller owns the file
system and socket. No download, voice or legacy protocol handling is included.

If very short userinfo cannot be compressed within the reference prefix budget,
the client pads outside the closing quote with spaces to avoid a clipped prefix.
The server tokenizer ignores them. Invalid messages end the connection, except
for missing snapshot bases which request a full frame on the next move.
