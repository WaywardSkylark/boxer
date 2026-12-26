// SPDX-License-Identifier: GPL-2.0-or-later

// A large world in square cells that come and go around one place. The package decides which cells should be there, runs
// the loading on a thread of its own, and keeps to a time and a memory budget. What is in a cell it doesn't know: the
// caller gives four procedures.
//
//	g: cells.Grid
//	err := cells.init(&g, {size = 4096, must = 2048, active = 3072, load = 8192, free = 10240, ahead = 4, budget = 512 << 20},
//		{data = &game, measure = measure, load = load, finish = finish, free = free})
//	defer cells.destroy(&g)
//
//	for each picture {
//		report := cells.update(&g, player.place, player.speed, 2 * time.Millisecond)
//		if report.missing > 0 do hold the game: there may be no ground ahead
//		for c in report.changes do ...
//	}
//
// The ground is x and y. z is the height, a cell has all heights. Units are the caller's.
//
// Threads: all calls from one thread, the main thread, except `stopped`. Of the caller's procedures only `load` runs on
// the loading thread.
//
// Which cells are wanted, and in what order, depends only on the calls to update. When one is ready depends on the disk and
// the machine: to repeat a game exactly, record the changes.
package cells

import "base:runtime"
import "core:math"
import "core:sync"
import "core:time"

// ---- Places

// From -32767 to 32767 each way.
Cell :: [2]i32

// `at` counts from the corner of the cell with the lowest x and y. In 0 up to size for x and y after `tidy`.
Place :: struct {
	cell: Cell,
	at:   [3]f32,
}

// The same place with `at` inside its cell. Do this after moving something.
tidy :: proc "contextless" (place: Place, size: f32) -> Place {
	p := place
	for axis in 0 ..< 2 {
		k := math.floor(p.at[axis] / size)
		if !(abs(k) < 1 << 24) do continue                // nothing sensible to do
		p.at[axis] -= k * size
		p.cell[axis] += i32(k)
		if p.at[axis] >= size do p.at[axis], p.cell[axis] = 0, p.cell[axis] + 1      // from just below 0
	}
	return p
}

// From one place to another, for drawing (from = the camera), sound and distance. As exact as
// 32-bit numbers are at that distance, wherever in the world it is.
between :: proc "contextless" (from, to: Place, size: f32) -> [3]f32 {
	d := to.at - from.at
	return {f32(to.cell.x - from.cell.x) * size + d.x, f32(to.cell.y - from.cell.y) * size + d.y, d.z}
}

// To and from a world that counts from the corner of the cell `centre`, such as a physics.World.
// From there to a Place is exact if the size of a cell is a power of two. The other way rounds to the step of 32-bit
// numbers at that distance: with 32 units to the metre at most 0.06 mm, up to 2 km from the centre. So a valley of 2 km
// needs one centre and never moves it. A larger world would have to move its centre by whole cells, on one axis at a time,
// once the player is far from it, and everything in the physics world with it: that rounds nothing either. Not made.
to_world :: proc "contextless" (centre: Cell, place: Place, size: f32) -> [3]f32 {return between({cell = centre}, place, size)}
from_world :: proc "contextless" (centre: Cell, at: [3]f32, size: f32) -> Place {return tidy({centre, at}, size)}

// One number for a cell and back: the room of ecs objects, the key of saved states. 0 for a cell outside the world.
number_of :: proc "contextless" (cell: Cell) -> u32 {return u32(cell.x + 32768) << 16 | u32(cell.y + 32768) if in_world(cell) else 0}
cell_of :: proc "contextless" (number: u32) -> Cell {return {i32(number >> 16) - 32768, i32(number & 0xffff) - 32768}}

// ---- The grid

Grid :: struct {
	// Private.
	impl: ^Data,
}

Error :: enum {
	None,
	Not_Ready,        // no init, or after destroy
	Bad_Value,        // not finite, not 0 < must <= active < load < free, load over 64 cells, below 0, or a place outside the world
	Missing_Call,     // one of the four procedures is nil
	No_Thread,
	Out_Of_Memory,
}

// Distances go from the place to the nearest point of the cell, along the ground.
Def :: struct {
	size:       f32,      // of a cell's side. A power of two keeps moved centres exact
	must:       f32,      // a cell this near has to be ready: see Report.missing
	active:     f32,      // simulated in full up to here, and until it is further than this and the gap between load and free
	load:       f32,      // wanted up to here
	free:       f32,      // freed beyond this. The gap to `load` keeps one who turns back at a border from loading twice
	ahead:      f32,      // seconds the way ahead is looked at, for the order of loading
	budget:     int,      // bytes for all cells together
	temp:       int,      // bytes of context.temp_allocator in `load`, 0 is 1 MB. It doesn't grow: full is an error at the same place
	                      // every time. physics.make_ground takes 56 for each triangle, those beyond the rim
	                      // too: 490 KB for a cell of 8,192. What it makes takes 1.1 MB of the block
	no_loader:  bool,     // no thread: `load` runs inside update, one step after the other, within its time
}

