// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package cells

import "base:runtime"
import "core:math"
import "core:mem"
import "core:slice"
import "core:sync"
import "core:thread"
import "core:time"

Stage :: enum {
	Waiting,
	Loading,       // the loader has it, or had it and `taken` isn't collected yet
	Loaded,
	Finishing,
	Ready,
	Freeing,
	Failed,
}

// One for each cell that is wanted or not yet freed. It doesn't move.
Slot :: struct {
	work:     Work,
	need:     Need,
	stage:    Stage,
	reached:  Reached,       // while Freeing
	failed:   bool,          // Freeing because of a failure
	begun:    bool,          // `load` was called, so `free` has to be
	no_room:  bool,          // Waiting, and there was no room at the last try
	active:   bool,
	told:     State,         // in the last report
	block:    []byte,
	arena:    mem.Arena,
	distance: f32,
	soon:     f32,           // seconds until it is nearer than `must`, NEVER if the way ahead doesn't go there
	stop:     bool,          // atomic
}

NEVER :: max(f32)

Data :: struct {
	allocator: runtime.Allocator,
	def:       Def,
	calls:     Calls,
	slots:     map[Cell]^Slot,       // never walked: its order isn't fixed
	list:      [dynamic]^Slot,       // the same, in the order they were first wanted
	changes:   [dynamic]Change,
	bytes:     int,
	temp:      mem.Arena,
	loading:   ^Slot,                // what the loader has. Only the main thread writes it

	// For the thread. `job` and `done` are guarded by `gate`.
	ctx:       runtime.Context,
	thread:    ^thread.Thread,
	gate:      sync.Mutex,
	bell:      sync.Cond,
	job:       ^Slot,                // nil: nothing to do
	quit:      bool,
	done:      bool,
	answer:    Answer,
}

fine :: proc "contextless" (v: f32) -> bool {return v - v == 0}
in_world :: proc "contextless" (cell: Cell) -> bool {return abs(cell.x) <= 32767 && abs(cell.y) <= 32767}

fine_def :: proc(d: Def) -> bool {
	for v in ([?]f32{d.size, d.must, d.active, d.load, d.free, d.ahead}) do if !fine(v) do return false
	return d.size > 0 && d.must > 0 && d.must <= d.active && d.active < d.load && d.load < d.free && d.load / d.size <= 64 && d.ahead >= 0 && d.budget >= 0 && d.temp >= 0
}

start :: proc(g: ^Grid, def: Def, calls: Calls, allocator: runtime.Allocator) -> Error {
	d, oops := new(Data, allocator)
	if oops != nil do return .Out_Of_Memory
	d.allocator, d.def, d.calls = allocator, def, calls
	d.slots.allocator, d.list.allocator, d.changes.allocator = allocator, allocator, allocator
	temp, e := mem.make_aligned([]byte, def.temp if def.temp > 0 else 1 << 20, 64, allocator)
	if e != nil {
		free(d, allocator)
		return .Out_Of_Memory
	}
	mem.arena_init(&d.temp, temp)
	d.ctx = context
	d.ctx.allocator = mem.panic_allocator()
	d.ctx.temp_allocator = mem.arena_allocator(&d.temp)
	if !def.no_loader {
		context.allocator = allocator
		d.thread = thread.create(loader)
		if d.thread == nil {
			delete(d.temp.data, allocator)
			free(d, allocator)
			return .No_Thread
		}
		d.thread.data = d
		thread.start(d.thread)
	}
	g.impl = d
	return .None
}

end :: proc(d: ^Data) {
	if d.loading != nil do sync.atomic_store(&d.loading.stop, true)
	if d.thread != nil {
		if sync.guard(&d.gate) {
			d.quit = true
			sync.cond_signal(&d.bell)
		}
		thread.join(d.thread)
		context.allocator = d.allocator
		thread.destroy(d.thread)
	}
	for slot in d.list {
		#partial switch slot.stage {
		case .Loading:            leave(slot, .Loading)
		case .Loaded, .Finishing: leave(slot, .Finishing)
		case .Ready:              if !empty(slot) do leave(slot, .Ready)
		}
		for slot.stage == .Freeing do free_step(d, slot)
		free(slot, d.allocator)
	}
	delete(d.list)
	delete(d.slots)
	delete(d.changes)
	delete(d.temp.data, d.allocator)
	free(d, d.allocator)
}

