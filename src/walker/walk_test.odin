// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:hash"
import "core:log"
import "core:math/linalg"
import "core:slice"
import "core:testing"
import "../lib/physics"

// What came of some time of walking.
Walked :: struct {
	seconds:  f64,
	far:      [3]f64,          // metres from where it began, in the world
	speed:    f64,             // over the ground, on average
	last:     f64,             // and in the last second. It sways from side to side, so this is less exact
	tilt:     f64,             // degrees, the most the chassis leaned
	slip:     f64,             // metres the carrying feet moved
	watts:    f64,             // out of the battery, on average
	peak:     f64,             // and the most in one step
	air:      f64,             // out of the tank, the compressor's not counted: joules
	fell:     bool,
}
go :: proc(t: ^testing.T, y: ^Yard, wish: Wish, steps: int) -> (r: Walked) {
	f := feel(&y.m, &y.w, &y.d, METRE)
	from, late := f.at, f.at
	battery, air := y.m.power.battery, y.m.power.book.lost[.Valve] + y.m.power.book.lost[.Used_Air]
	r.seconds = f64(steps) * DT
	for i in 0 ..< steps {
		had, stood, ankles := y.m.power.battery, y.m.record.stands, f.ankles
		poses := steer(&y.m, &y.w, &y.d, wish, DT, METRE)
		testing.expect_value(t, before(&y.m, &y.w, &y.d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&y.w, DT), physics.Error.None)
		after(&y.m, &y.w, &y.d, DT, METRE)
		f = feel(&y.m, &y.w, &y.d, METRE)
		for leg in 0 ..< LEGS do if stood[leg] && y.m.record.stands[leg] do r.slip += linalg.length(f.ankles[leg].xy - ankles[leg].xy)
		at, tilt := chassis(y)
		r.tilt, r.peak = max(r.tilt, tilt), max(r.peak, (had - y.m.power.battery) / DT)
		if i == steps - 60 do late = f.at
		// Over the lower foot: the ground may slope.
		if at - min(f.ankles[0].z, f.ankles[1].z) < (0.8 * y.d.placed.low if y.d.placed.low > 0 else 0.76 * y.d.stands if .Knee in y.d.has else 1) || tilt > 45 {
			r.fell = true
			break
		}
	}
	r.far = f.at - from
	r.last = linalg.length((f.at - late).xy)
	r.speed = r.last if wish.look.x != 0 else linalg.length(r.far.xy) / r.seconds
	r.watts = (battery - y.m.power.battery) / r.seconds
	r.air = y.m.power.book.lost[.Valve] + y.m.power.book.lost[.Used_Air] - air
	return
}
// Lets go of the sticks, waits until it stands, at most 20 seconds, and looks two seconds later.
halt :: proc(t: ^testing.T, y: ^Yard) -> (r: Walked) {
	from := feel(&y.m, &y.w, &y.d, METRE).at
	tilt := 0.0
	for i := 0; i < 20 && y.m.gait.walks && !r.fell; i += 1 {
		r = go(t, y, {}, 60)
		tilt = max(tilt, r.tilt)
	}
	if !r.fell do r = go(t, y, {}, 120)
	r.far, r.tilt = feel(&y.m, &y.w, &y.d, METRE).at - from, max(r.tilt, tilt)
	_, tilt = chassis(y)
	testing.expectf(t, !r.fell && !y.m.gait.walks && r.last < 0.05 && tilt < 4, "it doesn't stand: fell %v, walks %v, %.3f m/s, leans %.2f", r.fell, y.m.gait.walks, r.last, tilt)
	return
}

