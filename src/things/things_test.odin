// SPDX-License-Identifier: GPL-2.0-or-later
package things

import "core:hash"
import "core:math"
import "core:slice"
import "core:testing"
import "../lib/cells"
import "../lib/ecs"
import "../lib/physics"
import "flat"

SIDE :: 16          // squares of the ground: 8 metres each

// A world of 4 x 4 cells, all with the same few objects or the text given.
Scene :: struct {
	w:       World,
	grounds: map[cells.Cell]physics.Ground,
	texts:   map[cells.Cell]string,
}

begin :: proc(t: ^testing.T, s: ^Scene) {
	testing.expect_value(t, init(&s.w, {size = flat.SIZE, low = {-2, -2}, high = {1, 1}, floor = -1000}), Error.None)
}
end :: proc(s: ^Scene) {
	destroy(&s.w)
	for _, g in s.grounds do physics.delete_ground(g)
	delete(s.grounds)
	delete(s.texts)
}
come :: proc(t: ^testing.T, s: ^Scene, cell: cells.Cell, active := true, loc := #caller_location) {
	if cell not_in s.grounds do s.grounds[cell] = flat.ground(cell, SIDE)
	starts, _, err := parse(s.texts[cell], cell, flat.SIZE, context.temp_allocator)
	testing.expect_value(t, err, Error.None, loc)
	testing.expect_value(t, enter(&s.w, cell, s.grounds[cell], starts), Error.None, loc)
	testing.expect_value(t, set_active(&s.w, cell, active), Error.None, loc)
}
go :: proc(t: ^testing.T, s: ^Scene, cell: cells.Cell, loc := #caller_location) {
	testing.expect_value(t, leave(&s.w, cell), Error.None, loc)
}
run :: proc(t: ^testing.T, s: ^Scene, steps: int, loc := #caller_location) {
	for _ in 0 ..< steps do testing.expect_value(t, step(&s.w), Error.None, loc)
}
object :: proc(s: ^Scene, cell: cells.Cell, number: u32) -> (h: ecs.Handle, ok: bool) {
	return ecs.find(&s.w.objects, {cells.number_of(cell), number})
}
place :: proc(s: ^Scene, cell: cells.Cell, number: u32) -> Place {
	h, _ := object(s, cell, number)
	p, ok := ecs.get(&s.w.objects, h, s.w.place)
	return p^ if ok else {}
}
resting :: proc(s: ^Scene, cell: cells.Cell, number: u32) -> bool {
	h, _ := object(s, cell, number)
	b, ok := ecs.get(&s.w.objects, h, s.w.body)
	return ok && physics.asleep(&s.w.bodies, b.handle)
}
throw :: proc(s: ^Scene, cell: cells.Cell, number: u32, speed: [3]f32) {
	h, _ := object(s, cell, number)
	b, _ := ecs.get(&s.w.objects, h, s.w.body)
	physics.set_motion(&s.w.bodies, b.handle, speed, 0)
}
// Every object there is, loaded or in a record, each once.
everyone :: proc(t: ^testing.T, s: ^Scene, want: int, loc := #caller_location) {
	seen: map[ecs.ID]bool
	defer delete(seen)
	for h in ecs.objects(&s.w.objects) {
		id, _ := ecs.id_of(&s.w.objects, h)
		seen[id] = true
	}
	count := len(ecs.objects(&s.w.objects))
	for _, c in s.w.cells do for r in c.records {
		// See ecs/save.odin: the number of objects, then the room and number of each, and the room it is in.
		numbers := slice.reinterpret([]u32le, r[12:][:(len(r) - 12) / 4 * 4])
		for i in 0 ..< int(numbers[0]) do seen[{u32(numbers[2 + 3 * i]), u32(numbers[3 + 3 * i])}] = true
		count += int(numbers[0])
	}
	testing.expect_value(t, count, want, loc)
	testing.expect_value(t, len(seen), want, loc)
}
sum :: proc(s: ^Scene) -> u64 {
	data, _ := ecs.save(&s.w.objects, context.temp_allocator)
	total := hash.fnv64a(data)
	keys, _ := slice.map_keys(s.w.cells, context.temp_allocator)
	slice.sort(keys)
	for k in keys do for r in s.w.cells[k].records do total = hash.fnv64a(r, total)
	return total
}

