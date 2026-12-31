// SPDX-License-Identifier: GPL-2.0-or-later
// The bodies in assets/bodies walk: on the flat, and the spider over a step.
package bodies_test

import "core:fmt"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "../../src/bodies"
import "../../src/lib/physics"

M :: 32

// Ten seconds of walking after one of standing. Gives the speed over the last five, metres a second.
walks :: proc(t: ^testing.T, plan: []byte, speed: f64, step: f64, place := #caller_location) -> (went: f64) {
	b: bodies.Body
	problem := bodies.read(&b, plan)
	defer bodies.destroy(&b)
	if !testing.expect_value(t, problem.text, "", loc = place) do return
	w: physics.World
	_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 2})
	defer physics.destroy(&w)
	ground := [?]physics.Shape{
		{solid = physics.Box{{54 * M, 20 * M, M}}, place = {at = {-50 * M, 0, -M}, turn = 1}, friction = 0.8},
		{solid = physics.Box{{50 * M, 20 * M, M}}, place = {at = {54 * M, 0, f32(step - 1) * M}, turn = 1}, friction = 0.8},
	}
	_, _ = physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	m: bodies.Mover
	problem = bodies.start(&m, &w, &b, 100, 0, M)
	if !testing.expect_value(t, problem.text, "", loc = place) do return
	from: f64
	for n in 0 ..< 11 * 240 {
		wish: bodies.Wish
		if n >= 240 do wish.speed.x = speed
		bodies.step(&m, &w, &b, wish, 1.0 / 240, M)
		_ = physics.step(&w, 1.0 / 240)
		bodies.after(&m, &w, M)
		if !testing.expectf(t, !m.fallen, "fell after %.2f s", f64(n) / 240, loc = place) do return
		if n == 6 * 240 do from = bodies.seen(&m, &w, M).at.x
		free_all(context.temp_allocator)
	}
	return (bodies.seen(&m, &w, M).at.x - from) / 5
}

