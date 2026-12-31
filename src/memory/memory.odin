// SPDX-License-Identifier: GPL-2.0-or-later

// What happened becomes a belief, and the belief can say why. Somebody tells the memory each time a thing came up and whether it
// went one way or the other; asked later, it says how often it went that way under the same circumstances, weighs that against
// what is at stake, and names the events it rests on. It never acts: whoever asks decides what to do with the answer.
//
//	m := memory.start()
//	memory.learn(&m, key, id, tick, true)                // under `key` it happened
//	b := memory.believe(&m, key, tick)                   // 1 of 1 times: estimate 2/3
//	if memory.weigh(b, 10, 5) == .Warn { ... }           // 2 x 10 > 3 x 5
//	line := memory.explain(buffer[:], b, "the wet bridge", 10, 5)
//
// A Mind is plain values: a copy is a save. `save` and `load` write and read it as bytes with a version.
package memory

import "core:fmt"

VERSION :: 1
KEY :: 6             // numbers in a key
KEPT :: 32           // events a context keeps; the oldest goes
CONTEXTS :: 64       // contexts a mind keeps; the one not met for longest goes
MOST :: 100          // the most a cost may be

// The circumstances, in the caller's own numbers: who, where, which way, under what. Equal keys are the same circumstances, any
// other key is another: nothing is carried over.
Key :: [KEY]u32

Event :: struct {
	id, tick: u64,
	happened: bool,
}
Context :: struct {
	key:   Key,
	used:  bool,
	met:   u64,              // the tick of its last event
	count: int,
	kept:  [KEPT]Event,      // oldest first
}
Mind :: struct {
	fades:    u64,           // ticks after which an event counts no more; 0: it never fades
	last:     u64,           // the highest event number taken
	contexts: [CONTEXTS]Context,
}

start :: proc "contextless" (fades: u64 = 0) -> Mind {
	return {fades = fades}
}

@(private)
find :: proc "contextless" (m: ^Mind, key: Key) -> ^Context {
	for &c in m.contexts do if c.used && c.key == key do return &c
	return nil
}
@(private)
before :: proc "contextless" (a, b: Key) -> bool {
	for i in 0 ..< KEY do if a[i] != b[i] do return a[i] < b[i]
	return false
}

// Something came up under `key`, and it happened or it did not. Each event has a number of its own, higher than all before:
// one that was taken already, told again, is left out. Says whether it was taken.
learn :: proc "contextless" (m: ^Mind, key: Key, id, tick: u64, happened: bool) -> bool {
	if id <= m.last do return false
	m.last = id
	c := find(m, key)
	if c == nil {
		// A free place, or that of the context not met for longest; of several, the one with the smallest key.
		for &other in m.contexts {
			if !other.used {
				c = &other
				break
			}
			if c == nil || other.met < c.met || (other.met == c.met && before(other.key, c.key)) do c = &other
		}
		c^ = {key = key, used = true}
	}
	if c.count == KEPT {
		copy(c.kept[:], c.kept[1:])
		c.count -= 1
	}
	c.kept[c.count] = {id, tick, happened}
	c.count += 1
	c.met = tick
	return true
}

Belief :: struct {
	known:    bool,          // these circumstances were met before
	happened: int,           // of the events that still count
	not:      int,
	rests_on: [KEPT]u64,     // their numbers, oldest first: `happened + not` of them
}

// What it has seen under `key`, as far as it still counts at `tick`.
believe :: proc "contextless" (m: ^Mind, key: Key, tick: u64) -> (b: Belief) {
	c := find(m, key)
	if c == nil do return
	b.known = true
	for e in c.kept[:c.count] {
		if m.fades > 0 && tick > e.tick && tick - e.tick > m.fades do continue
		b.rests_on[b.happened + b.not] = e.id
		if e.happened do b.happened += 1
		else do b.not += 1
	}
	return
}

// How likely it is to happen again, as two whole numbers: one more than it happened, of two more than it came up. With nothing seen
// that is one half, and each event moves it less than the one before.
estimate :: proc "contextless" (b: Belief) -> (part, of: int) {
	return b.happened + 1, b.happened + b.not + 2
}

Verdict :: enum u8 {
	No_Evidence,     // nothing seen under these circumstances that still counts: no belief, so no warning
	Quiet,           // seen, and what is at stake does not outweigh the other way
	Warn,
}

