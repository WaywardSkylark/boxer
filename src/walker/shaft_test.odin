// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math"
import "core:math/rand"
import "core:mem"
import "core:testing"

@(private = "file")
ENGINE :: Shaft_Def {
	fuel = 10.8e6, watts = 12e3, idle = 94, rated = 314, fastest = 398, inertia = 0.05, drag = 3,
	gears = {62, 50, 32}, shift = 0.25, train = 0.9, clutch = 2000, band = 3000, heavier = 160,
}

// Stands in for the world: two cranks with something heavy on each, which a load holds back. The motor pushes until the wish is reached.
@(private = "file")
Bench :: struct {
	s:     Shaft,
	d:     Shaft_Def,
	heavy: [LEGS]f64,          // kg m² at the crank
	load:  [LEGS]f64,          // newton metres against it
	speed: [LEGS]f64,
	loads: f64,                // joules that went into the loads
}
@(private = "file")
turn :: proc(b: ^Bench, order: Shaft_Order) {
	drives := before_shaft(&b.s, &b.d, order, b.speed, DT)
	pushes, work: [LEGS]f64
	for drive, i in drives {
		most := drive.most * DT
		pushes[i] = clamp(b.heavy[i] * (drive.wish - b.speed[i]) + b.load[i] * DT, -most, most)
		was := b.speed[i]
		b.speed[i] += (pushes[i] - b.load[i] * DT) / b.heavy[i]
		work[i] = pushes[i] * (was + b.speed[i]) / 2
		b.loads += b.load[i] * DT * (was + b.speed[i]) / 2
	}
	after_shaft(&b.s, &b.d, pushes, work, DT)
}
@(private = "file")
moving :: proc(b: ^Bench) -> (sum: f64) {
	for v, i in b.speed do sum += b.heavy[i] * v * v / 2
	return
}
// All there ever was: what the book says about the shaft, and what the legs say about the book.
@(private = "file")
adds_up :: proc(t: ^testing.T, b: ^Bench, first, legs_first: f64, loc := #caller_location) {
	sum := stored_in_shaft(&b.s, &b.d) + b.s.book.cranks + b.s.book.rounding
	for l in b.s.book.lost do sum += l
	testing.expectf(t, abs(sum - first) < 1e-11 * first, "%v J are missing of %v", first - sum, first, loc = loc)
	legs := moving(b) + b.loads - legs_first
	testing.expectf(t, abs(legs - b.s.book.cranks) < 1e-9 * max(abs(b.s.book.cranks), 1000), "the legs have %v J, the book gave %v", legs, b.s.book.cranks, loc = loc)
}

// Any weights and speeds, one clutch or both: it never makes energy, and the shaft and the legs come together. Without the engine,
// which would hide it.
@(test)
clutches_never_make_energy :: proc(t: ^testing.T) {
	state := rand.create(7)
	context.random_generator = rand.default_random_generator(&state)
	least := f64(0)
	for i in 0 ..< 20_000 {
		b := Bench{d = ENGINE}
		b.d.drag, b.d.idle = 0, 1e-9
		b.d.watts = 0
		b.d.inertia *= math.pow(10, rand.float64_range(-0.7, 0.7))
		b.s = make_shaft(&b.d)
		b.s.gear = rand.int_max(GEARS)
		b.s.speed = rand.float64_range(20, 400)
		half := b.d.inertia * b.d.gears[b.s.gear] * b.d.gears[b.s.gear] / 2
		order := Shaft_Order{gear = b.s.gear, clutch = {1, 1 if i % 2 == 0 else 0}}
		b.d.clutch = math.pow(10, rand.float64_range(1.5, 5))
		for leg in 0 ..< LEGS {
			b.heavy[leg] = b.d.train * min(math.pow(10, rand.float64_range(0, 2.5)), half + 2 * b.d.heavier)
			b.speed[leg] = rand.float64_range(-2, 20)
		}
		first, legs_first := stored_in_shaft(&b.s, &b.d), moving(&b)
		for _ in 0 ..< 60 {
			before := b.s.book.rounding
			turn(&b, order)
			if b.s.speed > 0 do least = min(least, (b.s.book.rounding - before) / (first - b.s.fuel + legs_first))
		}
		adds_up(t, &b, first, legs_first)
		// A shaft lighter than this one in its fastest gear only gets there more slowly.
		if half >= 25 && b.d.clutch > 2e4 && b.s.speed > 1 {
			apart := abs(b.s.speed / b.d.gears[b.s.gear] - b.speed[0])
			testing.expectf(t, apart < 0.05, "%v apart after a second: shaft %v, leg %v", apart, 2 * half, b.heavy[0])
		}
	}
	log.infof("least heat in a step: %v of all energy", least)
	testing.expect(t, least > -1e-12)
}

// The loaded machine on one leg and the other leg in the air, in every gear, both clutches shut at once on standing legs.
@(test)
heavy_legs_do_not_shake :: proc(t: ^testing.T) {
	for gear in 0 ..< GEARS {
		b := Bench{d = ENGINE, heavy = {155, 6}}
		b.s = make_shaft(&b.d)
		b.s.speed, b.s.gear = 314, gear
		first := stored_in_shaft(&b.s, &b.d)
		last := [LEGS]f64{100, 100}
		for k in 0 ..< 240 {
			turn(&b, {throttle = 0.6, gear = gear, clutch = 1})
			if k < 60 do continue
			for v, i in b.speed {
				slip := abs(b.s.speed / b.d.gears[gear] - v)
				testing.expectf(t, slip < 0.2 && slip < last[i] + 1e-3, "gear %v, leg %v: slips by %v, before %v", gear, i, slip, last[i])
				last[i] = slip
			}
		}
		log.infof("gear %v: %.2f and %.2f turns a second, clutch lost %.0f J, gears %.0f J", gear, b.speed[0] / math.TAU, b.speed[1] / math.TAU, b.s.book.lost[.Clutch], b.s.book.lost[.Gears])
		testing.expect(t, b.speed[0] > 3 && b.s.book.lost[.Clutch] > 0)
		adds_up(t, &b, first, 0)
	}
}

