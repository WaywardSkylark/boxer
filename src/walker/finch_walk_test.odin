// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math/linalg"
import "core:slice"
import "core:testing"
import "../lib/physics"

@(private = "file")
Bird_Way :: struct {
	name: string,
	wish: Wish,
	push: [3]f32,          // kg m/s, after four seconds
}

@(private = "file")
bird_goes :: proc(t: ^testing.T, ways: []Bird_Way) {
	for way in ways {
		y: Yard
		bent_yard(t, &y, FINCH)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		go(t, &y, {}, 45)
		start := go(t, &y, way.wish, 240)
		body, _ := physics.find(&y.w, y.m.first)
		_, centre, _ := physics.mass_of(&y.w, body)
		if way.push != 0 do physics.push(&y.w, body, way.push * METRE, centre)
		r := go(t, &y, way.wish, 300)
		testing.expectf(t, !start.fell && !r.fell, "%s: it fell", way.name)
		if start.fell || r.fell do continue
		stop := halt(t, &y)
		log.infof("%s: %.2f m/s, leans %.1f degrees, %.1f kW; stops in %.1f m", way.name, r.speed, max(start.tilt, r.tilt), r.watts / 1e3, linalg.length(stop.far.xy))
		if way.wish.look.x == 0 && way.push == 0 {
			g := y.d.gait
			asked := linalg.length([2]f64{way.wish.move.x * (g.forward if way.wish.move.x > 0 else g.back), way.wish.move.y * g.aside})
			testing.expectf(t, abs(r.speed - asked) < 0.1 + 0.1 * asked, "%s: %.2f m/s instead of %.2f", way.name, r.speed, asked)
		}
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
	}
}

@(test)
bird_walks :: proc(t: ^testing.T) {
	bird_goes(t, {{"full", {move = {1, 0}}, 0}, {"half", {move = {0.5, 0}}, 0}, {"backwards", {move = {-1, 0}}, 0}, {"left", {move = {0, 1}}, 0}, {"on the spot", {look = {1, 0}}, 0}, {"full, turning", {move = {1, 0}, look = {-1, 0}}, 0}})
}
@(test)
bird_walks_on_when_pushed :: proc(t: ^testing.T) {
	bird_goes(t, {{"full, pushed ahead", {move = {1, 0}}, {40, 0, 0}}, {"full, pushed back", {move = {1, 0}}, {-40, 0, 0}}, {"full, pushed left", {move = {1, 0}}, {0, 40, 0}}, {"full, pushed right", {move = {1, 0}}, {0, -40, 0}}, {"backwards, pushed on", {move = {-1, 0}}, {-40, 0, 0}}, {"slanting, pushed ahead", {move = {0.7, -0.7}}, {40, 0, 0}}, {"turning, pushed left", {move = {1, 0}, look = {-1, 0}}, {0, 40, 0}}})
}

// Off at once where it was set down or has just landed, to rest, and from there everything else goes as before.
@(test)
bird_walks_and_leaps_in_turn :: proc(t: ^testing.T) {
	for late in ([]int{0, 10}) {
		y: Yard
		bent_yard(t, &y, FINCH)
		defer physics.destroy(&y.w)
		go(t, &y, {}, late)
		for leap in 0 ..< 2 {
			r := go(t, &y, {move = {1, 0.3}}, 240)
			testing.expectf(t, !r.fell && y.m.gait.walks, "it fell on walk %d", leap + 1)
			if r.fell do break
			halt(t, &y)
			go(t, &y, {load = 1}, 60)
			testing.expect(t, y.m.placed.deep > 0.8)
			flew := false
			for _ in 0 ..< 45 {
				go(t, &y, {}, 1)
				flew |= y.m.placed.does == .Flies
			}
			testing.expect(t, flew)
		}
		r := go(t, &y, {}, 270)              // after a crooked landing it needs a few steps
		testing.expect(t, !r.fell && r.last < 0.05 && y.m.placed.does == .Stands)
	}
}

