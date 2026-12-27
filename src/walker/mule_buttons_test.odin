// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:log"
import "core:testing"
import "../lib/physics"

@(private = "file")
Ride :: struct {
	yard:         Yard,
	low, up, air: f64,        // of the hips over the lower ankle, metres; metres a second; seconds with no foot on the ground
	turned, tilt: f64,        // radians to the left; degrees
	fell:         bool,
}

@(private = "file")
rides :: proc(t: ^testing.T, r: ^Ride, wish: Wish, steps: int) -> (far: f64) {
	from := feel(&r.yard.m, &r.yard.w, &r.yard.d, METRE).at
	r.low, r.up, r.air, r.turned, r.tilt = 9, 0, 0, 0, 0
	for _ in 0 ..< steps {
		if r.fell do return
		poses := steer(&r.yard.m, &r.yard.w, &r.yard.d, wish, DT, METRE)
		testing.expect_value(t, before(&r.yard.m, &r.yard.w, &r.yard.d, &poses, DT, METRE), physics.Error.None)
		testing.expect_value(t, physics.step(&r.yard.w, DT), physics.Error.None)
		after(&r.yard.m, &r.yard.w, &r.yard.d, DT, METRE)
		f := feel(&r.yard.m, &r.yard.w, &r.yard.d, METRE)
		_, tilt := chassis(&r.yard)
		high := f.middle.z - min(f.ankles[0].z, f.ankles[1].z)
		load: f64
		for leg in 0 ..< LEGS {
			on, _ := on_foot(&r.yard.m, &r.yard.w, leg, METRE)
			load += on
		}
		r.low, r.up, r.tilt = min(r.low, high), max(r.up, f.speed.z), max(r.tilt, tilt)
		r.turned += f.turning * DT
		if load == 0 do r.air += DT
		r.fell = high < 0.5 || tilt > 45
	}
	return feel(&r.yard.m, &r.yard.w, &r.yard.d, METRE).at.x - from.x
}

// Every button does something, standing and walking, empty and with cargo, whenever in a step it comes.
@(test)
mule_answers_its_buttons :: proc(t: ^testing.T) {
	AHEAD :: Wish{move = {1, 0}}
	walked, hurried: f64
	for cargo in ([]f64{0, 200}) do for start in 0 ..< 4 {
		d := MULE
		d.chassis[0].mass += cargo
		r: Ride
		bent_yard(t, &r.yard, d)
		defer physics.destroy(&r.yard.w)

		rides(t, &r, {}, 60)
		rides(t, &r, {load = 1}, 60 + 8 * start)
		low := r.low
		rides(t, &r, {}, 150)
		up, air := r.up, r.air
		testing.expectf(t, !r.fell && low < 0.96 && up > 1.2 && air > 0.2, "leap, %v kg, start %d: fell %v, %.2f m, %.2f m/s, %.2f s", cargo, start, r.fell, low, up, air)

		rides(t, &r, AHEAD, 333 + 8 * start)
		plain := rides(t, &r, AHEAD, 180)
		both := rides(t, &r, {move = {1, 0}, side = {1, 1}}, 240)
		// A foot that slid makes it careful for a while, so not each ride is faster.
		testing.expectf(t, !r.fell, "triggers, %v kg, start %d: it fell", cargo, start)
		walked, hurried = walked + plain / 3, hurried + both / 4

		rides(t, &r, {move = {1, 0}, load = 1}, 90)
		crouched := r.low
		rides(t, &r, AHEAD, 180)
		testing.expectf(t, !r.fell && crouched < 0.86 && r.up > 0.45 && r.air > 0.03, "leap out of the walk, %v kg, start %d: fell %v, %.2f m, %.2f m/s, %.2f s", cargo, start, r.fell, crouched, r.up, r.air)
		off, flew := r.up, r.air

		rides(t, &r, {move = {1, 0}, side = {1, 0}}, 180)
		right := r.turned
		rides(t, &r, {move = {1, 0}, side = {0, 1}}, 300)
		left := r.turned
		testing.expectf(t, !r.fell && right < -0.2 && left > 0.2, "one trigger, %v kg, start %d: fell %v, turned %.2f and %.2f", cargo, start, r.fell, right, left)
		// Slowing down takes 3.3 seconds, then come the last steps.
		rides(t, &r, {}, 480)
		testing.expectf(t, !r.fell && !r.yard.m.gait.walks, "stops, %v kg, start %d: fell %v", cargo, start, r.fell)
		log.infof("%v kg, start %d: leap %.2f m/s, %.2f s in the air; %.2f m/s, both triggers %.2f; out of the walk %.2f m/s, %.2f s; turned %.2f and %.2f", cargo, start, up, air, plain / 3, both / 4, off, flew, right, left)
	}
	testing.expectf(t, hurried > 1.05 * walked, "both triggers: %.2f instead of %.2f m/s", hurried / 8, walked / 8)
}