CRATE :: `{ "classname" "thing" "what" "crate" "number" "1" "origin" "2000 2000 16" }`

@(test)
moved_stays_moved :: proc(t: ^testing.T) {
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}] = CRATE
	come(t, &s, {0, 0})
	testing.expect(t, resting(&s, {0, 0}, 1))
	throw(&s, {0, 0}, 1, {300, 40, 100})
	run(t, &s, 600)
	there := place(&s, {0, 0}, 1)
	testing.expectf(t, resting(&s, {0, 0}, 1) && there.at.x > 2050 && abs(there.at.z - 16) < 0.5, "%v", there)
	go(t, &s, {0, 0})
	everyone(t, &s, 1)
	run(t, &s, 100)
	come(t, &s, {0, 0})
	run(t, &s, 100)
	testing.expect_value(t, place(&s, {0, 0}, 1), there)

	// One that is to settle falls when its cell is active, and not before.
	s.texts[{1, 0}] = `{ "classname" "thing" "what" "crate" "number" "1" "origin" "6000 2000 60" "settle" "1" }`
	come(t, &s, {1, 0}, active = false)
	run(t, &s, 100)
	testing.expect_value(t, place(&s, {1, 0}, 1).at.z, 60)
	set_active(&s.w, {1, 0}, true)
	run(t, &s, 300)
	testing.expect(t, resting(&s, {1, 0}, 1) && abs(place(&s, {1, 0}, 1).at.z - 16) < 0.5)
	go(t, &s, {1, 0})

	// Taken away in the air: it hangs where it was, and falls once the cell is active again.
	throw(&s, {0, 0}, 1, {0, 0, 400})
	run(t, &s, 20)
	go(t, &s, {0, 0})
	come(t, &s, {0, 0}, active = false)
	run(t, &s, 100)
	testing.expect(t, place(&s, {0, 0}, 1).at.z > 60)
	set_active(&s.w, {0, 0}, true)
	run(t, &s, 600)
	testing.expect(t, resting(&s, {0, 0}, 1) && abs(place(&s, {0, 0}, 1).at.z - 16) < 0.5)
	everyone(t, &s, 2)
}

@(test)
to_another_cell :: proc(t: ^testing.T) {
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}] = `
		{ "classname" "thing" "what" "crate" "number" "1" "origin" "4060 1000 16" }
		{ "classname" "thing" "what" "crate" "number" "2" "origin" "4060 2000 16" }
		{ "classname" "thing" "what" "crate" "number" "3" "origin" "1000 4060 16" }
		{ "classname" "thing" "what" "crate" "number" "4" "origin" "2000 4060 16" }`
	s.texts[{1, 0}] = `{ "classname" "thing" "what" "crate" "number" "1" "origin" "8000 3000 16" }`
	s.texts[{0, 1}] = `{ "classname" "thing" "what" "crate" "number" "1" "origin" "3000 8000 16" }`
	room :: proc(s: ^Scene, number: u32) -> u32 {
		h, _ := object(s, {0, 0}, number)
		r, _ := ecs.room_of(&s.w.objects, h)
		return r
	}
	come(t, &s, {0, 0})
	come(t, &s, {1, 0})

	// Into a loaded one: the same object, its number and all.
	throw(&s, {0, 0}, 1, {300, 0, 60})
	run(t, &s, 400)
	testing.expect_value(t, room(&s, 1), cells.number_of({1, 0}))
	testing.expect(t, resting(&s, {0, 0}, 1))
	everyone(t, &s, 5)

	// Into one that was there and has gone, and into one nobody has seen.
	go(t, &s, {1, 0})
	throw(&s, {0, 0}, 2, {300, 0, 60})
	throw(&s, {0, 0}, 3, {0, 300, 60})
	run(t, &s, 400)
	for n in u32(2) ..= 3 {
		_, here := object(&s, {0, 0}, n)
		testing.expect(t, !here)
	}
	everyone(t, &s, 5)                       // the one of the unseen cell isn't made yet

	// Its first cell goes and comes: nothing is made twice.
	go(t, &s, {0, 0})
	come(t, &s, {0, 0})
	everyone(t, &s, 5)
	come(t, &s, {1, 0})
	come(t, &s, {0, 1})
	run(t, &s, 400)
	everyone(t, &s, 6)
	testing.expect_value(t, room(&s, 2), cells.number_of({1, 0}))
	testing.expect_value(t, room(&s, 3), cells.number_of({0, 1}))
	for n in u32(1) ..= 4 {
		p := place(&s, {0, 0}, n)
		testing.expectf(t, resting(&s, {0, 0}, n) && abs(p.at.z - 16) < 0.5, "%v: %v", n, p)
	}
	testing.expect_value(t, s.w.lost, 0)

	// Out of the world: back to where it last lay.
	home := place(&s, {0, 0}, 1)
	throw(&s, {0, 0}, 1, {2000, 0, 2000})
	run(t, &s, 900)
	testing.expect_value(t, s.w.lost, 1)
	testing.expect_value(t, place(&s, {0, 0}, 1), home)
	everyone(t, &s, 6)
}

