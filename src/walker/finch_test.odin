// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math"
import "core:slice"
import "core:testing"
import "../lib/physics"

@(private = "file")
Bird :: struct {
	using y: Yard,
	battery: f64,          // joules in the stores at first,
	coils:   [LEGS]f64,
	highest: f64,          // of the lower foot over the ground, metres
	tilt:    f64,          // degrees
	legs:    int,          // steps in which its own parts touched each other
	hottest: f64,          // most of the motors' watts in a step
}
@(private = "file")
bird_yard :: proc(t: ^testing.T, b: ^Bird, above: f64 = 0) {
	b.d = FINCH
	testing.expect_value(t, physics.init(&b.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
	ground := [?]physics.Shape{{solid = physics.Box{{4096, 4096, 32}}, place = {at = {0, 0, -32}, turn = 1}, friction = 0.9}}
	_, err := physics.create(&b.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
	testing.expect_value(t, err, physics.Error.None)
	rod := b.d.stands - b.d.ankle
	testing.expect_value(t, build(&b.m, &b.w, &b.d, 100, {{0, 0, f32(height_over_ground(&b.d, rod) + above) * METRE}, 1}, METRE, rod), physics.Error.None)
	b.battery = stored(&b.m.power, &b.d.power)
	for &c, i in b.m.coils do b.coils[i] = in_coil(&c, &b.d.coil)
}
@(private = "file")
go :: proc(t: ^testing.T, b: ^Bird, wish: Wish, steps: int) {
	b.highest, b.tilt, b.legs = 0, 0, 0
	for _ in 0 ..< steps {
		was := b.m.power.book.motors
		poses := steer(&b.m, &b.w, &b.d, wish, DT, METRE)
		testing.expect_value(t, before(&b.m, &b.w, &b.d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&b.w, DT), physics.Error.None)
		after(&b.m, &b.w, &b.d, DT, METRE)
		b.hottest = max(b.hottest, (b.m.power.book.motors - was) / DT)
		low := f64(1e3)
		for leg in 0 ..< LEGS {
			foot, _ := physics.find(&b.w, body_number(&b.m, leg, .Foot))
			place, _ := physics.place_of(&b.w, foot)
			low = min(low, f64(place.at.z) / METRE - b.d.parts[.Foot].half.z)
		}
		_, tilt := chassis(b)
		b.highest, b.tilt = max(b.highest, low), max(b.tilt, tilt)
		touch := false
		for i in 0 ..< bodies(&b.m) {
			body, _ := physics.find(&b.w, b.m.first + u64(i))
			found: [32]physics.Pressing
			for c in found[:min(physics.pressing(&b.w, body, found[:]), len(found))] {
				other, _ := physics.number_of(&b.w, c.other)
				touch |= other >= b.m.first
			}
		}
		if touch do b.legs += 1
	}
}
@(private = "file")
looks :: proc(b: ^Bird) -> f64 {
	f := feel(&b.m, &b.w, &b.d, METRE)
	return math.to_degrees(math.atan2(f.forward.y, f.forward.x))
}
@(private = "file")
adds_up :: proc(t: ^testing.T, b: ^Bird, loc := #caller_location) {
	testing.expect(t, missing(&b.m.power, &b.d.power, b.battery) < 1e-9, loc = loc)
	for &c, i in b.m.coils {
		gave := in_coil(&c, &b.d.coil) + c.given - b.coils[i]
		testing.expectf(t, gave < 0.01, "a spring made %v J out of nothing", gave, loc = loc)
	}
}

@(test)
bird_stands_crouches_and_leaps :: proc(t: ^testing.T) {
	b: Bird
	bird_yard(t, &b)
	defer physics.destroy(&b.w)
	go(t, &b, {}, 120)
	stands, _ := chassis(&b)
	mass := feel(&b.m, &b.w, &b.d, METRE).mass
	testing.expect(t, abs(mass - 321.2) < 0.01 && b.tilt < 1 && abs(stands - 0.97) < 0.03)
	from := b.m.power.battery
	go(t, &b, {}, 600)
	still, _ := chassis(&b)
	watts := (from - b.m.power.battery) / 10
	testing.expect(t, abs(still - stands) < 0.005 && b.tilt < 0.5)
	go(t, &b, {load = 1}, 90)
	low, _ := chassis(&b)
	testing.expect(t, b.tilt < 2)
	wound := in_coil(&b.m.coils[0], &b.d.coil)
	b.hottest = 0
	go(t, &b, {}, 180)
	end, tilt := chassis(&b)
	log.infof("hips at %.2f m and %.0f W, crouched at %.2f with %.0f J in each spring; leaped %.2f m with %.1f kW, leaned %.1f degrees; then at %.2f m, %.1f degrees; springs' rounding %.1f J",
		still, watts, low, wound, b.highest, b.hottest / 1e3, b.tilt, end, tilt, b.m.coils[0].rounding)
	testing.expectf(t, b.legs == 0, "its parts touched in %v steps", b.legs)
	testing.expect(t, stands - low > 0.25 && b.highest > 0.3 && tilt < 1 && abs(end - stands) < 0.02)
	adds_up(t, &b)
}

// The deeper it crouched, the higher it leaps. A touch of the button does nothing.
@(test)
bird_leaps_as_high_as_it_was_deep :: proc(t: ^testing.T) {
	last: f64
	for load in ([]f64{0.02, 0.35, 0.6, 1}) {
		b: Bird
		bird_yard(t, &b)
		defer physics.destroy(&b.w)
		go(t, &b, {}, 90)
		go(t, &b, {load = load}, 1 if load < 0.1 else 60)
		go(t, &b, {}, 180)
		_, tilt := chassis(&b)
		log.infof("button at %v: %.2f m up, leaned %.1f degrees", load, b.highest, b.tilt)
		testing.expect(t, tilt < 1 && (b.highest < 0.01 if load < 0.1 else b.highest > last + 0.04))
		last = b.highest
	}
}

// Lifts one foot, turns by a quarter on the other, stands there, puts it down and stands on both again. Each foot, both ways.
@(test)
bird_turns_on_one_foot :: proc(t: ^testing.T) {
	for lifted in 0 ..< LEGS do for way in ([]f64{1, -1}) {
		b: Bird
		bird_yard(t, &b)
		defer physics.destroy(&b.w)
		go(t, &b, {}, 60)
		up: Wish
		up.side[lifted] = 1
		lifts := 0
		for !b.m.placed.up[lifted] && lifts < 300 {
			go(t, &b, up, 1)
			lifts += 1
		}
		go(t, &b, up, 60)
		testing.expect(t, b.m.record.load[lifted] == 0 && b.m.record.load[1 - lifted] > 2000)
		turn := up
		turn.look.x = way
		takes := 0
		for looks(&b) * way < 80 && takes < 120 {
			go(t, &b, turn, 1)
			takes += 1
		}
		go(t, &b, up, 300)
		on_one, tilt, legs := looks(&b) * way, b.tilt, b.legs
		alone := b.m.record.load[lifted] == 0
		go(t, &b, {}, 180)
		_, last := chassis(&b)
		log.infof("foot %d lifted after %.2f s, %+.0f: past 80 degrees in %.2f s, stands at %.0f, leaned %.1f, its legs touched in %d steps; on both again %.1f degrees, loads %.0f",
			lifted, f64(lifts) * DT, way, f64(takes) * DT, on_one, tilt, legs, last, b.m.record.load)
		testing.expect(t, alone && on_one > 80 && on_one < 110 && tilt < 8)
		testing.expect(t, last < 3 && min(b.m.record.load[0], b.m.record.load[1]) > 800)
		adds_up(t, &b)
	}
}

@(test)
bird_keeps_its_balance :: proc(t: ^testing.T) {
	for blow in ([4][3]f32{{75, 0, 0}, {-75, 0, 0}, {0, 75, 0}, {0, -75, 0}}) do for on_one in ([]bool{false, true}) {
		b: Bird
		bird_yard(t, &b)
		defer physics.destroy(&b.w)
		wish := Wish{side = {1 if on_one else 0, 0}}
		go(t, &b, wish, 300)
		body, _ := physics.find(&b.w, b.m.first)
		_, centre, _ := physics.mass_of(&b.w, body)
		physics.push(&b.w, body, (blow * 0.5 if on_one else blow) * METRE, centre)
		go(t, &b, wish, 300)
		height, tilt := chassis(&b)
		log.infof("on one foot %v, pushed with %v kg m/s: leaned %.1f degrees, then %.1f, hips at %.2f m", on_one, blow * 0.5 if on_one else blow, b.tilt, tilt, height)
		testing.expect(t, tilt < 4 && height > 0.9)
	}
}

// Saved in the middle of a leap and loaded into another world: from there the same to the bit, and the same on every system.
@(test)
bird_goes_on_the_same :: proc(t: ^testing.T) {
	a, b: Bird
	bird_yard(t, &a)
	defer physics.destroy(&a.w)
	bird_yard(t, &b)
	defer physics.destroy(&b.w)
	go(t, &a, {load = 1}, 90)
	go(t, &a, {}, 12)
	saved, err := physics.save(&a.w)
	defer delete(saved)
	testing.expect_value(t, err, physics.Error.None)
	_, err = physics.load(&b.w, saved)
	testing.expect_value(t, err, physics.Error.None)
	b.m = a.m
	for y in ([]^Bird{&a, &b}) {
		go(t, y, {}, 120)
		go(t, y, {side = {0, 1}}, 90)
		go(t, y, {side = {0, 1}, look = {0.5, 0}}, 60)
	}
	one, _ := physics.save(&a.w)
	defer delete(one)
	two, _ := physics.save(&b.w)
	defer delete(two)
	testing.expect(t, slice.equal(one, two) && a.m == b.m)
	log.infof("checksum %x", hash.crc64_xz(one))
}