// Whatever the rider holds when the fuel ends, it stands before the engine dies. Dead, it stays up, and with fuel it walks again.
@(test)
mule_stands_when_the_tank_is_empty :: proc(t: ^testing.T) {
	Case :: struct {starts, held: Wish, cargo: f64}
	ahead := Wish{move = {1, 0}}
	for way, k in ([?]Case{{ahead, {move = {1, 0}, side = 1}, 200}, {ahead, {move = {1, 0}, load = 1}, 200}, {{}, {load = 1}, 0}}) {
		r: Ride
		d := MULE
		d.chassis[0].mass += way.cargo
		bent_yard(t, &r.yard, d)
		defer physics.destroy(&r.yard.w)
		rides(t, &r, {}, 60)
		rides(t, &r, way.starts, 200)
		rides(t, &r, way.held, 60)
		r.yard.m.shaft.fuel = 10 * d.shaft.watts
		rides(t, &r, way.held, 600)
		testing.expectf(t, !r.fell && !r.yard.m.gait.walks && r.yard.m.shaft.fuel > 0, "%d: fell %v, walks %v, %.0f J left", k, r.fell, r.yard.m.gait.walks, r.yard.m.shaft.fuel)
		r.yard.m.shaft.fuel = 0
		rides(t, &r, way.held, 120)
		testing.expectf(t, !r.fell && r.yard.m.shaft.speed < 0.3 * d.shaft.idle, "%d: dead, fell %v, %.0f rad/s", k, r.fell, r.yard.m.shaft.speed)
		r.yard.m.shaft.fuel = d.shaft.fuel
		rides(t, &r, {}, 120)
		rides(t, &r, ahead, 300)
		testing.expectf(t, !r.fell && r.yard.m.gait.walks, "%d: with fuel again, fell %v, walks %v", k, r.fell, r.yard.m.gait.walks)
	}
}

// Crouching at once as it sets off with cargo must not throw it, at whatever moment.
@(test)
mule_sets_off_crouched :: proc(t: ^testing.T) {
	for start in 0 ..< 4 {
		r: Ride
		d := MULE
		d.chassis[0].mass += 200
		bent_yard(t, &r.yard, d)
		defer physics.destroy(&r.yard.w)
		rides(t, &r, {}, 60 + 10 * start)
		rides(t, &r, {move = {1, 0}, load = 1}, 240)
		testing.expectf(t, !r.fell && r.yard.m.gait.walks, "start %d: fell %v, walks %v", start, r.fell, r.yard.m.gait.walks)
	}
}

// Let go, pressed again at once and let go: one leap. Let go as it stops: none is left over for the next walk.
@(test)
mule_leaves_no_leap_over :: proc(t: ^testing.T) {
	r: Ride
	bent_yard(t, &r.yard, MULE)
	defer physics.destroy(&r.yard.w)
	ahead := Wish{move = {1, 0}}
	low := Wish{move = {1, 0}, load = 1}
	rides(t, &r, {}, 60)
	rides(t, &r, ahead, 200)
	rides(t, &r, low, 60)
	rides(t, &r, ahead, 1)
	rides(t, &r, low, 30)
	testing.expectf(t, !r.fell && r.yard.m.hop == {} && r.air == 0, "pressed again: fell %v, %v", r.fell, r.yard.m.hop)
	rides(t, &r, ahead, 200)
	testing.expectf(t, !r.fell && r.air > 0.03, "let go: fell %v, %.2f s in the air", r.fell, r.air)
	rides(t, &r, {}, 200)
	rides(t, &r, {load = 1}, 40)
	rides(t, &r, {}, 480)
	testing.expectf(t, !r.fell && !r.yard.m.gait.walks && r.yard.m.hop == {}, "stopping: fell %v, walks %v, %v", r.fell, r.yard.m.gait.walks, r.yard.m.hop)
	rides(t, &r, ahead, 240)
	testing.expectf(t, !r.fell && r.air == 0, "next walk: fell %v, %.2f s in the air", r.fell, r.air)
	// Too short to have gone low: it only shoves.
	rides(t, &r, low, 15)
	rides(t, &r, ahead, 180)
	testing.expectf(t, !r.fell && r.air == 0, "a tap: fell %v, %.2f s in the air", r.fell, r.air)
}
