// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

GRAVITY :: 9.8

// How the whole machine moves, in metres. Forward and left lie level.
Feel :: struct {
	at, speed:          [3]f64,        // of the centre of all mass
	mass:               f64,
	forward, left:      [3]f64,        // the chassis' own
	pitch, pitching:    f64,           // of the chassis, nose down is above 0; radians, and radians a second
	ankles:             [LEGS][3]f64,
}

feel :: proc(m: ^Machine, w: ^physics.World, d: ^Design, metre: f32) -> (f: Feel) {
	for i in 0 ..< BODIES {
		body, _ := physics.find(w, m.first + u64(i))
		mass, centre, _ := physics.mass_of(w, body)
		speed, spin, _ := physics.motion_of(w, body)
		f.mass += f64(mass)
		f.at += in_metres(centre, metre) * f64(mass)
		f.speed += in_metres(speed, metre) * f64(mass)
		if i > 0 do continue
		place, _ := physics.place_of(w, body)
		nose := in_metres(linalg.quaternion128_mul_vector3(place.turn, [3]f32{1, 0, 0}), 1)
		level := math.sqrt(nose.x * nose.x + nose.y * nose.y)
		f.forward = {nose.x, nose.y, 0} / max(level, 1e-6)
		f.left = {-f.forward.y, f.forward.x, 0}
		f.pitch = math.atan2(-nose.z, level)
		f.pitching = linalg.dot(in_metres(spin, 1), f.left)
	}
	f.at /= f.mass
	f.speed /= f.mass
	for &ankle, leg in f.ankles {
		body, _ := physics.find(w, body_number(m, leg, .Foot))
		place, _ := physics.place_of(w, body)
		from := [3]f64{0, 0, -d.ankle} - d.parts[.Foot].middle
		ankle = in_metres(place.at + linalg.quaternion128_mul_vector3(place.turn, vector(from, metre)), metre)
	}
	return
}

// Stands on both feet. The hips keep the chassis level, the ankles move the weight along the feet. Nothing else holds it up:
// pushed further than the feet are long, it falls.
stand :: proc(m: ^Machine, w: ^physics.World, d: ^Design, metre: f32) -> (poses: [LEGS]Pose) {
	LEVEL, STEADY :: 5000, 1000           // for each hip: newton metres for each radian, and for each radian a second
	BACK :: 1.0                           // how much further than needed the weight goes, to come back
	TOGETHER :: 1000                      // the same for what one leg is ahead of the other
	ASIDE :: 1.0                          // radians for each metre the weight is off the middle
	CARRIES :: 300                        // newton on a leg that stands on something
	SOON :: 0.2                           // seconds
	f := feel(m, w, d, metre)
	ankles := (f.ankles[0] + f.ankles[1]) / 2
	foot := d.parts[.Foot]
	// Where the machine would come to rest if it stood on that point, from the ankles. The feet have to press beyond it.
	high := max(f.at.z - ankles.z, 0.5)
	going := linalg.dot(f.at - ankles, f.forward) + linalg.dot(f.speed, f.forward) * math.sqrt(high / GRAVITY)
	reach := foot.half.x - foot.half.z
	press := clamp(going + BACK * (going - foot.middle.x), foot.middle.x - reach, foot.middle.x + reach)
	// The feet roll sideways, so there the legs lean against it.
	aside := linalg.dot(f.at - ankles, f.left) + linalg.dot(f.speed, f.left) * math.sqrt(high / GRAVITY)
	// In the air: the feet level and where the weight will be when they touch.
	ahead := linalg.dot(f.speed, f.forward) * SOON
	hips: [LEGS]physics.Joint_State
	for &hip, i in hips do hip, _ = physics.state_of(w, joint_number(m, i, .Forward))
	for &pose, i in poses {
		leg := m.power.legs[i]
		load := d.power.spring * (leg.rod - leg.length)
		pose.at[.Sideways] = clamp(ASIDE * aside, -0.3, 0.3)
		pose.speed = 3
		pose.order.lock = true
		if load < CARRIES {
			lean := ahead / (d.ankle + leg.length)
			pose.at[.Forward] = -lean - f.pitch
			pose.at[.Ankle] = lean
			pose.at[.Sideways] = 0
			continue
		}
		pose.free = {.Forward, .Ankle}
		pose.torque[.Forward] = LEVEL * f.pitch + STEADY * f.pitching
		// And both legs side by side: one going forward and the other back turns the chassis, and nothing else would stop that.
		other := hips[1 - i]
		pose.torque[.Forward] -= TOGETHER * f64(hips[i].position - other.position)
		pose.torque[.Ankle] = press * load
	}
	return
}

@(private = "file")
in_metres :: proc "contextless" (v: [3]f32, metre: f32) -> [3]f64 {return {f64(v.x), f64(v.y), f64(v.z)} / f64(metre)}
