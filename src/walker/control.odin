// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

GRAVITY :: 9.8
CARRIES :: 300                         // newton on a leg that stands on something

// How the whole machine moves, in metres. Forward and left lie level.
Feel :: struct {
	at, speed:          [3]f64,        // of the centre of all mass
	settles:            [3]f64,        // the speed it will have when nothing turns any more: a leg that swings forward brakes it at the end
	spins:              [3]f64,        // of all parts around the centre, kg m²/s
	mass:               f64,
	forward, left:      [3]f64,        // the chassis' own
	pitch, pitching:    f64,           // of the chassis, nose down is above 0; radians, and radians a second
	roll, rolling:      f64,           // the same, left side up is above 0
	turning:            f64,           // to the left, radians a second
	middle:             [3]f64,        // of the chassis, between the hips' forward axes
	axes:               [3][3]f64,     // its own forward, left and up
	ankles:             [LEGS][3]f64,
}

feel :: proc(m: ^Machine, w: ^physics.World, d: ^Design, metre: f32) -> (f: Feel) {
	for i in 0 ..< bodies(m) {
		body, _ := physics.find(w, m.first + u64(i))
		mass, centre, _ := physics.mass_of(w, body)
		speed, spin, _ := physics.motion_of(w, body)
		f.mass += f64(mass)
		f.at += in_metres(centre, metre) * f64(mass)
		f.speed += in_metres(speed, metre) * f64(mass)
		if i > 0 do continue
		place, _ := physics.place_of(w, body)
		f.middle = in_metres(place.at, metre)
		for &axis, k in f.axes {
			own: [3]f32
			own[k] = 1
			axis = in_metres(linalg.quaternion128_mul_vector3(place.turn, own), 1)
		}
		nose := f.axes[0]
		level := math.sqrt(nose.x * nose.x + nose.y * nose.y)
		f.forward = {nose.x, nose.y, 0} / max(level, 1e-6)
		f.left = {-f.forward.y, f.forward.x, 0}
		f.pitch = math.atan2(-nose.z, level)
		f.pitching = linalg.dot(in_metres(spin, 1), f.left)
		f.roll = f.axes[1].z
		f.turning = f64(spin.z)
		f.rolling = linalg.dot(in_metres(spin, 1), f.forward)
	}
	f.at /= f.mass
	f.speed /= f.mass
	for &ankle, leg in f.ankles {
		body, _ := physics.find(w, body_number(m, leg, .Foot))
		place, _ := physics.place_of(w, body)
		from := [3]f64{0, 0, -d.ankle} - d.parts[.Foot].middle
		ankle = in_metres(place.at + linalg.quaternion128_mul_vector3(place.turn, vector(from, metre)), metre)
	}
	// All that turns, around the centre: the parts going around it, and each around itself.
	for i in 0 ..< bodies(m) {
		body, _ := physics.find(w, m.first + u64(i))
		mass, centre, _ := physics.mass_of(w, body)
		speed, spin, _ := physics.motion_of(w, body)
		place, _ := physics.place_of(w, body)
		f.spins += linalg.cross(in_metres(centre, metre) - f.at, in_metres(speed, metre) - f.speed) * f64(mass)
		heavy := d.chassis[0] if i == 0 else d.parts[part_of(m, i)]
		h := heavy.half * heavy.half
		around := [3]f64{h.y + h.z, h.x + h.z, h.x + h.y} * (f64(mass) / 3)      // of a box. The rider is counted into the frame
		for k in 0 ..< 3 {
			own: [3]f32
			own[k] = 1
			axis := in_metres(linalg.quaternion128_mul_vector3(place.turn, own), 1)
			f.spins += axis * (around[k] * linalg.dot(in_metres(spin, 1), axis))
		}
	}
	high := f.mass * max(f.at.z - min(f.ankles[0].z, f.ankles[1].z), 0.5)
	f.settles = f.speed + [3]f64{f.spins.y, -f.spins.x, 0} / high
	return
}

