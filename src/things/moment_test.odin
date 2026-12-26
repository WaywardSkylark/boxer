// SPDX-License-Identifier: GPL-2.0-or-later
package things

import "core:hash"
import "core:log"
import "core:mem"
import "core:testing"
import "core:time"
import "../lib/cells"
import "../lib/physics"
import "flat"

// All of it: objects, records, bodies with what they press, the clock.
@(private = "file")
bits :: proc(s: ^Scene) -> u64 {
	data, _ := physics.save(&s.w.bodies, context.temp_allocator)
	total := hash.fnv64a(data, sum(s))
	free_all(context.temp_allocator)
	return total ~ s.w.clock ~ u64(s.w.lost) << 40
}
@(private = "file")
here :: proc(s: ^Scene) -> []Here {
	list := make([dynamic]Here, context.temp_allocator)
	for number, c in s.w.cells do if c.loaded {
		cell := cells.cell_of(number)
		starts, _, _ := parse(s.texts[cell], cell, flat.SIZE, context.temp_allocator)
		append(&list, Here{cell, s.grounds[cell], starts, 0.8})
	}
	return list[:]
}

// Crates that fall and roll, lifts, a body of the caller's.
@(private = "file")
busy :: proc(t: ^testing.T, s: ^Scene, texts: [2]string) {
	begin(t, s)
	s.texts[{0, 0}], s.texts[{1, 0}] = texts[0], texts[1]
	come(t, s, {0, 0})
	come(t, s, {1, 0}, active = false)
	shapes := [1]physics.Shape{{solid = physics.Box{{16, 16, 16}}, place = physics.HERE, density = 0.01, friction = 0.5}}
	_, err := physics.create(&s.w.bodies, {number = 1 << 61, kind = .Free, place = {{1000, 1000, 200}, 1}, gravity = 1, shapes = shapes[:]})
	testing.expect_value(t, err, physics.Error.None)
	run(t, s, 20)
	for number in ([]u32{51, 56, 61}) do throw(s, {0, 0}, number, {300, 40, 100})
	run(t, s, 13)
}

@(test)
same_steps_after_going_back :: proc(t: ^testing.T) {
	texts := [2]string{flat.text({0, 0}, context.allocator), flat.text({1, 0}, context.allocator)}
	defer for text in texts do delete(text)
	s: Scene
	defer end(&s)
	busy(t, &s, texts)
	m: Moment
	defer forget_moment(&m)
	testing.expect_value(t, save_moment(&s.w, &m, {}, 1e9), Error.None)
	at := bits(&s)
	first: [600]u64
	for &b in first {
		run(t, &s, 1)
		b = bits(&s)
	}
	for round in 0 ..< 3 {
		// Something else in between, and at different times.
		throw(&s, {0, 0}, 52, {-500, 300, 50})
		run(t, &s, 100 * round + 7)
		if round == 1 do come(t, &s, {-1, -1})      // came since then: comes again as it did the first time
		start := time.tick_now()
		testing.expect_value(t, go_back(&s.w, &m, here(&s)), Error.None)
		log.infof("back in %.2f ms", time.duration_milliseconds(time.tick_since(start)))
		if round == 1 {
			testing.expect(t, s.w.cells[cells.number_of({-1, -1})].loaded)
			go(t, &s, {-1, -1})
			delete_key(&s.w.cells, forget(&s, {-1, -1}))
		}
		testing.expect_value(t, bits(&s), at)
		for b, i in first {
			run(t, &s, 1)
			if now := bits(&s); now != b {
				testing.expectf(t, false, "round %v, other bits after step %v", round, i + 1)
				return
			}
		}
	}
	// A cell that is gone can't come back like this, and nothing changes.
	go(t, &s, {1, 0})
	at = bits(&s)
	testing.expect_value(t, go_back(&s.w, &m, here(&s)), Error.Not_Ready)
	testing.expect_value(t, bits(&s), at)
}
// Its records go too, so that the bits can be compared with those from before it came.
@(private = "file")
forget :: proc(s: ^Scene, cell: cells.Cell) -> u32 {
	number := cells.number_of(cell)
	forget_records(&s.w.cells[number])
	return number
}