// ---- Loading

loader :: proc(t: ^thread.Thread) {
	d := (^Data)(t.data)
	context = d.ctx
	sync.lock(&d.gate)
	defer sync.unlock(&d.gate)
	for {
		for d.job == nil && !d.quit do sync.cond_wait(&d.bell, &d.gate)
		if d.quit do return
		slot := d.job
		sync.unlock(&d.gate)
		answer := Answer.More
		for answer == .More && !sync.atomic_load(&slot.stop) do answer = load_step(d, slot)
		sync.lock(&d.gate)
		d.job, d.done, d.answer = nil, true, answer
	}
}

// On the loading thread, or on the main thread without one.
load_step :: proc(d: ^Data, slot: ^Slot) -> Answer {
	context = d.ctx
	slot.begun = true
	answer := d.calls.load(d.calls.data, &slot.work)
	slot.work.step += 1
	mem.arena_free_all(&d.temp)
	return answer
}

// Main thread: what the loader is through with.
collect :: proc(d: ^Data) {
	if d.loading == nil || d.thread == nil do return
	answer: Answer
	if sync.guard(&d.gate) {
		if !d.done do return
		d.done = false
		answer = d.answer
	}
	loaded(d, answer)
}
loaded :: proc(d: ^Data, answer: Answer) {
	slot := d.loading
	d.loading = nil
	switch {
	case sync.atomic_load(&slot.stop): leave(slot, .Finishing if answer == .Done else .Loading)
	case answer == .Done:              slot.stage, slot.work.step = .Loaded, 0
	case:                              fail(slot, .Loading)
	}
}

leave :: proc(slot: ^Slot, reached: Reached) {
	slot.stage, slot.reached, slot.work.step = .Freeing, reached, 0
}
fail :: proc(slot: ^Slot, reached: Reached) {
	slot.failed = true
	leave(slot, reached)
}
begin_again :: proc(slot: ^Slot) {
	slot.stage, slot.failed, slot.begun, slot.no_room, slot.active = .Waiting, false, false, false, false
	slot.stop = false
	slot.work = {cell = slot.work.cell}
}

empty :: proc(slot: ^Slot) -> bool {return slot.need == {}}
size_of_need :: proc(n: Need) -> int {return n.block + n.beside}

// Gives the loader the most needed cell that there is room for, and makes room for it.
start_next :: proc(d: ^Data) -> Error {
	if d.loading != nil do return .None
	for slot in d.list do slot.no_room = false
	for {
		next: ^Slot
		for slot in d.list do if slot.stage == .Waiting && !slot.no_room && slot.distance <= d.def.load && (next == nil || sooner(slot, next)) do next = slot
		if next == nil do return .None
		if empty(next) {
			next.stage = .Ready
			continue
		}
		wants := size_of_need(next.need)
		if min(next.need.block, next.need.beside, wants) < 0 {
			next.stage, next.failed = .Failed, true
			continue
		}
		if d.bytes + wants <= d.def.budget {
			block, oops := mem.make_aligned([]byte, next.need.block, 64, d.allocator)
			if oops != nil {
				next.no_room = true
				return .Out_Of_Memory
			}
			next.block = block
			mem.arena_init(&next.arena, block)
			next.work.memory = mem.arena_allocator(&next.arena)
			next.stage = .Loading
			d.bytes += wants
			d.loading = next
			if d.thread != nil {
				sync.guard(&d.gate)
				d.job = next
				sync.cond_signal(&d.bell)
			}
			return .None
		}
		if make_room(d, next, d.bytes + wants - d.def.budget) do return .None      // once it is freed
		next.no_room = true
	}
}