// Hot motors can't hold the deepest crouch. It comes up again and doesn't tip over.
@(test)
bird_crouches_less_when_hot :: proc(t: ^testing.T) {
	y: Yard
	bent_yard(t, &y, FINCH)
	defer physics.destroy(&y.w)
	go(t, &y, {}, 45)
	for &leg in y.m.warm do for &motor in leg do motor = {winding = 90, housing = 80}
	r := go(t, &y, {load = 1}, 900)
	_, tilt := chassis(&y)
	f := feel(&y.m, &y.w, &y.d, METRE)
	log.infof("hips at %.2f m, leans %.1f degrees", f.middle.z - f.ankles[0].z, tilt)
	testing.expect(t, !r.fell && tilt < 3)
}

// Saved in the middle of a step and loaded into another world: from there the same to the bit.
@(test)
bird_walks_on_the_same :: proc(t: ^testing.T) {
	a, b: Yard
	bent_yard(t, &a, FINCH)
	defer physics.destroy(&a.w)
	bent_yard(t, &b, FINCH)
	defer physics.destroy(&b.w)
	wish := Wish{move = {0.7, 0.3}, look = {0.3, 0}}
	go(t, &a, wish, 200)
	saved, err := physics.save(&a.w)
	defer delete(saved)
	testing.expect_value(t, err, physics.Error.None)
	_, err = physics.load(&b.w, saved)
	testing.expect_value(t, err, physics.Error.None)
	b.m = a.m
	one, two := go(t, &a, wish, 200), go(t, &b, wish, 200)
	testing.expect(t, !one.fell && one == two)
	x, _ := physics.save(&a.w)
	defer delete(x)
	z, _ := physics.save(&b.w)
	defer delete(z)
	testing.expect(t, slice.equal(x, z) && a.m == b.m)
	log.infof("checksum %x", hash.crc64_xz(x))
}

// Moving controls leave the standing foot-placement gesture alone.
@(test)
bird_buttons_in_stride :: proc(t: ^testing.T) {
	control := 0.0
	for input, i in ([5]Wish{{}, {side = {1, 0}}, {side = {0, 1}}, {side = {1, 1}}, {load = 1}}) {
		y: Yard
		bent_yard(t, &y, FINCH)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		go(t, &y, {}, 45)
		ahead := Wish{move = {1, 0}}
		go(t, &y, ahead, 120)
		wish := input
		wish.move = ahead.move
		r := go(t, &y, wish, 120)
		testing.expectf(t, !r.fell && y.m.gait.walks, "stopped during pull %d", i)
		switch i {
		case 0: control = r.far.x
		case 1: testing.expect(t, r.far.y < -0.1 && y.m.assist.turn < 0)
		case 2: testing.expect(t, r.far.y > 0.1 && y.m.assist.turn > 0)
		case 3: testing.expect(t, r.far.x > control + 0.05)
		case 4: testing.expect(t, y.m.placed.height < y.d.gait.tall - 0.06)
		}
		r = go(t, &y, ahead, 150)
		testing.expectf(t, !r.fell && y.m.gait.walks, "stopped after pull %d", i)
		testing.expect(t, y.m.buttons.dip == 0 && y.m.buttons.time == 0 && y.m.buttons.effort == {})
		halt(t, &y)
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
	}
}

@(test)
bird_trigger_heat :: proc(t: ^testing.T) {
	d := FINCH
	m: Machine
	m.gait.walks = true
	wish := Wish{move = {1, 0}, side = {0.5, 1}}
	tuned: Design
	knee_buttons(&m, &d, wish, DT, &tuned)
	testing.expect_value(t, m.buttons.effort, [LEGS]f64{0.25, 0.5})
	m.warm[0][.Hock].winding = HOT
	knee_buttons(&m, &d, wish, DT, &tuned)
	testing.expect(t, m.buttons.effort == {})
	testing.expect(t, tuned.gait.forward > d.gait.forward)
}