Way :: struct {
	name:    string,
	wish:    Wish,
	push:    f32,              // kg m/s to the left at the height of the rider, after ten seconds
}
walks :: proc(t: ^testing.T, ways: []Way) {
	for way in ways {
		y: Yard
		yard(t, &y, 0.5)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		seen: Seen
		hold(t, &y, 60, &seen)
		start := go(t, &y, way.wish, 600)
		if way.push != 0 {
			body, _ := physics.find(&y.w, y.m.first)
			_, centre, _ := physics.mass_of(&y.w, body)
			physics.push(&y.w, body, {0, way.push * METRE, 0}, centre)
		}
		r := go(t, &y, way.wish, 900)
		testing.expectf(t, !start.fell && !r.fell, "%s: it fell", way.name)
		if start.fell || r.fell do continue
		stop := halt(t, &y)
		log.infof("%s: %.2f m/s, leans %.1f degrees, slips %.0f mm a metre, %.1f kW, peak %.1f, air %.0f J; stops in %.1f m",
			way.name, r.speed, r.tilt, 1e3 * r.slip / max(linalg.length(r.far), r.speed * r.seconds, 1), r.watts / 1e3, max(start.peak, r.peak) / 1e3, start.air + r.air, linalg.length(stop.far.xy))
		// On a level floor and at its own pace it goes about as fast as asked.
		if way.wish.look.x == 0 {
			asked := linalg.length(y.d.gait.forward * [2]f64{way.wish.move.x if way.wish.move.x > 0 else way.wish.move.x * y.d.gait.back / y.d.gait.forward, way.wish.move.y * y.d.gait.aside / y.d.gait.forward})
			testing.expectf(t, abs(r.speed - asked) < 0.25 + 0.1 * asked, "%s: %.2f m/s instead of %.2f", way.name, r.speed, asked)
		}
		testing.expectf(t, max(start.peak, r.peak) < 1.1 * y.d.power.motors_peak, "%s: %.1f kW", way.name, max(start.peak, r.peak) / 1e3)
		testing.expectf(t, missing(&y.m.power, &y.d.power, first) < 1e-9, "%s: %v missing", way.name, missing(&y.m.power, &y.d.power, first))
	}
}

@(test)
walks_straight :: proc(t: ^testing.T) {
	walks(t, {{"0.6 m/s", {move = {0.3, 0}}, 0}, {"1 m/s", {move = {0.5, 0}}, 0}, {"2 m/s", {move = {1, 0}}, 0}, {"backwards", {move = {-1, 0}}, 0}})
}
@(test)
walks_aside_and_turns :: proc(t: ^testing.T) {
	walks(t, {
		{"to the left", {move = {0, 1}}, 0},
		{"to the right, half", {move = {0, -0.5}}, 0},
		{"2 m/s and to the left", {move = {1, 0.75}}, 0},
		{"turning on the spot", {look = {1, 0}}, 0},
		{"1 m/s, turning right", {move = {0.5, 0}, look = {-1, 0}}, 0},
		{"2 m/s, turning left", {move = {1, 0}, look = {1, 0}}, 0},
		{"backwards, turning left", {move = {-1, 0}, look = {1, 0}}, 0},
	})
}
@(test)
walks_on_when_pushed :: proc(t: ^testing.T) {
	walks(t, {
		{"in place, pushed", {move = {0.01, 0}}, 150},
		{"1 m/s, pushed", {move = {0.5, 0}}, 200},
		{"1 m/s, pushed to the right", {move = {0.5, 0}}, -200},
		{"2 m/s, pushed", {move = {1, 0}}, 100},
		{"2 m/s, pushed to the right", {move = {1, 0}}, -100},
	})
}