// Stands on both feet. The hips keep the chassis level, the ankles move the weight along the feet. Nothing else holds it up:
// pushed further than the feet are long, it falls. `over` is how far to the left of the middle the weight should be, in metres.
stand :: proc(m: ^Machine, w: ^physics.World, d: ^Design, metre: f32, over: f64 = 0) -> (poses: [LEGS]Pose) {
	LEVEL, STEADY :: 5000, 1000           // for each hip: newton metres for each radian, and for each radian a second
	BACK :: 1.0                           // how much further than needed the weight goes, to come back
	ASIDE :: 1.0                          // radians for each metre the weight is off the middle
	SOON :: 0.2                           // seconds
	UPRIGHT, UPRIGHT_SLOW :: 30000, 6000  // for each leg: newton for each radian, and for each radian a second
	f := feel(m, w, d, metre)
	ankles := (f.ankles[0] + f.ankles[1]) / 2
	foot := d.parts[.Foot]
	// Where the machine would come to rest if it stood on that point, from the ankles. The feet have to press beyond it.
	high := max(f.at.z - ankles.z, 0.5)
	going := linalg.dot(f.at - ankles, f.forward) + linalg.dot(f.speed, f.forward) * math.sqrt(high / GRAVITY)
	reach := foot.half.x if d.flat else foot.half.x - foot.half.z
	press := clamp(going + BACK * (going - foot.middle.x), foot.middle.x - reach, foot.middle.x + reach)
	// The feet roll sideways, so there the legs lean against it.
	aside := linalg.dot(f.at - ankles, f.left) + linalg.dot(f.speed, f.left) * math.sqrt(high / GRAVITY)
	// In the air: the feet level and where the weight will be when they touch.
	ahead := linalg.dot(f.speed, f.forward) * SOON
	// The feet are rarely just as far apart as the hips, or straight. Both legs go the same way from where they are: each sent
	// to the angle itself, one hip would push against the other until the feet slip.
	is: [LEGS][Joint]f64
	mean: [Joint]f64
	for joint in ([2]Joint{.Sideways, .Turn}) {
		for i in 0 ..< LEGS do is[i][joint] = f64((physics.state_of(w, joint_number(m, i, joint)) or_else {}).position)
		mean[joint] = (is[0][joint] + is[1][joint]) / 2
	}
	for &pose, i in poses {
		leg := m.power.legs[i]
		load := d.power.spring * (leg.rod - leg.length)
		if .Knee in m.has do load, _ = on_foot(m, w, i, metre)
		pose.at[.Sideways] = is[i][.Sideways] - mean[.Sideways] + clamp(ASIDE * (aside - over) - over / high, -0.3, 0.3)
		pose.at[.Turn] = is[i][.Turn] - mean[.Turn]
		pose.speed = 3
		pose.order.lock = true
		if load < CARRIES {
			lean := ahead / (d.ankle + leg.length)
			pose.at[.Forward] = -lean - f.pitch
			pose.at[.Ankle] = lean
			pose.at[.Sideways], pose.at[.Turn] = 0, 0
			if .Knee in m.has do bend(d, d.stands, f.pitch, &pose.at)
			continue
		}
		pose.free = {.Forward, .Ankle, .Slide}
		pose.torque[.Forward] = LEVEL * f.pitch + STEADY * f.pitching
		// The rods may have locked at different lengths: the legs' motors press the springs until it stands upright.
		lift := UPRIGHT * f.roll + UPRIGHT_SLOW * f.rolling
		pose.torque[.Slide] = -lift if i == 0 else lift
		pose.torque[.Ankle] = press * load
		if .Knee in m.has do hold_up(m, w, d, i, f.mass * GRAVITY, pose.torque[.Slide], metre, &pose)
	}
	return
}

@(private = "file")
in_metres :: proc "contextless" (v: [3]f32, metre: f32) -> [3]f64 {return {f64(v.x), f64(v.y), f64(v.z)} / f64(metre)}