// One that was far when the moment was saved may be gone, or there. Its things lie where they were.
@(test)
far_cells_may_be_gone :: proc(t: ^testing.T) {
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}], s.texts[{1, 0}] = CRATE, `{ "classname" "thing" "what" "crate" "number" "1" "origin" "6000 2000 16" }`
	come(t, &s, {0, 0})
	come(t, &s, {1, 0})
	throw(&s, {0, 0}, 1, {300, 40, 100})
	throw(&s, {1, 0}, 1, {300, 40, 100})
	run(t, &s, 10)
	m: Moment
	defer forget_moment(&m)
	testing.expect_value(t, save_moment(&s.w, &m, {100, 100, 0}, 1000), Error.None)
	near, far := place(&s, {0, 0}, 1), place(&s, {1, 0}, 1)
	for there in ([2]bool{true, false}) {
		run(t, &s, 50)
		if !there do go(t, &s, {1, 0})
		testing.expect_value(t, go_back(&s.w, &m, here(&s)), Error.None)
		if !there do come(t, &s, {1, 0})
		everyone(t, &s, 2)
		testing.expect_value(t, place(&s, {0, 0}, 1), near)
		testing.expect_value(t, place(&s, {1, 0}, 1), far)
		run(t, &s, 1)
		testing.expect(t, place(&s, {0, 0}, 1) != near)
	}
}

// An allocator that says no at one call.
@(private = "file")
Short :: struct { from: mem.Allocator, left: int }
@(private = "file")
short :: proc(data: rawptr, mode: mem.Allocator_Mode, size, alignment: int, old: rawptr, old_size: int, loc := #caller_location) -> ([]byte, mem.Allocator_Error) {
	s := cast(^Short)data
	#partial switch mode {
	case .Alloc, .Alloc_Non_Zeroed, .Resize, .Resize_Non_Zeroed:
		if size > 0 {
			s.left -= 1
			if s.left == 0 do return nil, .Out_Of_Memory
		}
	}
	return s.from.procedure(s.from.data, mode, size, alignment, old, old_size, loc)
}

@(test)
nothing_changes_without_memory :: proc(t: ^testing.T) {
	SMALL :: `{ "classname" "thing" "what" "crate" "number" "1" "origin" "2000 2000 16" }
		{ "classname" "thing" "what" "lift" "number" "2" "origin" "1000 1000 4" "to" "1000 1000 300" "travel" "4" "loops" "1" }`
	give := Short{from = context.allocator}
	context.allocator = {short, &give}
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}] = SMALL
	come(t, &s, {0, 0})
	throw(&s, {0, 0}, 1, {300, 40, 100})
	run(t, &s, 10)
	m: Moment
	defer forget_moment(&m)
	testing.expect_value(t, save_moment(&s.w, &m, {}, 1e9), Error.None)
	run(t, &s, 30)
	come(t, &s, {-1, 0})
	now := bits(&s)

	refused := 0
	for call := 1; ; call += 1 {
		old := m
		give.left = call
		err := save_moment(&s.w, &m, {}, 1e9)
		give.left = 0
		if err == .None do break
		refused += 1
		testing.expect_value(t, err, Error.Out_Of_Memory)
		testing.expect(t, raw_data(m.bodies) == raw_data(old.bodies) && bits(&s) == now)
	}
	testing.expect(t, refused > 5)
	forget_moment(&m)
	// Again the moment from before the other cell came.
	run(t, &s, 5)
	go(t, &s, {-1, 0})
	testing.expect_value(t, save_moment(&s.w, &m, {}, 1e9), Error.None)
	come(t, &s, {-1, 0})
	run(t, &s, 5)
	now = bits(&s)
	refused = 0
	for call := 1; ; call += 1 {
		list := here(&s)
		give.left = call
		err := go_back(&s.w, &m, list)
		give.left = 0
		if err == .None do break
		refused += 1
		testing.expect_value(t, err, Error.Out_Of_Memory)
		if b := bits(&s); b != now {
			testing.expectf(t, false, "changed after no at call %v", call)
			return
		}
	}
	log.infof("%v times no", refused)
	testing.expect(t, refused > 20)
	run(t, &s, 100)
}