// Hard ground, gravel and wet earth, one after the other: the foot's own grip is 0.9. Then it stops on each.
@(test)
walks_where_it_slips :: proc(t: ^testing.T) {
	GRIPS :: [3]f32{0.8, 0.5, 0.25}
	LONG :: 16           // metres each
	strip :: proc(t: ^testing.T, y: ^Yard, from: f32) {
		y.d = HARE
		testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
		for grip, i in GRIPS {
			// The first and the last go on.
			low, high := f32(i * LONG) - (30 if i == 0 else 0), f32((i + 1) * LONG) + (30 if i == 2 else 0)
			ground := [1]physics.Shape{{solid = physics.Box{{(high - low) / 2 * METRE, 640, 32}}, place = {at = {(low + high) / 2 * METRE, 0, -32}, turn = 1}, friction = grip}}
			_, err := physics.create(&y.w, {number = 1 + u64(i), kind = .Fixed, place = physics.HERE, shapes = ground[:]})
			testing.expect_value(t, err, physics.Error.None)
		}
		at := [3]f32{from, 0, f32(height_over_ground(&y.d, 0.5))} * METRE
		testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {at, 1}, METRE, 0.5), physics.Error.None)
	}
	for stick in ([]f64{0.5, 1}) {
		y: Yard
		strip(t, &y, 0)
		defer physics.destroy(&y.w)
		for name, i in ([3]string{"hard", "gravel", "wet"}) {
			from := feel(&y.m, &y.w, &y.d, METRE).at.x
			r := go(t, &y, {move = {stick, 0}}, int((f64((i + 1) * LONG) - from) / (stick * 2) / DT))
			testing.expectf(t, !r.fell, "%s at %.0f m/s: it fell", name, stick * 2)
			if r.fell do break
			log.infof("%s at %.0f m/s: %.2f m/s, leans %.1f degrees, slips %.0f mm a metre, %.1f kW, air %.0f J a metre", name, stick * 2, r.last, r.tilt, 1e3 * r.slip / r.far.x, r.watts / 1e3, r.air / r.far.x)
		}
	}
	for name, i in ([3]string{"hard", "gravel", "wet"}) {
		y: Yard
		strip(t, &y, f32(i * LONG) + (-14 if i == 0 else 1))
		defer physics.destroy(&y.w)
		r := go(t, &y, {move = {1, 0}}, 540)
		testing.expectf(t, !r.fell, "%s: it fell before the stop", name)
		if r.fell do continue
		stop := halt(t, &y)
		log.infof("%s: stops from %.2f m/s in %.1f m, leans %.1f degrees", name, r.last, linalg.length(stop.far.xy), stop.tilt)
	}
}

// Ground of triangles that meet every metre, as in a map: they put points under the middle of a foot, and one that stands on
// those has no grip against turning. It holds a line by the stick, and stops where it isn't wet.
@(test)
walks_over_joins :: proc(t: ^testing.T) {
	WIDE, LONG :: 13, 80
	for grip, i in ([3]f32{0.8, 0.5, 0.25}) {
		y := Yard{d = HARE}
		testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&y.w)
		points: [WIDE * LONG][3]f32
		triangles: [2 * (WIDE - 1) * (LONG - 1)][3]u32
		for &p, k in points do p = {f32(k % LONG) - 5, f32(k / LONG) - WIDE / 2, 0} * METRE
		for k in 0 ..< len(triangles) / 2 {
			a := u32(k / (LONG - 1) * LONG + k % (LONG - 1))
			triangles[2 * k], triangles[2 * k + 1] = {a, a + 1, a + LONG + 1}, {a, a + LONG + 1, a + LONG}
		}
		testing.expect_value(t, physics.add_mesh(&y.w, 1, points[:], triangles[:]), physics.Error.None)
		ground := [1]physics.Shape{{solid = physics.Mesh{1}, place = physics.HERE, friction = grip}}
		_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		testing.expect_value(t, err, physics.Error.None)
		at := [3]f32{f32(i) * 0.3, 0, f32(height_over_ground(&y.d, 0.5))} * METRE
		testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {at, 1}, METRE, 0.5), physics.Error.None)
		fell := false
		for _ in 0 ..< 1500 {
			f := feel(&y.m, &y.w, &y.d, METRE)
			fell |= go(t, &y, {move = {1, 0}, look = {clamp(-f.at.y - 3 * f.forward.y, -1, 1), 0}}, 1).fell
			if fell do break
		}
		f := feel(&y.m, &y.w, &y.d, METRE)
		testing.expectf(t, !fell && f.at.x > 36 && abs(f.at.y) < 2, "grip %.2f: fell %v, at %.1f", grip, fell, f.at)
		if !fell && grip > 0.3 do halt(t, &y)        // see QUIET
	}
}

