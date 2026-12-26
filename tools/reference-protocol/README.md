# Protocol 68 and 71 comparison

Run from the repository root with `REF` pointing to the unmodified ioquake3 source root.
The C build compiles the message and Huffman code and the portion of net_chan.c
through Netchan_Process. A capture function feeds outgoing datagrams directly to
the reference receiver. Zero initialization makes the unused trailing byte of
byte-aligned adaptive streams deterministic.

```sh
sh tools/reference-protocol/build.sh "$REF"
odin build tools/reference-protocol/compare -thread-count:2 -o:speed -out:build/protocol
build/reference-protocol > build/c.txt
build/protocol > build/odin.txt
cmp build/c.txt build/odin.txt
diff -u build/c.txt build/odin.txt
build/reference-protocol tables | cmp - src/protocol/tables.odin
odin test src/protocol -thread-count:2 -define:ODIN_TEST_THREADS=2 -out:build/test-protocol
```

The two drivers use seed 0x23109. Each record has a category, decimal case
number and space-separated hex values. Wire bytes precede the decoded bytes.
State and float representations use little-endian memory order. The first
100,000 cases cover signed and unsigned bit widths, commands, entities and
players. The remaining 384 cover fragmentation in both directions and adaptive
streams using all 256 symbols. The 64 protocol 68 cases use the client and
server message encoders from ioquake3 before fragmentation.

Initialize Message with a zeroed output slice or the exact input length.
Check the returned success flag before using the result. For compressed
messages, size includes a spare byte when the bit count is byte aligned.
Channel.receive checks sequencing, the protocol 71 header checksum and fragment bounds.
The checksum does not cover the payload. Unfragmented packets have no embedded
length, so the message parser must check each required field. Arbitrary byte
changes can still produce valid messages.

Adaptive compression and decompression take disjoint slices starting just
after the cleartext header. Compression fails if the reference encoder would
clip a prefix. Decompression rejects incomplete streams and oversized output
instead of returning partial data.

## Where it is stricter than C

No packet that ioquake3 sends is affected:

- A fragment must fill its packet exactly, the first one must have full length, and a packet from
  1300 bytes of payload must be a fragment. C also takes others.
- An early fragment of a later message does not throw away the one being put together.
- A string that is too long for its buffer fails. C cuts it and goes on in the middle of it.
- Compressed data that ends early or is too long fails. C gives back the part it could read.
