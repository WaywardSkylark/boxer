# Errors and memory

This is the contract for the Odin engine. The executable exercises lifetimes
and control flow with small stand-ins. It does not execute game code.

## Getting out of a frame

Return a final `core.Kind` from fallible engine calls. `.None` means success.
Use `or_return` or check it immediately. At an engine error, call
`core.raise_error(&engine.errors, kind, message)` and return its result.
The first error is latched in the engine, including a bounded copy of the
message. Never retain a pointer into a VM, stack, or map for diagnostics.
A caller propagating an error must not raise it again.

A syscall has a numeric result slot. On failure return a dummy zero and
leave the latch set. At **every** return from a host call check the latch
before pushing the result or executing the next opcode (C
`qcommon/vm_interpreted.c:511–514`). A reentrant VM shares that latch.
Return through all VM and host frames. Use defer for call-owned resources,
including restoring the previous VM and releasing scratch. No unloading
a running VM, no panic for a bad packet, and no jump over deferred cleanup.

Only the outermost frame calls `finish_frame`. The clock argument is the
error time in milliseconds. Keep the latch set through teardown. In
`qcommon/common.c:266–366` the originally requested code goes to
`com_errorCode` before promotion (C codes are Odin kinds minus one).
Build scripts force fatal. Every error counts toward escalation, including
disconnect. Start both counters at zero. A gap of at least 100 ms resets
the count to zero, otherwise increment it and promote when it exceeds
three. A second raise during handling is a recursive fatal. Preserve the
first message and do not reenter normal shutdown. Recovery during startup
ends in a fatal initialization error (`common.c:2671`), while the frame
boundary returns to the loop (`:3097`).

| Effective kind | Boundary action |
|---|---|
| Drop | Print the error, shut down the crashed server and disconnect. Abandon the frame. |
| Disconnect, Server_Disconnect | Shut down the server in **both** cases, despite the header comment. Disconnect without a crash banner. Only plain Disconnect suppresses the public message. |
| Need_CD | Shut down the server. Disconnect and show the dialog if a client is running, otherwise print the notice. Suppress the public message. |
| Fatal | Stop client, server and common services, report the error and exit. Never enter another frame. |

On recovery cancel restart flags, shut down server game code and release
server state. Reinitialize an interrupted client restart if necessary,
disconnect, flush client memory, restart hunk users and clear pure pak
restrictions before resuming. These service calls, console and cvars belong
to their later subsystems. The example models the boundary with a returned
kind and ownership changes. A fatal result instructs the process owner to
destroy remaining storage and exit.

## Ownership

- **Zone** (`common.c:852–1058`). Each variable-size allocation has one
  owner. Free individually or by tag. Long-lived commands and cvars survive
  a level change. Configstrings belong to the level. Server clients survive
  a normal map transition but end on server shutdown
  (`server/sv_init.c:369,743–775`). No global zone reset on drop. A null
  free drops, bad metadata, duplicate free or zone exhaustion are fatal.
  The example uses separate owned byte slices, without a C heap emulator.
- **Hunk** (`common.c:1620–1899`). One fixed allocation, two inward-growing
  banks. Each tracks permanent, temporary, mark and peak temporary offsets.
  Permanent storage is zeroed and rounded to 32 bytes. Swap roles only with
  no temporary blocks outstanding and only when temporary peak minus
  permanent use exceeds the opposite bank's slack. An end preference
  requests a swap check, never forces a swap. Exhaustion drops. Permanent
  allocation before initialization is fatal.
- **Temporary**. Before hunk startup borrow from the zone and finish before
  startup. Later round to pointer width and reserve an eight-byte header.
  Freeing the latest block pops it. Out-of-order frees leave holes until
  the temporary bank is cleared. Bad magic is fatal. File reads clear all
  temporary space when the last file is freed (`qcommon/files.c:1919–1931`).
  No temporary borrow may cross a clear, mark restore or frame recovery.
- **Full map load**. Stop VM users, invalidate handles, reset both ends,
  peaks and marks, then allocate server data and mark both permanent ends
  (`sv_init.c:419,606`). A client-only restart with a running local server
  rewinds both ends to those marks, preserving peaks. A fast map restart
  is not a full load. A client flush without a running server clears the
  whole hunk and collision state (`client/cl_main.c:1242–1276`). Thus a
  listen-server drop clears the hunk. A dedicated server's
  `null/null_client.c:CL_FlushMemory` is empty. Its old hunk space remains
  reserved until a full load or exit. Never dereference old level data.
- **Exit**. Release the remaining zone owners and hunk backing once. Use
  the same allocator throughout an engine lifetime. Borrow slices only.
  The example covers ordinary aligned map allocations and nested LIFO
  scratch. File stacks, zone tags and allocator corruption checks are
  contracts for their eventual owners.

## Run the example

With Odin dev-2026-12, run `./build.sh && ./build/iodinquake3` from the
project root. The demo unwinds a syscall drop, loads another level and
exits after a successful frame. `./build.sh test` runs only the package
tests with allocator tracking. A leak or bad free fails the run.