// Without any air in the tank it walks as well: the legs' motors and springs do it. A jump needs the air.
@(test)
empty_tank_walks_but_does_not_jump :: proc(t: ^testing.T) {
	high: [2]f64          // metres the lower foot gets off the ground
	for full, i in ([2]bool{true, false}) {
		y: Yard
		yard(t, &y, 0.2)
		defer physics.destroy(&y.w)
		y.d.power.compressor = 0
		if !full do y.m.power.tank = OUTSIDE * y.d.power.tank
		seen: Seen
		hold(t, &y, 60, &seen)
		f := feel(&y.m, &y.w, &y.d, METRE)
		ground := min(f.ankles[0].z, f.ankles[1].z)
		for step in 0 ..< 90 {
			poses := stand(&y.m, &y.w, &y.d, METRE)
			// All there is for half a second: valves open and the leg motors up.
			if step < 30 do for &pose in poses {
				pose.order = {fill = 1}
				pose.free += {.Slide}
				pose.torque[.Slide] = y.d.joints[.Slide].motor.torque
			}
			before(&y.m, &y.w, &y.d, &poses, DT, METRE)
			physics.step(&y.w, DT)
			after(&y.m, &y.w, &y.d, DT, METRE)
			f = feel(&y.m, &y.w, &y.d, METRE)
			high[i] = max(high[i], min(f.ankles[0].z, f.ankles[1].z) - ground)
		}
	}
	log.infof("feet %.2f m off the ground with a full tank, %.2f with an empty one", high[0], high[1])
	testing.expect(t, high[0] > 0.3 && high[1] < 0.1)

	y: Yard
	yard(t, &y, 0.5)
	defer physics.destroy(&y.w)
	y.d.power.compressor = 0
	y.m.power.tank = OUTSIDE * y.d.power.tank
	start := go(t, &y, {move = {1, 0}}, 600)
	r := go(t, &y, {move = {1, 0}}, 600)
	testing.expect(t, !start.fell && !r.fell && r.speed > 1.8, "without air it doesn't walk")
}

// Saved in the middle of a step, turning, and loaded: both walk on the same to the bit.
@(test)
walks_on_the_same_after_loading :: proc(t: ^testing.T) {
	WISH :: Wish{move = {0.7, 0.2}, look = {0.5, 0}}
	a, b: Yard
	yard(t, &a, 0.5)
	defer physics.destroy(&a.w)
	yard(t, &b, 0.3)
	defer physics.destroy(&b.w)
	go(t, &a, WISH, 400)
	testing.expect(t, a.m.gait.walks && a.m.gait.off)
	saved, _ := physics.save(&a.w)
	defer delete(saved)
	_, err := physics.load(&b.w, saved)
	testing.expect_value(t, err, physics.Error.None)
	b.m = a.m
	go(t, &a, WISH, 400)
	go(t, &b, WISH, 400)
	halt(t, &a)
	halt(t, &b)
	one, _ := physics.save(&a.w)
	defer delete(one)
	two, _ := physics.save(&b.w)
	defer delete(two)
	testing.expect(t, slice.equal(one, two) && a.m == b.m)
	log.infof("checksum %x", hash.crc64_xz(one))
}

// Without weight, each foot goes to the point it is sent to, also with the leg turned.
@(test)
feet_go_where_they_are_sent :: proc(t: ^testing.T) {
	for turn in ([]f64{0, 0.4, -0.4}) do for to in ([][3]f64{{0, 0.35, 0}, {0.6, 0.35, 0.1}, {-0.5, 0.2, 0.2}, {0.4, 0.6, 0.15}}) {
		y: Yard
		yard(t, &y, 0.4, 5)
		defer physics.destroy(&y.w)
		physics.set_gravity(&y.w, 0)
		wish, is: [LEGS][3]f64
		for _ in 0 ..< 90 {
			f := feel(&y.m, &y.w, &y.d, METRE)
			poses: [LEGS]Pose
			for &pose, leg in poses {
				side := f64(1) if leg == 0 else -1
				wish[leg] = f.middle + f.axes[0] * to.x + f.axes[1] * (to.y * side) + f.axes[2] * (to.z - 1.5)
				is[leg] = f.ankles[leg]
				pose = {at = reaching(&y.d, &f, leg, wish[leg], turn), speed = 6, lift = true, order = {empty = 1}}
			}
			before(&y.m, &y.w, &y.d, &poses, DT, METRE)
			physics.step(&y.w, DT)
			after(&y.m, &y.w, &y.d, DT, METRE)
		}
		for leg in 0 ..< LEGS {
			testing.expectf(t, linalg.length(wish[leg] - is[leg]) < 0.02, "leg %d turned %.1f sent to %v: %v off", leg, turn, to, is[leg] - wish[leg])
		}
	}
}

