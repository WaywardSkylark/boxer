// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Pressures include atmosphere. All times in seconds.
Load_Def :: struct {
	catch_force:                f64, // N per leg
	min_pressure:               f64, // Pa needed for the cylinder to help the motors
	compression:                f64, // m of spring travel to aim for
	valve:                      f64, // fraction open
	catch_at, fill_at, stop_at: f64, // close catch, start filling, stop filling since press
	vent, ease:                 f64, // vent under full grip, then ease off
	push, landing:              f64, // successive durations after release
	tuck_speed:                 f64, // minimum upward speed in m/s
	tuck_at, tuck_to:           f64, // retract above this length, target length in m
	forward, dry_scale:         f64, // forward lean in m and its fraction without air
	brake:                      f64, // slider damping on landing in N per m/s
}

// Only the controller's memory. The actual charge is the work in the springs.
Charge :: struct {
	held:     f64, // seconds since the press
	recovery: f64, // time left for takeoff and landing
	ahead:    f64, // forward stick at release
	dry:      bool,
	bleeding: bool,
	vented:   f64,
}

loading :: proc(m: ^Machine, w: ^physics.World, d: ^Design, wish: Wish, dt: f64, metre: f32, f: ^Feel, poses: ^[LEGS]Pose) -> bool {
	c, l := &m.charge, &d.load
	if c.bleeding {
		poses^ = stand(m, w, d, metre)
		let_down(m, d, dt, poses)
		return true
	}
	if wish.load <= 0 && c.held > 0 {
		c^ = {recovery = l.push + l.landing, ahead = clamp(wish.move.x, 0, 1)}
	}
	if c.recovery > 0 {
		c.recovery -= dt
		poses^ = stand(m, w, d, metre)
		for &pose, i in poses {
			// Keep the rod locked as the spring extends. Let the spent air out.
			pose.order.empty = 1
			if c.recovery > l.landing {
				if m.record.stands[i] && touches(m, w, i, metre) {
					pose.free += {.Slide}
					pose.torque[.Slide] += d.joints[.Slide].motor.torque
					pose.torque[.Ankle] -= d.joints[.Ankle].motor.torque * c.ahead
				}
			} else if f.speed.z > l.tuck_speed && !m.record.stands[i] && m.power.legs[i].length > l.tuck_at {
				// Draw the feet up on the way up. Lock again before touching down.
				pose.lift = true
				pose.at[.Slide] = l.tuck_to
				pose.order.lock = false
			} else if m.record.stands[i] {
				// Brake the sliders through compression and rebound.
				slide := physics.state_of(w, joint_number(m, i, .Slide)) or_else {}
				pose.torque[.Slide] -= f64(slide.speed / metre) * l.brake
			}
		}
		return true
	}
	if wish.load <= 0 || l.catch_force <= 0 do return false
	if c.held == 0 {
		if m.gait.walks || !m.record.stands[0] || !m.record.stands[1] do return false
		for i in 0 ..< LEGS do if !touches(m, w, i, metre) do return false
		c.dry = pressure_in_tank(&m.power, &d.power) < l.min_pressure
	}
	c.held += dt
	poses^ = stand(m, w, d, metre)

	// Shift weight towards the toes for a forward jump. Use the net load at
	// the foot, since the catch takes most of the force of a loaded spring.
	offset := f.at - (f.ankles[0] + f.ankles[1]) / 2
	going := linalg.dot(offset + f.speed * math.sqrt(max(offset.z, 0.5) / GRAVITY), f.forward)
	aim := l.forward * clamp(wish.move.x, 0, 1) * (l.dry_scale if c.dry else 1)
	foot := d.parts[.Foot]
	reach := foot.half.x - foot.half.z
	press := clamp(2 * going - foot.middle.x - aim, foot.middle.x - reach, foot.middle.x + reach)
	for &pose, i in poses {
		leg := m.power.legs[i]
		// Motors squat against the locked rods. The catches then hold
		// the sliders while the rods advance inside them under pressure.
		pose.order = {lock = true, catch = 1 if c.held >= l.catch_at else 0}
		if pose.order.catch == 0 do pose.torque[.Slide] -= d.joints[.Slide].motor.torque
		pose.torque[.Ankle] = press * max(0, m.record.load[i])
		if !c.dry && c.held >= l.fill_at && c.held < l.stop_at && leg.rod - leg.length < l.compression {
			pose.order.fill = l.valve
			// Do not unlock until the air can hold the rod where it is.
			if pose.order.catch > 0 && rod_at(&d.power, Leg{air = leg.air}, leg.length) >= leg.rod do pose.order.lock = false
		}
	}
	return true
}

// A missing rider is different from a rider releasing the button. Keep the
// sliders braked while air and spring pressure fall together. Relock the rods
// at the shorter length before easing off the brakes.
cancel_load :: proc(m: ^Machine) {
	if m.charge.held > 0 do m.charge = {bleeding = true}
}

let_down :: proc(m: ^Machine, d: ^Design, dt: f64, poses: ^[LEGS]Pose) {
	c, l := &m.charge, &d.load
	if !c.bleeding do return
	c.vented += dt
	left := l.vent + l.ease - c.vented
	grip := clamp(left / l.ease, 0, 1) if l.ease > 0 else 0.0
	for &pose in poses {
		pose.order = {empty = 1, lock = c.vented > l.vent, catch = grip}
	}
	if left <= 0 do c^ = {}
}