// Crates on the border of two cells, one of them leaning on its neighbour's crate, while the cell beside them goes and comes.
@(test)
rest_on_the_border :: proc(t: ^testing.T) {
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}] = `
		{ "classname" "thing" "what" "crate" "number" "1" "origin" "4095 1000 16" }
		{ "classname" "thing" "what" "crate" "number" "2" "origin" "4095 2000 48" }
		{ "classname" "thing" "what" "crate" "number" "3" "origin" "4095 2000 80" }
		{ "classname" "thing" "what" "barrel" "number" "4" "origin" "4090 3000 16" }`
	s.texts[{1, 0}] = `{ "classname" "thing" "what" "crate" "number" "1" "origin" "4100 2000 16" }`
	come(t, &s, {0, 0})
	come(t, &s, {1, 0})
	// Nudged, so that they come to rest by themselves and know what they rest on.
	for n in u32(1) ..= 4 do throw(&s, {0, 0}, n, {0, 0, 1})
	run(t, &s, 600)
	before: [4]Place
	for &b, i in before {
		b = place(&s, {0, 0}, u32(i + 1))
		testing.expectf(t, resting(&s, {0, 0}, u32(i + 1)), "%v is awake", i + 1)
	}
	for round in 0 ..< 10 {
		beside := cells.Cell{1, 0} if round % 3 != 2 else {0, 0}      // now and then their own
		go(t, &s, beside)
		everyone(t, &s, 5)
		for _ in 0 ..< 60 {
			run(t, &s, 1)
			for h in physics.moved(&s.w.bodies) do testing.expectf(t, false, "round %v: %v moved", round, h)
		}
		come(t, &s, beside, active = round % 2 == 0)
		set_active(&s.w, beside, true)
		run(t, &s, 60)
		for b, i in before {
			testing.expect_value(t, place(&s, {0, 0}, u32(i + 1)), b)
			testing.expect(t, resting(&s, {0, 0}, u32(i + 1)))
		}
	}
	// They are still things: a push moves the lowest, and the others come down.
	throw(&s, {1, 0}, 1, {0, 400, 0})
	run(t, &s, 600)
	testing.expect(t, place(&s, {0, 0}, 3).at.z < 70)
	testing.expect_value(t, s.w.lost, 0)
}

// Watched all the time, far away, and asleep for an hour: the same place.
@(test)
lifts_by_the_clock :: proc(t: ^testing.T) {
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}] = `
		{ "classname" "thing" "what" "lift" "number" "1" "origin" "1000 2000 4" "to" "1000 2000 304" "travel" "7" "loops" "1" }
		{ "classname" "thing" "what" "lift" "number" "2" "origin" "2000 2000 4" "to" "2200 2000 204" "travel" "3" }`
	s.texts[{1, 0}] = `{ "classname" "thing" "what" "lift" "number" "1" "origin" "5000 2000 4" "to" "5000 2000 304" "travel" "7" "loops" "1" }`
	s.texts[{0, 1}] = `{ "classname" "thing" "what" "lift" "number" "1" "origin" "1000 6000 4" "to" "1000 6000 304" "travel" "7" "loops" "1" }`
	come(t, &s, {0, 0})
	come(t, &s, {1, 0}, active = false)
	come(t, &s, {0, 1})
	go(t, &s, {0, 1})
	worst, worst_slow: f32
	for _ in 0 ..< 3600 * STEPS_A_SECOND / 20 {
		run(t, &s, 1)
		right := place_at({from = {1000, 2000, 4}, to = {1000, 2000, 304}, travel = 420, loops = true}, s.w.clock)
		worst = max(worst, abs(place(&s, {0, 0}, 1).at.z - right.z))
		// Between two turns it goes straight on, so it cuts the corner at its ends.
		worst_slow = max(worst_slow, abs(place(&s, {1, 0}, 1).at.z - right.z))
	}
	testing.expectf(t, worst < 0.05, "%v off", worst)
	testing.expectf(t, worst_slow < 300.0 / 420 * SLOW, "%v off", worst_slow)
	s.w.clock += 3600 * STEPS_A_SECOND * 19 / 20 + 100       // nobody looks
	run(t, &s, 1)
	come(t, &s, {0, 1})
	run(t, &s, 60)
	right := place_at({from = {1000, 2000, 4}, to = {1000, 2000, 304}, travel = 420, loops = true}, s.w.clock)
	testing.expectf(t, abs(place(&s, {0, 1}, 1).at.z - right.z) < 0.05, "%v, not %v", place(&s, {0, 1}, 1).at.z, right.z)
	there := place(&s, {0, 0}, 2).at
	testing.expectf(t, math.abs(there.x - 2200) < 0.05 && math.abs(there.z - 204) < 0.05, "%v", there)
}