// Measure the furthest point after release. Sliding back into position at
// the end must not hide a long stop. Try several phases of the stride.
@(test)
brakes_on_the_strip :: proc(t: ^testing.T) {
	for grip in ([3]f32{0.8, 0.5, 0.25}) {
		y: Yard
		yard(t, &y, 0.5, grip = grip)
		defer physics.destroy(&y.w)
		ahead := Wish{move = {1, 0}}
		start := go(t, &y, ahead, 600)
		testing.expect(t, !start.fell && start.last > 1.8)
		for phase in 0 ..< 4 {
			if phase > 0 do go(t, &y, ahead, 9)
			bytes, err := physics.save(&y.w)
			testing.expect_value(t, err, physics.Error.None)
			defer delete(bytes)
			m := y.m
			from := feel(&y.m, &y.w, &y.d, METRE).at
			far := 0.0
			quiet := 0
			for _ in 0 ..< 20 * 60 {
				if go(t, &y, {}, 1).fell do break
				f := feel(&y.m, &y.w, &y.d, METRE)
				far = max(far, linalg.length(f.at.xy - from.xy))
				quiet = quiet + 1 if !y.m.gait.walks && linalg.length(f.speed) < 0.1 && f.axes[2].z > 0.9962 else 0
				if quiet >= 60 do break
			}
			testing.expectf(t, quiet == 60 && far <= (2.5 if grip == 0.8 else 5.0), "grip %.2f release %d: %.3f m, quiet for %d ticks", grip, phase, far, quiet)
			y.m = m
			_, bad := physics.load(&y.w, bytes)
			testing.expect_value(t, bad, physics.Error.None)
		}
	}
}

// The ramp starts six metres into the run. The cross slope starts
// immediately, so the two legs must first settle at different heights.
@(test)
walks_on_grades :: proc(t: ^testing.T) {
	for direction in ([3]int{1, -1, 0}) {
		cross := direction == 0
		y := Yard{d = HARE}
		testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&y.w)
		slope := f32(0.176326980708465)
		points: [6][3]f32
		for &p, i in points {
			xs := [3]f32{-5, 6, 18}
			x := xs[i/2]
			side := f32(i%2)*10 - 5
			p = {x, side, slope * (side if cross else f32(direction) * max(0, x-6))} * METRE
		}
		faces := [4][3]u32{{0,2,3}, {0,3,1}, {2,4,5}, {2,5,3}}
		testing.expect_value(t, physics.add_mesh(&y.w, 1, points[:], faces[:]), physics.Error.None)
		floor := [1]physics.Shape{{solid = physics.Mesh{1}, place = physics.HERE, friction = 0.8}}
		_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = floor[:]})
		testing.expect_value(t, err, physics.Error.None)
		z := f32(height_over_ground(&y.d, 0.5))
		if cross do z += slope/2
		testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {{0, 0, z * METRE}, 1}, METRE, 0.5), physics.Error.None)
		f := feel(&y.m, &y.w, &y.d, METRE)
		for _ in 0 ..< 960 {
			r := go(t, &y, {move = {1, 0}, look = {clamp(-f.at.y - 3*f.forward.y, -1, 1), 0}}, 1)
			f = feel(&y.m, &y.w, &y.d, METRE)
			if r.tilt > 12 || f.at.x >= 12 do break
		}
		testing.expectf(t, f.at.x >= 12 && abs(f.at.y) < 2 && f.axes[2].z > 0.9, "grade direction %v at %v", direction, f.at)
	}
}