@(test)
human_walks :: proc(t: ^testing.T) {
	went := walks(t, #load("../../assets/bodies/human.json5"), 1, 0)
	testing.expectf(t, abs(went - 1) < 0.1, "%.2f m/s", went)
}

// Its ankle can't hold it on its toes: the push has to stay under the foot.
@(test)
weak_ankles_walk :: proc(t: ^testing.T) {
	went := walks(t, #load("../../assets/bodies/finch.json5"), 0.8, 0)
	testing.expectf(t, abs(went - 0.8) < 0.1, "%.2f m/s", went)
}

// Two feet at a time, and joints far weaker one way than the other.
@(test)
dog_trots :: proc(t: ^testing.T) {
	went := walks(t, #load("../../assets/bodies/dog.json5"), 1.4, 0)
	testing.expectf(t, abs(went - 1.4) < 0.14, "%.2f m/s", went)
}

@(test)
spider_walks_up_a_step :: proc(t: ^testing.T) {
	went := walks(t, #load("../../assets/bodies/spider.json5"), 1.4, 0.3)
	testing.expectf(t, abs(went - 1.4) < 0.14, "%.2f m/s", went)
}

Trial :: struct {went, extra, work: f64, hooked: int, open: f64, fallen: bool}

// Ten seconds after a start of its own. `extra` is what the body gained beyond what drives and springs gave: less than 0 is a loss that
// isn't in the book, more is made from nothing.
energy :: proc(t: ^testing.T, plan: string, speed: f64, habits: Maybe(bodies.Habits) = nil) -> (r: Trial) {
	b: bodies.Body
	problem := bodies.read(&b, transmute([]byte)plan)
	defer bodies.destroy(&b)
	testing.expect_value(t, problem.text, "")
	if h, given := habits.?; given do b.plan.habits = h
	w: physics.World
	_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 2})
	defer physics.destroy(&w)
	ground := [?]physics.Shape{{solid = physics.Box{{150 * M, 20 * M, M}}, place = {at = {0, 0, -M}, turn = 1}, friction = 0.8}}
	_, _ = physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	m: bodies.Mover
	problem = bodies.start(&m, &w, &b, 100, 0, M)
	testing.expect_value(t, problem.text, "")
	has :: proc(m: ^bodies.Mover, w: ^physics.World) -> f64 {
		at := bodies.seen(m, w, M)
		return m.mass * (at.speed.x * at.speed.x + at.speed.y * at.speed.y + at.speed.z * at.speed.z) / 2 + m.mass * bodies.GRAVITY * at.at.z
	}
	before := has(&m, &w)
	for n in 0 ..< int(11 + speed) * 240 {
		if m.fallen do break
		// A metre a second more each second.
		bodies.step(&m, &w, &b, {speed = {clamp(f64(n) / 240 - 1, 0, speed), 0}}, 1.0 / 240, M)
		_ = physics.step(&w, 1.0 / 240)
		bodies.after(&m, &w, M)
		free_all(context.temp_allocator)
	}
	k := m.book
	r = {went = bodies.seen(&m, &w, M).at.x, extra = has(&m, &w) - before - (k.work - k.taken + k.springs), work = k.work, fallen = m.fallen}
	stored: f64
	for &foot, i in m.feet do for s, j in m.legs[i].springs do if foot.hooked[j] {
		r.hooked += 1
		stored += s.stiff * foot.wound[j] * foot.wound[j] / 2
	}
	r.open = k.springs + k.clutches + stored
	return
}

SPIDER := #load("../../assets/bodies/spider.json5", string)
HUMAN := #load("../../assets/bodies/human.json5", string)

// Nothing runs on energy it wasn't given.
@(test)
no_speed_from_nowhere :: proc(t: ^testing.T) {
	for c in ([?]struct {name, plan: string, speed: f64}{{"spider", SPIDER, 1.4}, {"spider", SPIDER, 5}, {"human", HUMAN, 1.4}, {"human", HUMAN, 1.8}}) {
		r := energy(t, c.plan, c.speed)
		testing.expectf(t, !r.fallen, "%s at %.1f fell", c.name, c.speed)
		testing.expectf(t, r.extra < 0.05 * r.work, "%s at %.1f m/s: %.0f J from nowhere, the drives worked %.0f", c.name, c.speed, r.extra, r.work)
		when #config(SHOW, false) do fmt.printf("%s %.1f: went %.1f m, extra %.0f J, work %.0f, fallen %v\n", c.name, c.speed, r.went, r.extra, r.work, r.fallen)
	}
}

// Feet that land while they still go forward: the ground stops them, and that costs the body. A bent leg weighs more at its foot than a
// stretched one; reckoned too light it lands for less than it took off with, and walking pays.
@(test)
landing_late_doesnt_pay :: proc(t: ^testing.T) {
	// The habits of a practised spider, whatever the file's own are by now.
	r := energy(t, SPIDER, 5, bodies.Habits{stays = {1.9000, 0.6982}, swings = {1.1875, 1.0332}, keeps = 0.5000, gathers = 0.3500, rolls = 0.8000, straight = 0.9825, rises = 0.5775, clears = 0.0570})
	testing.expect(t, !r.fallen)
	testing.expectf(t, r.extra < 0, "%.0f J from nowhere, the drives worked %.0f", r.extra, r.work)
	when #config(SHOW, false) do fmt.printf("late: went %.1f m, extra %.0f J, work %.0f\n", r.went, r.extra, r.work)
}

// The spider walks with springs that throw its legs, and the body gets no more than drives and springs give.
@(test)
springs_throw_the_legs :: proc(t: ^testing.T) {
	THROW :: `drives: [{name: "throw", kind: "spring", over: ["hip.turn"], torque: 183, rest: 0, wind: 35, clutch: true},`
	with, _ := strings.replace(SPIDER, "drives: [", THROW, 1)
	defer delete(with)
	// With everybody's habits: the spring is fitted to their swing, and this is about springs, not about what the spider has practised.
	plain, sprung := energy(t, SPIDER, 1.4, bodies.HABITS), energy(t, with, 1.4, bodies.HABITS)
	testing.expect(t, !plain.fallen && !sprung.fallen)
	testing.expect_value(t, sprung.hooked, 8)
	testing.expectf(t, abs(sprung.went - plain.went) < 0.5, "%.2f m, %.2f without springs", sprung.went, plain.went)
	testing.expectf(t, abs(sprung.open) < 1e-6, "%.3f J not in the book", sprung.open)
	testing.expectf(t, sprung.extra < plain.extra + 0.015 * plain.work, "%.0f J from nowhere, %.0f without springs, of %.0f", sprung.extra, plain.extra, plain.work)
}

// Where a foot finds no hold, at the edge of a pit, the leg has no speed from the ground that wasn't there: braking it would pay.
@(test)
nothing_from_nowhere_at_a_pit :: proc(t: ^testing.T) {
	extra, work: f64
	for start in 0 ..< 8 {
		b: bodies.Body
		problem := bodies.read(&b, transmute([]byte)HUMAN)
		defer bodies.destroy(&b)
		testing.expect_value(t, problem.text, "")
		// Longer steps than its own: it comes over the edge at full speed.
		b.plan.habits.swings[0], b.plan.habits.keeps = 1.3125, 0.525
		w: physics.World
		_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 4})
		defer physics.destroy(&w)
		ground := [?]physics.Shape{
			{solid = physics.Box{{8 * M, 12 * M, M}}, place = {at = {2 * M, 0, -M}, turn = 1}, friction = 0.8},
			{solid = physics.Box{{M, 12 * M, M}}, place = {at = {10.5 * M, 0, -2 * M}, turn = 1}, friction = 0.8},
			{solid = physics.Box{{8 * M, 12 * M, M}}, place = {at = {19 * M, 0, -M}, turn = 1}, friction = 0.8},
		}
		_, _ = physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		m: bodies.Mover
		problem = bodies.start(&m, &w, &b, 100, 0, M)
		testing.expect_value(t, problem.text, "")
		has :: proc(m: ^bodies.Mover, w: ^physics.World) -> f64 {
			at := bodies.seen(m, w, M)
			return m.mass * (at.speed.x * at.speed.x + at.speed.y * at.speed.y + at.speed.z * at.speed.z) / 2 + m.mass * bodies.GRAVITY * at.at.z
		}
		before := has(&m, &w)
		for n in 0 ..< 12 * 240 {
			if m.fallen do break
			bodies.step(&m, &w, &b, {speed = {1.8 if n > 240 + 7 * start else 0, 0}}, 1.0 / 240, M)
			_ = physics.step(&w, 1.0 / 240)
			bodies.after(&m, &w, M)
			free_all(context.temp_allocator)
		}
		gained := has(&m, &w) - before - (m.book.work - m.book.taken + m.book.springs)
		when #config(SHOW, false) do fmt.printf("pit, start %d: %.1f m, extra %.0f J, work %.0f, fallen %v\n", start, bodies.seen(&m, &w, M).at.x, gained, m.book.work, m.fallen)
		testing.expect(t, bodies.seen(&m, &w, M).at.x > 9, "it came to the pit")
		extra += max(gained, 0)
		work += m.book.work
	}
	testing.expectf(t, extra < 0.05 * work, "%.0f J from nowhere, the drives worked %.0f", extra, work)
}