// A lift in a cell that isn't near keeps what stands on it, as one that is near does.
@(test)
slow_lift_with_a_load :: proc(t: ^testing.T) {
	ride :: proc(t: ^testing.T, active: bool) -> (gap, aside, highest: f32) {
		s: Scene
		begin(t, &s)
		defer end(&s)
		s.texts[{0, 0}] = `
			{ "classname" "thing" "what" "lift" "number" "1" "origin" "1000 2000 4" "to" "1000 2000 304" "travel" "7" "loops" "1" }
			{ "classname" "thing" "what" "crate" "number" "2" "origin" "1000 2000 24" }`
		come(t, &s, {0, 0}, active)
		for _ in 0 ..< 3000 {
			run(t, &s, 1)
			lift, crate := place(&s, {0, 0}, 1).at, place(&s, {0, 0}, 2).at
			gap, aside, highest = max(gap, abs(crate.z - lift.z - 20)), max(aside, abs(crate.x - 1000), abs(crate.y - 2000)), max(highest, crate.z)
		}
		return
	}
	near_gap, near_aside, near_high := ride(t, true)
	gap, aside, high := ride(t, false)
	testing.expectf(t, gap < near_gap + 2 && aside < 10 && high > 320 && near_high > 320, "far %v %v %v, near %v %v %v", gap, aside, high, near_gap, near_aside, near_high)
	testing.expectf(t, near_gap < 15 && near_aside < 10, "%v %v", near_gap, near_aside)
}

// A trunk stops what is thrown at it, is no object, and is there again after its cell was away.
@(test)
rooted_in_the_ground :: proc(t: ^testing.T) {
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}] = CRATE + `{ "classname" "thing" "what" "cedar" "number" "2" "origin" "2100 2000 0" }`
	for round in 0 ..< 3 {
		come(t, &s, {0, 0})
		everyone(t, &s, 1)
		testing.expect_value(t, len(physics.bodies(&s.w.bodies)), 2)
		hit, met := physics.ray(&s.w.bodies, {2050, 2000, 100}, {100, 0, 0})
		testing.expectf(t, met && abs(hit.at.x - 2090) < 0.01, "%v %v", round, hit)
		hit, met = physics.ray(&s.w.bodies, {2100, 2000, 300}, {0, 0, -300})
		testing.expectf(t, met && abs(hit.at.z - 200) < 0.01, "%v %v", round, hit)
		throw(&s, {0, 0}, 1, {400, 0, 0})
		run(t, &s, 200)
		testing.expectf(t, place(&s, {0, 0}, 1).at.x < 2075, "%v", place(&s, {0, 0}, 1))
		go(t, &s, {0, 0})
		testing.expect_value(t, len(physics.bodies(&s.w.bodies)), 0)
	}
}