// True when enough is on its way out. Nothing leaves if all of it together isn't enough.
make_room :: proc(d: ^Data, next: ^Slot, short: int) -> bool {
	gap := d.def.free - d.def.load
	may_go :: proc(slot, next: ^Slot, def: Def, gap: f32) -> bool {
		if slot.stage != .Loaded && slot.stage != .Finishing && slot.stage != .Ready || empty(slot) do return false
		if slot.distance > def.load do return true
		// A wanted one only for one that is needed clearly sooner: otherwise the two would take turns.
		if slot.distance <= def.must do return false
		if next.soon < NEVER && (slot.soon == NEVER || slot.soon > next.soon + 1) do return true
		return slot.soon >= next.soon && slot.distance > next.distance + gap
	}
	coming, possible := 0, 0
	for slot in d.list {
		if slot.stage == .Freeing do coming += size_of_need(slot.need)
		else if may_go(slot, next, d.def, gap) do possible += size_of_need(slot.need)
	}
	if coming + possible < short do return false
	for coming < short {
		last: ^Slot
		for slot in d.list do if may_go(slot, next, d.def, gap) && (last == nil || later(slot, last, d.def.load)) do last = slot
		coming += size_of_need(last.need)
		leave(last, .Ready if last.stage == .Ready else .Finishing)
	}
	return true
}

sooner :: proc(a, b: ^Slot) -> bool {
	if a.soon != b.soon do return a.soon < b.soon
	if a.distance != b.distance do return a.distance < b.distance
	return number_of(a.work.cell) < number_of(b.work.cell)
}
// Goes before b when room is made: first what isn't wanted any more, the furthest first.
later :: proc(a, b: ^Slot, load: f32) -> bool {
	if out_a, out_b := a.distance > load, b.distance > load; out_a || out_b {
		if out_a != out_b do return out_a
		if a.distance != b.distance do return a.distance > b.distance
	}
	return sooner(b, a)
}

// ---- The main thread's steps

free_step :: proc(d: ^Data, slot: ^Slot) {
	if slot.begun && d.calls.free(d.calls.data, &slot.work, slot.reached) == .More {
		slot.work.step += 1
		return
	}
	delete(slot.block, d.allocator)
	slot.block = nil
	d.bytes -= size_of_need(slot.need)
	failed := slot.failed
	begin_again(slot)
	if failed do slot.stage, slot.failed = .Failed, true
}

// Which of two loaded cells `finish` gets first: one that must be there now, then one that is begun, then the one needed sooner.
goes_first :: proc(a, b: ^Slot) -> bool {
	if now_a, now_b := a.soon == 0, b.soon == 0; now_a != now_b do return now_a
	if a.stage != b.stage do return a.stage == .Finishing
	return sooner(a, b)
}

// One call of a caller's procedure. False: there is nothing to do.
main_step :: proc(d: ^Data) -> bool {
	next: ^Slot
	for slot in d.list {
		if slot.stage != .Loaded && slot.stage != .Finishing do continue
		if next == nil || goes_first(slot, next) do next = slot
	}
	if next != nil {
		next.stage = .Finishing
		answer := d.calls.finish(d.calls.data, &next.work)
		next.work.step += 1
		switch answer {
		case .More:
		case .Done:   next.stage, next.work.step = .Ready, 0
		case .Failed: fail(next, .Finishing)
		}
		return true
	}
	for slot in d.list do if slot.stage == .Freeing {
		free_step(d, slot)
		return true
	}
	if d.thread == nil && d.loading != nil {
		if answer := load_step(d, d.loading); answer != .More do loaded(d, answer)
		return true
	}
	return false
}

// ---- An update

measure_way :: proc(d: ^Data, slot: ^Slot, place: Place, speed: [3]f32) {
	low := between(place, {cell = slot.work.cell}, d.def.size)
	aside: [2]f32
	from, to := f32(0), d.def.ahead
	for axis in 0 ..< 2 {
		lo, hi := low[axis], low[axis] + d.def.size
		aside[axis] = max(lo, -hi, 0)
		// When the way is inside the cell grown by `must`.
		lo, hi = lo - d.def.must, hi + d.def.must
		v := speed[axis]
		if v == 0 {
			if lo > 0 || hi < 0 do from = NEVER
			continue
		}
		a, b := lo / v, hi / v
		from, to = max(from, min(a, b)), min(to, max(a, b))
	}
	slot.distance = math.sqrt(aside.x * aside.x + aside.y * aside.y)
	slot.soon = from if from <= to else NEVER
	if slot.distance <= d.def.must do slot.soon = 0
}