// The ground under a standing foot is gone from one step to the next. The leg is where it was, and as slow.
@(test)
a_foot_that_loses_its_hold_is_not_thrown :: proc(t: ^testing.T) {
	b: bodies.Body
	problem := bodies.read(&b, transmute([]byte)HUMAN)
	defer bodies.destroy(&b)
	testing.expect_value(t, problem.text, "")
	w: physics.World
	_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 2})
	defer physics.destroy(&w)
	ground := [?]physics.Shape{{solid = physics.Box{{10 * M, 10 * M, M}}, place = {at = {0, 0, -M}, turn = 1}, friction = 0.8}}
	_, _ = physics.create(&w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	m: bodies.Mover
	problem = bodies.start(&m, &w, &b, 100, 0, M)
	testing.expect_value(t, problem.text, "")
	for _ in 0 ..< 60 {
		bodies.step(&m, &w, &b, {}, 1.0 / 240, M)
		_ = physics.step(&w, 1.0 / 240)
	}
	foot := &m.feet[0]
	testing.expect(t, foot.stands)
	was := foot.angles
	foot.hold.z -= 0.5
	bodies.step(&m, &w, &b, {}, 1.0 / 240, M)
	free_all(context.temp_allocator)
	testing.expect(t, !foot.stands)
	testing.expect_value(t, foot.angles, was)
	testing.expectf(t, linalg.length(foot.speed) < 0.5, "%.1f m/s", linalg.length(foot.speed))
}