@(test)
bad_text :: proc(t: ^testing.T) {
	Case :: struct {text: string, err: Error, at: int}
	for c in ([?]Case{
		{"", .None, 0},
		{`{ "classname" "worldspawn" "message" "a valley" }` + CRATE, .None, 2},
		{`{ "classname" "thing" "what" "crate" "origin" "1 1 16" }`, .No_Number, 0},
		{`{ "classname" "thing" "what" "crate" "number" "0" "origin" "1 1 16" }`, .No_Number, 0},
		{CRATE + CRATE, .Number_Twice, 1},
		{`{ "classname" "thing" "what" "crown" "number" "1" "origin" "1 1 16" }`, .Unknown_Thing, 0},
		{`{ "classname" "thing" "what" "crate" "number" "1" "origin" "4096 1 16" }`, .Outside, 0},
		{`{ "classname" "thing" "what" "crate" "number" "1" }`, .Bad_Text, 0},
		{`{ "classname" "thing" "what" "crate" "number" "1" "origin" "1 1" }`, .Bad_Text, 0},
		{`{ "classname" "thing" "what" "crate" "number" "1" "origin" "1 nan 16" }`, .Bad_Text, 0},
		{`{ "classname" "thing" "what" "crate" "number" "4294967296" "origin" "1 1 16" }`, .Bad_Text, 0},
		{`{ "classname" "thing" "what" "lift" "number" "1" "origin" "1 1 16" "to" "1 1 99" }`, .Bad_Text, 0},
		{`{ "classname" "thing" "what" "lift" "number" "1" "origin" "1 1 16" "travel" "5" }`, .Bad_Text, 0},
		{`{ "classname" "thing" "what" "lift" "number" "1" "origin" "1 1 16" "to" "1 1" "travel" "5" }`, .Bad_Text, 0},
		{`{ "classname" "thing" "what" "lift" "number" "1" "origin" "1 1 16" "to" "1 1 99" "travel" "5" }`, .None, 1},
		{`{ "classname" "thing" "what" "crate" "number" "1" "origin" "1 1 16"`, .Bad_Text, 0},
		{`{ "classname" "thing" "what"`, .Bad_Text, 0},
		{`} {`, .Bad_Text, 0},
	}) {
		starts, at, err := parse(c.text, {0, 0}, flat.SIZE)
		testing.expectf(t, err == c.err && at == c.at, "%s: %v at %v", c.text, err, at)
		delete(starts)
	}
}

// A record that was damaged is refused, and the world goes on as if nobody had asked.
@(test)
damaged_records :: proc(t: ^testing.T) {
	s: Scene
	begin(t, &s)
	defer end(&s)
	s.texts[{0, 0}] = flat.text({0, 0}, context.temp_allocator)
	s.texts[{1, 0}] = flat.text({1, 0}, context.temp_allocator)
	come(t, &s, {1, 0})
	come(t, &s, {0, 0})
	go(t, &s, {0, 0})
	good := s.w.cells[cells.number_of({0, 0})].records[0]
	bytes := slice.clone(good, context.temp_allocator)
	before, bodies := sum(&s), len(physics.bodies(&s.w.bodies))
	state := u32(1)
	refused := 0
	for round in 0 ..< 1200 {
		if round < 200 {
			(&s.w.cells[cells.number_of({0, 0})]).records[0] = good[:round * len(good) / 200]
		} else {
			state = state * 1664525 + 1013904223
			good[int(state >> 8) % len(good)] ~= u8(1 << (state & 7))
		}
		err := enter(&s.w, {0, 0}, s.grounds[{0, 0}], nil)
		if err == .None {
			// A number that is as good as the old one. It has to go on.
			for _ in 0 ..< 3 do testing.expect_value(t, step(&s.w), Error.None)
			testing.expect_value(t, leave(&s.w, {0, 0}), Error.None)
			c := &s.w.cells[cells.number_of({0, 0})]
			for r in c.records do delete(r)
			clear(&c.records)
			good = slice.clone(bytes)
			append(&c.records, good)
			before = sum(&s)
			continue
		}
		refused += 1
		(&s.w.cells[cells.number_of({0, 0})]).records[0] = good
		copy(good, bytes)
		testing.expect_value(t, len(physics.bodies(&s.w.bodies)), bodies)
		testing.expect_value(t, sum(&s), before)
	}
	testing.expectf(t, refused > 400, "%v refused", refused)
	come(t, &s, {0, 0})
	everyone(t, &s, 2 * flat.OBJECTS)
}