// Each step uphill takes some travel from the spring. Only over a long
// way does a leg that gets no air back become too short to walk on.
@(test)
climbs_a_long_grade :: proc(t: ^testing.T) {
	FAR :: 60
	for slope in ([3]f32{0.0524077792830412, 0.0699268119435104, 0.0874886635259240}) { // 3, 4 and 5 degrees
		y := Yard{d = HARE}
		testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&y.w)
		points: [4][3]f32
		for &p, i in points {
			x := f32(-5) if i < 2 else FAR + 5
			p = {x, f32(i%2)*10 - 5, slope * x} * METRE
		}
		faces := [2][3]u32{{0,2,3}, {0,3,1}}
		testing.expect_value(t, physics.add_mesh(&y.w, 1, points[:], faces[:]), physics.Error.None)
		floor := [1]physics.Shape{{solid = physics.Mesh{1}, place = physics.HERE, friction = 0.8}}
		_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = floor[:]})
		testing.expect_value(t, err, physics.Error.None)
		z := f32(height_over_ground(&y.d, 0.5)) + slope * 0.35
		testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {{0, 0, z * METRE}, 1}, METRE, 0.5), physics.Error.None)
		f := feel(&y.m, &y.w, &y.d, METRE)
		tilt := 0.0
		for _ in 0 ..< 3600 {
			r := go(t, &y, {move = {1, 0}, look = {clamp(-f.at.y - 3*f.forward.y, -1, 1), 0}}, 1)
			f = feel(&y.m, &y.w, &y.d, METRE)
			tilt = max(tilt, r.tilt)
			if r.tilt > 20 || f.at.x >= FAR do break
		}
		bar := pressure_in_tank(&y.m.power, &y.d.power) / 1e5
		log.infof("up %.4f: %.1f m, leans %.1f degrees at most, %.1f bar left", slope, f.at.x, tilt, bar)
		testing.expectf(t, f.at.x >= FAR && abs(f.at.y) < 2, "a grade of %v ends at %v", slope, f.at)
	}
}

// A lift continues moving while a foot is in the air. Re-read it on
// reversal. Both pads must end up on one side of the lip.
@(test)
landing_on_a_lift :: proc(t: ^testing.T) {
	y := Yard{d = HARE}
	y.m.first = 100
	testing.expect_value(t, physics.init(&y.w, {metre = METRE}), physics.Error.None)
	defer physics.destroy(&y.w)
	block := [1]physics.Shape{{solid = physics.Box{{METRE, METRE, METRE}}, place = physics.HERE, density = 1}}
	_, err := physics.create(&y.w, {number = 1, kind = .Free, place = {{-METRE, 0, -METRE}, 1}, shapes = block[:]})
	testing.expect_value(t, err, physics.Error.None)
	lift, e := physics.create(&y.w, {number = 2, kind = .Driven, place = {{METRE, 0, -0.9 * METRE}, 1}, speed = {0, 0, 0.1 * METRE}, shapes = block[:]})
	testing.expect_value(t, e, physics.Error.None)
	foot := [3]f64{-0.6, 0, 0.12}
	target := [3]f64{0.15, 0, 0.12}
	testing.expect(t, step_around_edge(&y.m, &y.w, &y.d, &target, foot, {1,0,0}, 0.5, METRE))
	testing.expect(t, target.x > 0.3 && abs(target.z - 0.27) < 1e-5)
	testing.expect_value(t, physics.set_motion(&y.w, lift, {0,0,-0.1 * METRE}, {}), physics.Error.None)
	testing.expect(t, step_around_edge(&y.m, &y.w, &y.d, &target, foot, {1,0,0}, 0.5, METRE))
	testing.expect(t, abs(target.z - 0.17) < 1e-5)
	_, _, found := surface_under(&y.m, &y.w, {3,0,0}, 0, METRE)
	testing.expect(t, !found)
}

@(test)
clears_a_riser :: proc(t: ^testing.T) {
	cross_step(t, 0.15)
	cross_step(t, -0.15)
}