// Both feet on a block of their own, which goes `goes` metres a second from the start and `then` after a quarter of a second.
stands_on :: proc(t: ^testing.T, goes, then: [3]f32, steps: int) -> (held: [2]bool, speeds: [2]f64) {
	b: bodies.Body
	problem := bodies.read(&b, transmute([]byte)HUMAN)
	defer bodies.destroy(&b)
	testing.expect_value(t, problem.text, "")
	w: physics.World
	_ = physics.init(&w, {gravity = {0, 0, -9.8 * M}, metre = M, sub_steps = 2})
	defer physics.destroy(&w)
	block := [?]physics.Shape{{solid = physics.Box{{10 * M, 5 * M, M}}, place = physics.HERE, friction = 0.8}}
	for side, i in ([2]f32{5, -5}) {
		on, _ := physics.create(&w, {number = u64(1 + i), kind = .Driven, place = {at = {0, side * M, -M}, turn = 1}, shapes = block[:]})
		_ = physics.set_motion(&w, on, goes * M, 0)
	}
	m: bodies.Mover
	problem = bodies.start(&m, &w, &b, 100, 0, M)
	testing.expect_value(t, problem.text, "")
	trunk, _ := physics.find(&w, 100)
	_ = physics.set_motion(&w, trunk, goes * M, 0)
	// It wants to go as fast as what it stands on: so it stands on that.
	wish := bodies.Wish{speed = {f64(goes.x), 0}}
	for n in 0 ..< 60 + steps {
		if n == 60 {
			for foot in m.feet do testing.expect(t, foot.stands)
			under, _ := physics.find(&w, 1)
			_ = physics.set_motion(&w, under, then * M, 0)
		}
		bodies.step(&m, &w, &b, wish, 1.0 / 240, M)
		_ = physics.step(&w, 1.0 / 240)
		free_all(context.temp_allocator)
	}
	for foot, i in m.feet do held[i], speeds[i] = foot.stands, linalg.length(foot.speed)
	return
}

// A stone that shoots out from under a foot doesn't take the leg along.
@(test)
a_foot_lets_go_of_what_shoots_away :: proc(t: ^testing.T) {
	held, speeds := stands_on(t, 0, {8, 0, 0}, 1)
	testing.expect(t, held != {true, true} && held != {false, false}, "the foot on the block that shot away lets go, the other stands")
	for speed in speeds do testing.expectf(t, speed < 0.5, "%.1f m/s", speed)
}

@(test)
a_foot_keeps_a_lift :: proc(t: ^testing.T) {
	held, _ := stands_on(t, {0, 0, 1}, {0, 0, 1}, 60)
	testing.expect_value(t, held, [2]bool{true, true})
}

@(test)
a_foot_keeps_a_moving_deck :: proc(t: ^testing.T) {
	held, _ := stands_on(t, {3, 0, 0}, {3, 0, 0}, 1)
	testing.expect_value(t, held, [2]bool{true, true})
}
