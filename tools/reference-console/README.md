# Console comparison

From the repository root, with the pinned checkout from
[the reference build](../../docs/reference.md), a GNU C compiler, Odin,
Python 3 and standard Unix tools:

```sh
sh tools/reference-console/verify.sh
sh tools/reference-console/verify.sh 0x12345678
odin test src/console -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:build/console/tests
```

The default seed is 0x2345. Set REF to the root of a different checkout
of the same commit if needed. Generated files stay in build/console.
The driver compiles cmd.c, cvar.c and q_shared.c from the checkout
without editing them. The stand-ins supply allocation, frame recovery,
two in-memory configuration files, a command that records its arguments
and a sink for forwarded commands. No game installation is needed.

The input generator emits fixed boundary cases and 12,000 seeded
operations. Each input row is operation, name, decimal mask and text,
separated by tabs. A tilde in the text encodes a newline. The two
drivers run the same input independently. Records give the operation
number, command arguments, forwarded text, VM updates, ordinary and big
info strings, error kind (zero on success, C code plus one otherwise),
wait count, queued byte count, modified mask and all live settings in
list order. A setting includes its slot, name, effective flags, change
count, integer, float bits, current value, reset value and pending value.
A plus denotes a pending value, including an empty one. The cfg outputs
concatenate the exact bytes at every archive checkpoint. The script
removes the word `untrusted` from the port's lines first, since the C code
does not record where a value came from. Compare both
files with cmp. On mismatch use the first differing record number to
locate the operation in steps. The messages outputs compare console text separately. Completion and developer diagnostics are
outside the comparison.

## Calling the package

Initialize a zeroed Console with init and the engine's Errors pointer.
Keep it at a stable address until destroy. Settings, commands and queued
text are owned by the console. Treat returned variable pointers and
strings as borrowed until unset or mutation. The caller deletes strings
returned by archive and info. Treat VM handles as slot indices, including
the original slot reuse behavior. Set read to return borrowed text valid
until insertion finishes. A missing script returns false. The host owns
script lookup and file writes. Set print and forward to consume borrowed
text synchronously. The latter handles commands left for game, UI or
server dispatch. Registered commands run before settings.

Use add for append, insert for prepend plus newline, execute once per
frame and execute_line for a single immediate command. Propagate any
nonzero engine kind to the frame boundary. Pass .Restricted for VM
writes, use vm_register and vm_update for VM mirrors. Use server_set
after checking game-directory permissions. Engine writes use .Engine.
The host calls reset_cheats when the game rules require that transition.

## Deliberate limits

The queue is 128 KiB. A single execute that would run more than 65,536
commands without yielding clears the pending text and drops the frame.
This bounds cyclic exec and vstr expansion. The reference has no such
guard. Oversize immediate argument joins use allocated strings instead
of overflowing a fixed C buffer. Invalid wildcard patterns stop at the
end of their input. The comparison uses synthetic text only.