// A minute with everything in it, twice, and once more from a copy of the middle: the same bits, on every system.
@(test)
a_minute_adds_up_and_repeats :: proc(t: ^testing.T) {
	ordered :: proc(k: int) -> (o: Shaft_Order, load: [LEGS]f64) {
		o = {throttle = f64(k / 40 % 5) / 4, gear = k / 500 % GEARS}
		for leg in 0 ..< LEGS {
			phase := (k + 15 * leg) % 30
			o.clutch[leg] = 1 if phase < 20 else 0.3
			if k / 200 % 4 == 3 && phase > 24 do o.band[leg] = 0.7
			load[leg] = 250 if phase < 15 else -60
		}
		return
	}
	middle: Bench
	sums: [2]u32
	for &sum in sums {
		b := Bench{d = ENGINE, heavy = {45, 45}}
		b.s = make_shaft(&b.d)
		first := stored_in_shaft(&b.s, &b.d)
		for k in 0 ..< 3600 {
			if k == 1800 do middle = b
			o: Shaft_Order
			o, b.load = ordered(k)
			turn(&b, o)
			sum = hash.crc32(mem.any_to_bytes(b.s.speed), sum)
			testing.expect(t, b.s.speed > 0)
		}
		adds_up(t, &b, first, 0)
		used := first - stored_in_shaft(&b.s, &b.d)
		log.infof("used %.0f J: legs %.0f, lost %.0f, rounding %v", used, b.s.book.cranks, b.s.book.lost, b.s.book.rounding)
		testing.expect(t, abs(b.s.book.rounding) < 0.002 * used)
		for k in 1800 ..< 3600 {
			o: Shaft_Order
			o, middle.load = ordered(k)
			turn(&middle, o)
		}
		testing.expect(t, middle.s == b.s && middle.speed == b.speed)
	}
	testing.expect_value(t, sums[0], sums[1])
	testing.expect_value(t, sums[0], 3018805591)
}

@(test)
engine_alone :: proc(t: ^testing.T) {
	b := Bench{d = ENGINE, heavy = {45, 45}}
	b.s = make_shaft(&b.d)
	for _ in 0 ..< 300 do turn(&b, {})
	testing.expectf(t, abs(b.s.speed - b.d.idle) < 1, "idles at %v", b.s.speed)

	// Full throttle and nothing to drive: as fast as it can, and how long from 2000 to 3600 turns a minute.
	from, to := 0, 0
	for k in 0 ..< 300 {
		turn(&b, {throttle = 1})
		if from == 0 && b.s.speed > 209 do from = k
		if to == 0 && b.s.speed > 377 do to = k
	}
	log.infof("top %.0f rad/s, from 2000 to 3600 in %.2f s", b.s.speed, f64(to - from) * DT)
	testing.expect(t, b.s.speed > 377 && b.s.speed < b.d.fastest && to > from && f64(to - from) * DT < 0.6)

	// Clutches shut on legs that can't move: it goes down, but lets go before it dies.
	b.heavy = 1e9
	for _ in 0 ..< 300 {
		turn(&b, {throttle = 1, clutch = 1})
		testing.expect(t, b.s.speed > b.d.idle * 0.7)
	}

	// While the gear changes nothing is joined.
	b.heavy = 45
	turn(&b, {gear = 2, clutch = 1})
	testing.expect(t, b.s.sides[0].joined == .Nothing && b.s.gear == 2)
	for _ in 0 ..< 20 do turn(&b, {gear = 2, clutch = 1})
	testing.expect(t, b.s.sides[0].joined == .Clutch)

	// The band stops a crank and holds it against a load.
	b.speed, b.load = 5, 1000
	for _ in 0 ..< 60 do turn(&b, {gear = 2, band = 1})
	testing.expect(t, abs(b.speed[0]) < 1e-9 && b.s.book.lost[.Band] > 500)

	// Without fuel it stands still.
	b.s.fuel = 0
	for _ in 0 ..< 600 do turn(&b, {gear = 2, throttle = 1})
	testing.expect_value(t, b.s.speed, 0)
}

// The joint's work is what crank and lever put into it, at every place of the crank, the dead ones too.
@(test)
crank_and_lever_share_the_work :: proc(t: ^testing.T) {
	A_BIT :: 1e-6
	c := Crank{trim = 0.1, stroke = 0.25, turn = -3}
	for _ in 0 ..< 100 {
		at :: proc(c: Crank) -> f64 {
			angle, _ := crank_joint(c, math.sin(c.turn), math.cos(c.turn))
			return angle
		}
		_, by := crank_joint(c, math.sin(c.turn), math.cos(c.turn))
		on, longer := c, c
		crank_on(&on, 1, A_BIT)
		longer.stroke += A_BIT
		testing.expect(t, abs((at(on) - at(c)) / A_BIT - by.turn) < 1e-5 && abs((at(longer) - at(c)) / A_BIT - by.stroke) < 1e-5)
		testing.expect(t, abs(c.turn) <= math.PI)
		crank_on(&c, 6.3, DT)
	}
}