// Is what could be lost, times how likely, more than the sure cost of the other way? Costs are whole numbers up to MOST. A tie is quiet.
weigh :: proc "contextless" (b: Belief, loss, other: int) -> Verdict {
	if b.happened + b.not == 0 do return .No_Evidence
	part, of := estimate(b)
	return .Warn if part * clamp(loss, 0, MOST) > of * clamp(other, 0, MOST) else .Quiet
}

// The same in a line to read: what it rests on, the estimate, the sum, the outcome.
explain :: proc(buffer: []u8, b: Belief, name: string, loss, other: int) -> string {
	n := b.happened + b.not
	if n == 0 do return fmt.bprintf(buffer, "%s: %s. Quiet, no evidence.", name, "met, but nothing that still counts" if b.known else "never met")
	part, of := estimate(b)
	text := fmt.bprintf(buffer, "%s: it happened %d of %d times (%s", name, b.happened, n, "event" if n == 1 else "events")
	at := len(text)
	for i in 0 ..< n do at += len(fmt.bprintf(buffer[at:], " %d", b.rests_on[i]))
	l, o := clamp(loss, 0, MOST), clamp(other, 0, MOST)
	sign, outcome := "=", "quiet, a tie leaves it to whoever decides"
	if part * l > of * o do sign, outcome = ">", "warn"
	if part * l < of * o do sign, outcome = "<", "quiet"
	at += len(fmt.bprintf(buffer[at:], "). Estimate %d/%d. %d x %d = %d %s %d x %d = %d: %s.", part, of, part, l, part * l, sign, of, o, of * o, outcome))
	return string(buffer[:at])
}

// ---- As bytes

Problem :: enum u8 {None, Too_Short, Not_A_Memory, Unknown_Version, Damaged}

@(private)
put :: proc "contextless" (to: []u8, at: ^int, value: u64, size: int) {
	if at^ + size <= len(to) do for k in 0 ..< size do to[at^ + k] = u8(value >> (8 * uint(k)))
	at^ += size
}
@(private)
take :: proc "contextless" (from: []u8, at: ^int, size: int) -> (value: u64) {
	if at^ + size <= len(from) do for k in 0 ..< size do value |= u64(from[at^ + k]) << (8 * uint(k))
	at^ += size
	return
}

// Writes the mind into `to` and gives the bytes it needs. When `to` is too short nothing useful is written: ask with `nil` first.
save :: proc "contextless" (m: ^Mind, to: []u8) -> (size: int) {
	put(to, &size, 0x4f4d454d, 4)        // "MEMO"
	put(to, &size, VERSION, 4)
	put(to, &size, m.fades, 8)
	put(to, &size, m.last, 8)
	used: u64
	for c in m.contexts do if c.used do used += 1
	put(to, &size, used, 4)
	for &c in m.contexts do if c.used {
		for k in c.key do put(to, &size, u64(k), 4)
		put(to, &size, c.met, 8)
		put(to, &size, u64(c.count), 4)
		for e in c.kept[:c.count] {
			put(to, &size, e.id, 8)
			put(to, &size, e.tick, 8)
			put(to, &size, u64(e.happened), 1)
		}
	}
	return
}

// Reads a mind. With a problem `m` stays as it was.
load :: proc "contextless" (m: ^Mind, from: []u8) -> Problem {
	at: int
	if len(from) < 28 do return .Too_Short
	if take(from, &at, 4) != 0x4f4d454d do return .Not_A_Memory
	if take(from, &at, 4) != VERSION do return .Unknown_Version
	new: Mind
	new.fades = take(from, &at, 8)
	new.last = take(from, &at, 8)
	used := take(from, &at, 4)
	if used > CONTEXTS do return .Damaged
	for i in 0 ..< int(used) {
		c := &new.contexts[i]
		c.used = true
		for &k in c.key do k = u32(take(from, &at, 4))
		for other in new.contexts[:i] do if other.key == c.key do return .Damaged      // the same circumstances twice
		c.met = take(from, &at, 8)
		count := take(from, &at, 4)
		if count > KEPT do return .Damaged
		c.count = int(count)
		for &e in c.kept[:c.count] {
			e.id = take(from, &at, 8)
			e.tick = take(from, &at, 8)
			e.happened = take(from, &at, 1) != 0
			if e.id > new.last do return .Damaged      // an event it says it never took
		}
	}
	if at > len(from) do return .Too_Short
	m^ = new
	return .None
}
