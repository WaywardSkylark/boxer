# Bot script comparison

From the repository root on Linux, with the installed game directory in
`Q3_ROOT` and the ioquake3 checkout in `reference` (or set `REF`), run

```sh
sh tools/reference-bots/check.sh "$Q3_ROOT"
odin test src/bots -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:build/bots/test
```

The C driver links the original script reader and precompiler with memory,
diagnostic and file callbacks. Use only trusted stock paks with this driver.
The Python runner visits baseq3 paks in load order. Each new .c or .h under
botfiles is read twice, raw and preprocessed, with includes resolved against
that revision of the filesystem. It also checks the final overlay if the last
patch did not replace every file. The two .scc metadata files are excluded.
Input travels over pipes and comparison records stay in memory.

Each record has type, subtype, unsigned integer value, float bits and hex
token bytes, including quotes. Both streams mark end of input or error.
The comparison uses cmp and excludes diagnostic wording and source positions.
The installed set gave 845,747 matching records across 362 versions, including
426,607 for the 191 active files. The standalone reads of fw_items.c and
fw_weap.c lack definitions normally supplied by the including file. The active
bots/cadaver_i.c also reaches an undefined name in fw_items.c. The same
token prefixes and error markers are required from both readers.

## Using the package

A Library owns variables and global definitions. Set its host and read
callback, returning text borrowed until the next callback. Paths are relative
to botfiles. Use shutdown when finished. Load into a zero-initialized Source
with load, check its boolean result before consuming tokens, and call destroy
when finished. Reloading replaces the old token storage. On failure, problem,
file and line give the diagnostic. Only the test harness inspects partial
tokens on failure. Structure descriptors use byte offsets and sizes supplied
by the engine. Discard the destination on a failed read.

The reader limits each input to 4 MiB, total retained text to 16 MiB,
include depth to 32 and files per load to 256. The token work limit is
300,000 per load, including replacements. Macro expansion, conditionals and
expression recursion have depth limits of 64. Invalid input can be rejected
earlier than in C, including recursive includes, overflowing numbers,
unterminated comments and missing conditional terminators. Synthetic tests
exercise invalid inputs only in Odin.