cross_step :: proc(t: ^testing.T, height: f32) {
	y := Yard{d = HARE}
	testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
	defer physics.destroy(&y.w)
	points: [8][3]f32
	xs := [4]f32{-5, 6, 6, 18}
	for &p, i in points do p = {xs[i/2], f32(i%2)*10 - 5, height if i >= 4 else 0} * METRE
	faces := [6][3]u32{{0,2,3}, {0,3,1}, {2,4,5}, {2,5,3}, {4,6,7}, {4,7,5}}
	testing.expect_value(t, physics.add_mesh(&y.w, 1, points[:], faces[:]), physics.Error.None)
	floor := [1]physics.Shape{{solid = physics.Mesh{1}, place = physics.HERE, friction = 0.8}}
	_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = floor[:]})
	testing.expect_value(t, err, physics.Error.None)
	z := f32(height_over_ground(&y.d, 0.5))
	testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {{0, 0, z * METRE}, 1}, METRE, 0.5), physics.Error.None)
	for _ in 0 ..< 960 {
		f := feel(&y.m, &y.w, &y.d, METRE)
		if f.at.x >= 12 do return
		r := go(t, &y, {move = {1, 0}, look = {clamp(-f.at.y - 3*f.forward.y, -1, 1), 0}}, 1)
		if r.tilt > 12 do break
	}
	testing.expectf(t, false, "did not clear the %.2f m step upright", height)
}

// At these two phases the braking stride flattens the spring's bounce.
// The foot used to swing back up instead of finishing its landing.
@(test)
finishes_the_braking_stride :: proc(t: ^testing.T) {
	for ticks in ([2]int{462, 490}) {
		y := Yard{d = HARE}
		testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&y.w)
		ground := [?]physics.Shape{{solid = physics.Box{{8192, 8192, 32}}, place = {at = {0, 0, -32}, turn = 1}, friction = 0.8}}
		_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = ground[:]})
		testing.expect_value(t, err, physics.Error.None)
		at := [3]f32{0, 0, f32(height_over_ground(&y.d, 0.5)) * METRE}
		testing.expect_value(t, build(&y.m, &y.w, &y.d, 100, {at, 1}, METRE, 0.5), physics.Error.None)
		start := go(t, &y, {move = {1, 0}}, ticks)
		testing.expectf(t, !start.fell && y.m.gait.speed.x == 2, "release at %d: %v", ticks, start)
		stop := halt(t, &y)
		testing.expectf(t, stop.far.x < 2.5, "release at %d: %v", ticks, stop)
	}
}

// Measure the vertical face independently of the slopes either side.
// The same pair of sloping planes without a lip must not count as a step.
@(test)
measures_the_riser :: proc(t: ^testing.T) {
	for tilt in ([3][2]f32{{0.052408, 0}, {0, -0.052408}, {0.052408, -0.052408}}) {
		for height in ([3]f32{-0.15, 0, 0.15}) {
			y := Yard{d = HARE}
			y.m.first = 100
			testing.expect_value(t, physics.init(&y.w, {metre = METRE}), physics.Error.None)
			defer physics.destroy(&y.w)
			points: [8][3]f32
			xs := [4]f32{-5, 0, 0, 5}
			for &p, i in points {
				x := xs[i/2]
				p = {x, f32(i%2)*10 - 5, x * tilt[i/4] + (height if i >= 4 else 0)} * METRE
			}
			faces := [4][3]u32{{0,2,3}, {0,3,1}, {4,6,7}, {4,7,5}}
			testing.expect_value(t, physics.add_mesh(&y.w, 1, points[:], faces[:]), physics.Error.None)
			floor := [1]physics.Shape{{solid = physics.Mesh{1}, place = physics.HERE, friction = 0.8}}
			_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = floor[:]})
			testing.expect_value(t, err, physics.Error.None)
			from, to := [3]f64{-3,0,0}, [3]f64{1,0,0}
			low, base, a := surface_under(&y.m, &y.w, from, 0, METRE)
			high, top, b := surface_under(&y.m, &y.w, to, 0, METRE)
			testing.expect(t, a && b && tread(&y.d, low) && tread(&y.d, high))
			delta := step_height(&y.m, &y.w, from, to, low, high, base, top, METRE)
			testing.expectf(t, abs(delta - f64(height)) < 0.02, "tilt %v, height %v, measured %v", tilt, height, delta)
			target := [3]f64{0.17,0,0.12}
			up := step_around_edge(&y.m, &y.w, &y.d, &target, {-0.65,0,0.12}, {1,0,0}, 0, METRE)
			testing.expect(t, up == (height > 0))
			if up do testing.expect(t, target.x > 0.33)
		}
	}
}