state_of :: proc(d: ^Data, slot: ^Slot) -> State {
	switch slot.stage {
	case .Waiting: return .No_Room if slot.no_room else .Coming
	case .Loading, .Loaded, .Finishing: return .Coming
	case .Ready: return .Active if slot.active else .Slow
	case .Freeing:
		if slot.failed do return .Failed
		return .Coming if slot.distance <= d.def.load else .Gone
	case .Failed: return .Failed
	}
	return .Gone
}

look :: proc(d: ^Data, place: Place, speed: [3]f32, budget: time.Duration) -> (report: Report, err: Error) {
	started := time.tick_now()
	clear(&d.changes)
	collect(d)
	for slot in d.list do measure_way(d, slot, place, speed)

	// What nobody wants any more.
	for slot in d.list do if slot.distance > d.def.free {
		switch slot.stage {
		case .Loading:
			sync.atomic_store(&slot.stop, true)
			if d.thread == nil do loaded(d, .More)
		case .Loaded, .Finishing: leave(slot, .Finishing)
		case .Ready:              if empty(slot) do begin_again(slot); else do leave(slot, .Ready)
		case .Failed:             begin_again(slot)
		case .Waiting, .Freeing:
		}
	}

	// What is wanted now.
	reach := i32(math.ceil(d.def.load / d.def.size))
	for y in -reach ..= reach do for x in -reach ..= reach {
		cell := place.cell + {x, y}
		if !in_world(cell) || cell in d.slots do continue
		it := Slot{work = {cell = cell}}
		measure_way(d, &it, place, speed)
		if it.distance > d.def.load do continue
		if !add_slot(d, it) do err = .Out_Of_Memory
	}

	for {
		if e := start_next(d); e != .None do err = e
		if !main_step(d) do break
		collect(d)
		if time.tick_since(started) >= budget do break
	}
	if e := start_next(d); e != .None do err = e

	// The report, and out with what is gone.
	report.missing = 0
	for y in -reach ..= reach do for x in -reach ..= reach {
		cell := place.cell + {x, y}
		if !in_world(cell) do continue
		it := Slot{work = {cell = cell}}
		measure_way(d, &it, place, speed)
		if it.distance > d.def.must do continue
		slot := d.slots[cell]
		if slot == nil || slot.stage != .Ready do report.missing += 1
	}
	kept := 0
	for slot in d.list {
		slot.active = slot.stage == .Ready && slot.distance <= (d.def.active if !slot.active else d.def.active + d.def.free - d.def.load)
		gone := slot.stage == .Waiting && slot.distance > d.def.load
		now := State.Gone if gone else state_of(d, slot)
		if now != slot.told {
			if _, e := append(&d.changes, Change{slot.work.cell, now}); e != nil do err = .Out_Of_Memory      // told next time
			else do slot.told = now
		}
		if gone && slot.told == .Gone {
			delete_key(&d.slots, slot.work.cell)
			free(slot, d.allocator)
			continue
		}
		d.list[kept] = slot
		kept += 1
		if slot.stage == .Ready do report.ready += 1
		else if now == .Coming do report.waiting += 1
	}
	resize(&d.list, kept)
	slice.sort_by(d.changes[:], proc(a, b: Change) -> bool {return number_of(a.cell) < number_of(b.cell)})
	report.bytes, report.changes = d.bytes, d.changes[:]
	return
}

add_slot :: proc(d: ^Data, from: Slot) -> bool {
	if reserve(&d.list, len(d.list) + 1) != nil || reserve(&d.slots, len(d.slots) + 1) != nil do return false
	slot, oops := new_clone(from, d.allocator)
	if oops != nil do return false
	slot.need = d.calls.measure(d.calls.data, slot.work.cell)
	if empty(slot) do slot.stage = .Ready
	d.slots[slot.work.cell] = slot
	if slot.work.cell not_in d.slots {      // the map asked for memory in spite of reserve
		free(slot, d.allocator)
		return false
	}
	append(&d.list, slot)
	return true
}