// The same calls give the same bytes, here and on every other system.
@(test)
same_bytes :: proc(t: ^testing.T) {
	once :: proc(t: ^testing.T, room := 0) -> u64 {
		s: Scene
		testing.expect_value(t, init(&s.w, {size = flat.SIZE, low = {-2, -2}, high = {1, 1}, floor = -1000, room = room}), Error.None)
		defer end(&s)
		for y in i32(-2) ..= 1 do for x in i32(-2) ..= 1 do s.texts[{x, y}] = flat.text({x, y}, context.temp_allocator)
		for y in i32(-2) ..= 1 do for x in i32(-2) ..= 0 do come(t, &s, {x, y}, active = x == 0)
		total := u64(0)
		for round in i32(0) ..< 12 {
			for n in u32(51) ..= 100 do if (n + u32(round)) % 5 == 0 {
				throw(&s, {0, 0}, n, {f32(n) * 8 - 600, 300 - f32(round) * 50, 200})
				throw(&s, {-1, 0}, n, {500, 0, 100})
			}
			run(t, &s, 90)
			cell := cells.Cell{-1 - round % 2, round % 4 - 2}
			go(t, &s, cell)
			run(t, &s, 30)
			come(t, &s, cell, active = round % 3 == 0)
			total = total * 31 + sum(&s)
		}
		everyone(t, &s, 12 * flat.OBJECTS)
		testing.expect_value(t, s.w.lost, 0)
		return total
	}
	first := once(t)
	testing.expect_value(t, once(t, room = 700), first)       // memory changes nothing
	testing.expect_value(t, first, SAME)
}
SAME :: u64(16952515436413666377)

// A game's own things: another crate first, a stone in the ground, and mud. Nothing of Boxer's list is there.
@(test)
other_lists :: proc(t: ^testing.T) {
	kinds := [?]Entry{
		{"stone", .Fixed, 1, {0 = {solid = physics.Box{{8, 8, 8}}, place = {turn = 1}, friction = 0.7}}},
		{"chest", .Free, 1, {0 = {solid = physics.Box{{8, 8, 8}}, place = {turn = 1}, density = WOOD, friction = 0.6}}},
	}
	rooted := [?]Rooted{{"stump", {solid = physics.Box{{10, 10, 20}}, place = {at = {0, 0, 20}, turn = 1}, friction = 0.6}}}
	grounds := [?]Ground{{"textures/mud", 0.3}}
	lists := Lists{things = kinds[:], rooted = rooted[:], grounds = grounds[:]}

	testing.expect_value(t, friction_of("textures/mud", &lists), 0.3)
	testing.expect_value(t, friction_of("textures/ground/gravel", &lists), PLAIN)
	_, at, err := parse(CRATE, {}, flat.SIZE, context.temp_allocator, &lists)
	testing.expect_value(t, at, 0)
	testing.expect_value(t, err, Error.Unknown_Thing)

	cell := cells.Cell{}
	s: Scene
	defer end(&s)
	testing.expect_value(t, init(&s.w, {size = flat.SIZE, floor = -1000, room = 4, lists = &lists}), Error.None)
	s.grounds[cell] = flat.ground(cell, SIDE)
	TEXT :: `{ "classname" "thing" "what" "stump" "number" "1" "origin" "100 100 0" }
		{ "classname" "thing" "what" "chest" "number" "2" "origin" "100 100 60" "settle" "1" }`
	starts: []Start
	starts, _, err = parse(TEXT, {}, flat.SIZE, context.temp_allocator, &lists)
	testing.expect_value(t, err, Error.None)
	testing.expect_value(t, enter(&s.w, {}, s.grounds[cell], starts), Error.None)
	set_active(&s.w, {}, true)
	run(t, &s, 120)
	// It fell on the stump, 40 high.
	testing.expect(t, resting(&s, {}, 2) && abs(place(&s, {}, 2).at.z - 48) < 0.5)

	// A number that isn't in the list is refused when its cell comes, and nothing of it stays.
	h, _ := object(&s, {}, 2)
	thing, _ := ecs.get(&s.w.objects, h, s.w.thing)
	thing.number = 2
	go(t, &s, {})
	testing.expect_value(t, enter(&s.w, {}, s.grounds[cell], starts), Error.Damaged)
	testing.expect_value(t, len(physics.bodies(&s.w.bodies)), 0)

	none: World
	testing.expect_value(t, init(&none, {size = flat.SIZE, lists = &Lists{}}), Error.Bad_Value)
}
