# QVM interpreter comparison

Run from the repository root with `REF` pointing to the unmodified ioquake3
source and `Q3_ROOT` to the directory containing the installed baseq3 paks.
The comparison tools use a Linux C compiler, Odin and Python 3.

```sh
sh tools/reference-vm/build.sh "$REF"
odin build tools/reference-vm/runner -thread-count:2 -o:speed -out:build/odin-vm
sh tools/reference-vm/check.sh
odin test src/vm -thread-count:2 -define:ODIN_TEST_THREADS=2 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true -out:build/vm-tests
```

The C harness links the original VM_PrepareInterpreter, VM_CallInterpreted,
VM_BlockCopy and float conversion. It sets up a VM directly from **trusted**
input. Never run damaged input through the C harness. Both runners link the
same stand-in. It supplies a minimal world entity, a game version, memory
operations and empty services. It rejects error traps. There are no live
assets, player connections, snapshots or graphics services in the stand-in.

The script streams the highest numbered installed copy of each module from
pak0 through pak8. It invokes initialization and two frame commands at 16 ms
intervals. Each trap record has a sequence number, all 16 raw argument words
(including the trap number and unused slots) and the result. A return record
gives the call index, vmMain result and cumulative break count. Words are
hexadecimal, including floats. Traces stay under build/. Compare with cmp and
diff before using the benchmark.

Four generated programs vary instruction order and use 512 deterministic
argument pairs each. Each executes every defined opcode, including IGNORE,
a nested call, unaligned memory access and signed and unsigned arithmetic.
One uses equal operands for all comparisons. UNDEF is an invalid opcode and
covered by the rejection tests. The benchmark measures one vmMain call with
two million iterations of a ten-instruction decrement loop. Seven alternating
runs use process CPU time, excluding loading and decoding. The median reflects
this loop, not frame rate.

## Integration

Create a vm.Runtime for a started core.Engine. Pass it to vm.load along with
a zeroed vm.Module, the file slice, host callback and optional host state.
The file can be released on return. Module code, data and version 2 targets
share a permanent hunk reservation. Discard handles before the corresponding
hunk reset. Keep the runtime and module addresses stable. Use vm.span for
host buffers and validate lengths and string terminators within those slices.

vm.call takes the command and twelve more 32-bit words. Negative CALL operands
select a host service. On failure a callback latches an engine error and
returns zero. Nested calls share the runtime. Each invocation restores its
previous module, stack and temporary hunk reservation on return. The engine
frame owns recovery.

## Deliberate rejection rules

* Check segment sizes, initialized word alignment, available stack space,
  instruction count, opcode and immediate boundaries, frame alignment and
  all branch and version 2 table indices before reserving storage. Accept
  at most three zero padding bytes after the final instruction.
* Ordinary accesses must fit entirely inside the power-of-two memory image.
  The C interpreter masks arbitrary addresses and allows a word to extend
  into extra padding. Block copies keep C's stricter endpoint check.
* Require calls to enter a function, jumps to land inside code, and returns
  to match the saved frame and address. Check the operand stack per frame,
  argument stores, program stack and syscall parameter area. No wrapping
  stack indices or unchecked division traps. Reject signed division overflow.
* Limit host reentry to 32 active invocations and default each invocation
  to 100 million instructions. A caller can supply a different instruction
  budget. Malformed programs and exhausted budgets raise Drop.