// Let go at different phases on the 2° descent. These braking strides
// used to end in a fall even after the requested speed had reached zero.
@(test)
settles_downhill :: proc(t: ^testing.T) {
	for release in ([3]int{690, 696, 737}) {
		y := Yard{d = HARE}
		testing.expect_value(t, physics.init(&y.w, {gravity = {0, 0, -9.8 * METRE}, metre = METRE}), physics.Error.None)
		defer physics.destroy(&y.w)
		slope := f32(0.03492076949174773) // tan(2°)
		points: [8][3]f32
		xs := [4]f32{-5, 6, 18, 30}
		for &p, i in points do p = {xs[i/2], f32(i%2)*10 - 5, -slope * max(0, xs[i/2] - 6)} * METRE
		faces := [6][3]u32{{0,2,3}, {0,3,1}, {2,4,5}, {2,5,3}, {4,6,7}, {4,7,5}}
		testing.expect_value(t, physics.add_mesh(&y.w, 1, points[:], faces[:]), physics.Error.None)
		floor := [1]physics.Shape{{solid = physics.Mesh{1}, place = physics.HERE, friction = 0.8}}
		_, err := physics.create(&y.w, {number = 1, kind = .Fixed, place = physics.HERE, shapes = floor[:]})
		testing.expect_value(t, err, physics.Error.None)
		at := [3]f32{0, 0, f32(height_over_ground(&y.d, 0.5)) * METRE}
		testing.expect_value(t, build(&y.m, &y.w, &y.d, 1<<61, {at, 1}, METRE, 0.5), physics.Error.None)
		// halt measures height above zero. Here the ground drops under the chassis.
		quiet := 0
		peak := 0.0
		f := feel(&y.m, &y.w, &y.d, METRE)
		for tick in 0 ..< release + 1200 {
			wish: Wish
			if tick < release do wish = {move = {1, 0}, look = {clamp(-f.at.y - 3*f.forward.y, -1, 1), 0}}
			go(t, &y, wish, 1)
			f = feel(&y.m, &y.w, &y.d, METRE)
			height, tilt := chassis(&y)
			for ankle in f.ankles do testing.expect(t, ankle.x > -2 && ankle.x < 27 && abs(ankle.y) < 2)
			peak = max(peak, tilt)
			if height + f64(slope) * max(0, f.middle.x - 6) < 1.2 || tilt > 45 do break
			if tick < release do continue
			quiet = quiet + 1 if !y.m.gait.walks && linalg.length(f.speed) < 0.1 && tilt < 5 else 0
			if quiet == 60 do break
		}
		testing.expectf(t, quiet == 60 && peak < 12, "release at %d: %d quiet ticks, peak tilt %.2f", release, quiet, peak)
	}
}

// Two phases of the stride that lost the next landing after speeding up
// from half stick. Keep steering through the first second of acceleration.
@(test)
changes_walking_speed :: proc(t: ^testing.T) {
	for ticks, i in ([2]int{713, 768}) {
		y: Yard
		yard(t, &y, 0.5, 0, 0.8)
		defer physics.destroy(&y.w)
		first := stored(&y.m.power, &y.d.power)
		full := Wish{move = {1, 0}}
		wish := full
		if i == 0 do wish.look.x = 1
		testing.expect(t, !go(t, &y, full, ticks).fell)
		testing.expect(t, !go(t, &y, wish, 60).fell)
		wish.move.x = 0.5
		slow := go(t, &y, wish, 120)
		testing.expect(t, !slow.fell && slow.last < 1.7)
		wish.move.x = 1
		testing.expect(t, !go(t, &y, wish, 60).fell)
		back := go(t, &y, full, 180)
		testing.expectf(t, !back.fell && back.last > 1.8, "after %d ticks: %v", ticks, back)
		testing.expect(t, missing(&y.m.power, &y.d.power, first) < 1e-9)
	}
}