// More: call me again. For `free`, Failed counts as Done.
Answer :: enum {Done, More, Failed}

Need :: struct {
	block:  int,     // bytes `load` gets in Work.memory. 0 and 0 is an empty cell, ready at once without any call
	beside: int,     // bytes it will take elsewhere, for its share of the budget
}

// What the caller's procedures get. It stays at one address from the first `load` to the last `free`.
Work :: struct {
	cell:   Cell,
	memory: runtime.Allocator,    // the cell's block. Nothing in it is freed singly, all of
	                              // it goes after the last `free`. Full is an error. For `load`; later only what fits beside that
	step:   int,                  // how often this procedure was called already, since the cell was last begun
	user:   rawptr,               // the caller's
}

Calls :: struct {
	data: rawptr,

	// Main thread. How much the cell takes, from a list the caller has in memory: no files here.
	measure: proc(data: rawptr, cell: Cell) -> Need,

	// Loading thread. Reads, unpacks and builds in the cell's block. In steps of some milliseconds, so that it can be stopped
	// between two of them, and so that no_loader works. context.allocator panics here. context.temp_allocator is a
	// block of Def.temp bytes, emptied after each step.
	load: proc(data: rawptr, work: ^Work) -> Answer,

	// Main thread, inside update, once `load` is Done. Hands pictures to the card, adds ground, bodies and objects. Each step
	// has to be short: update looks at the clock only between two of them.
	finish: proc(data: rawptr, work: ^Work) -> Answer,

	// Main thread, inside update. Undoes what was done up to `reached`, also after a failure or when the cell isn't wanted
	// any more: what the caller has to save, it saves here. `load` surely doesn't run for this cell now. The change to Gone
	// is in the report of the same update or a later one.
	free: proc(data: rawptr, work: ^Work, reached: Reached) -> Answer,
}

Reached :: enum {
	Loading,       // `load` was called at least once
	Finishing,     // `load` was Done, and `finish` may have been called
	Ready,
}

init :: proc(g: ^Grid, def: Def, calls: Calls, allocator := context.allocator) -> Error {
	if g.impl != nil do return .Bad_Value
	if !fine_def(def) do return .Bad_Value
	if calls.measure == nil || calls.load == nil || calls.finish == nil || calls.free == nil do return .Missing_Call
	return start(g, def, calls, allocator)
}

// Waits for the step that is being loaded, then frees all cells through `free`.
destroy :: proc(g: ^Grid) {
	if g.impl == nil do return
	end(g.impl)
	g.impl = nil
}

// True when the cell `load` is working on isn't wanted any more. For a long step that wants to end early: any Answer will do.
stopped :: proc(work: ^Work) -> bool {return sync.atomic_load(&container_of(work, Slot, "work").stop)}

// Once for each picture. Decides what is wanted, gives the loader its next cell, and calls `finish` and `free` until `budget`
// is used up, but at least one step if there is one. So 0 is exactly one step, and with no_loader
// everything is then the same on every machine. After a jump to
// far away call it until nothing is missing.
update :: proc(g: ^Grid, place: Place, speed: [3]f32, budget: time.Duration) -> (report: Report, err: Error) {
	d := g.impl
	if d == nil do return {}, .Not_Ready
	from := tidy(place, d.def.size)
	for v in ([?]f32{from.at.x, from.at.y, from.at.z, speed.x, speed.y, speed.z}) do if !fine(v) do return {}, .Bad_Value
	if !in_world(from.cell) || max(from.at.x, from.at.y) >= d.def.size || min(from.at.x, from.at.y) < 0 do return {}, .Bad_Value
	return look(d, from, speed, budget)
}

Report :: struct {
	missing: int,          // cells nearer than `must` that aren't ready, failed ones too
	ready, waiting: int,   // waiting: those that are Coming. At 0 a loading screen can go
	bytes:   int,          // of the budget
	changes: []Change,     // since the last update. Borrowed until the next one
}

Change :: struct {
	cell: Cell,
	now:  State,
}

State :: enum {
	Gone,        // not in memory
	Coming,      // wanted, waiting or loading
	Slow,        // ready, further than `active`
	Active,      // ready, and near
	Failed,      // `load` or `finish` said so, and what it had done is freed. Not tried again until retry, or until it was further than `free`
	No_Room,     // the budget is full of nearer cells, or it is larger than the whole. Tried again when that changes
}

state :: proc(g: ^Grid, cell: Cell) -> State {
	if g.impl == nil do return .Gone
	slot := g.impl.slots[cell]
	return state_of(g.impl, slot) if slot != nil else .Gone
}

// Of a cell that Failed.
retry :: proc(g: ^Grid, cell: Cell) {
	if g.impl == nil do return
	if slot := g.impl.slots[cell]; slot != nil && slot.stage == .Failed do begin_again(slot)
}

// Of a cell that is Slow or Active: what the caller put into Work.user. nil otherwise.
user :: proc(g: ^Grid, cell: Cell) -> rawptr {
	if g.impl == nil do return nil
	slot := g.impl.slots[cell]
	return slot.work.user if slot != nil && slot.stage == .Ready else nil
}
