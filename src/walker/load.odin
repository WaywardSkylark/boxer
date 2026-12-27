// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Pressures include atmosphere. All times in seconds.
Load_Def :: struct {
	catch_force:                 f64, // N per leg
	min_pressure:                f64, // Pa needed for the cylinder to help the motors
	compression:                 f64, // m of spring travel to aim for
	valve:                       f64, // fraction open
	draw:                        f64, // m of rod return allowed before the squat
	squat:                       f64, // extra seconds of squat when both legs assist
	kick:                        f64, // extra force in N per standing leg
	lean:                        f64, // metres of weight transfer in a loaded jump
	catch_at, fill_at, stop_at:  f64, // close catch, start filling, stop filling since press
	push, landing:               f64, // successive durations after release
	push_damping:                f64, // share of slider damping during push, zero opens the bypass
	tuck_speed:                  f64, // minimum upward speed in m/s
	tuck_at, tuck_to:            f64, // retract above this length, target length in m
	forward, dry_scale:          f64, // forward lean in m and its fraction without air
	brake:                       f64, // slider damping on landing in N per m/s
}

// Only the controller's memory. The actual charge is the work in the springs.
Charge :: struct {
	held:     f64, // seconds since the press
	recovery: f64, // time left for takeoff and landing
	ahead:    f64, // forward stick at release
	dry:      bool,
	supply:   [LEGS]f64, // trigger position at the last loaded tick
	rest:     [LEGS]f64, // rod positions before a pull or squat
	active:   [LEGS]bool,
	spent:    [LEGS]bool, // a pull used to jump must be released before a standing kick
}

loading :: proc(m: ^Machine, w: ^physics.World, d: ^Design, wish: Wish, dt: f64, metre: f32, f: ^Feel, poses: ^[LEGS]Pose) -> bool {
	c, l := &m.charge, &d.load
	if l.catch_force <= 0 do return false
	for v, i in wish.side do if v <= 0 do c.spent[i] = false
	if wish.load <= 0 && c.held > 0 {
		c^ = {
			recovery = l.push + l.landing, ahead = clamp(wish.move.x, 0, 1),
			supply = c.supply, spent = {wish.side.x > 0, wish.side.y > 0},
		}
	}
	if c.recovery > 0 {
		c.recovery -= dt
		poses^ = stand(m, w, d, metre)
		for &pose, i in poses {
			// Normally the rod stays locked and exhausts as the spring extends.
			pose.order.empty = 1
			if c.recovery > l.landing {
				if c.supply[i] > 0 {
					// Feed the expanding chamber. Let the rod advance only
					// once the air can carry the spring without the lock.
					leg := m.power.legs[i]
					pose.order = {fill = c.supply[i], lock = !can_extend(d, leg)}
				}
				pose.pushing = true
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
	if wish.load <= 0 do return standing_air(m, w, d, wish, metre, f, poses)
	if c.held == 0 {
		if m.gait.walks || !m.record.stands[0] || !m.record.stands[1] do return false
		for i in 0 ..< LEGS do if !touches(m, w, i, metre) do return false
		// Let a standing puff settle before pulling the rods in for a jump.
		if c.active != {} do return standing_air(m, w, d, {}, metre, f, poses)
		for leg, i in m.power.legs do c.rest[i] = leg.rod
		c.dry = pressure_in_tank(&m.power, &d.power) < l.min_pressure
	}
	c.held += dt
	side := wish.side
	for &a in side do a = clamp(a, 0, 1)
	if c.dry do side = {}
	// With both triggers the two motors have time to squat further.
	// Wait for the catches before shifting weight, or one slider takes
	// the other leg's load and shortens its spring travel.
	c.supply = side
	both := min(side.x, side.y)
	close := l.catch_at + both * l.squat
	// Ease small differences so a slight mismatch between triggers
	// barely shifts the load. Use the full lever above half travel.
	bias := side.y - side.x
	over := bias * min(1, 2 * abs(bias)) * l.lean if c.held >= close else 0.0
	poses^ = stand(m, w, d, metre, over)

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
		pose.order = {lock = true, catch = leg.caught || c.held >= close}
		if c.held < l.fill_at && both > 0 {
			// The weight can now shorten both rods. Keep travel in
			// reserve for the air to do work at takeoff.
			pose.order.lock = false
			// Ease through the middle of the trigger travel. Full
			// retraction only at the end of both triggers.
			draw := l.draw * both * (1 - both * (1 - both))
			pose.order.stop = max(0, c.rest[i] - draw)
		}
		if !pose.order.catch do pose.torque[.Slide] -= d.joints[.Slide].motor.torque
		pose.torque[.Ankle] = press * max(0, m.record.load[i])
		extra := side[i]
		travel := l.compression + (d.power.travel - l.compression) * extra
		filling := c.held < l.stop_at || extra > 0 && leg.rod < d.power.stroke
		if !c.dry && c.held >= l.fill_at && filling && leg.rod - leg.length < travel {
			pose.order.fill = l.valve + (1 - l.valve) * extra
			// Do not unlock until the air can hold the rod where it is.
			if pose.order.catch && can_extend(d, leg) do pose.order.lock = false
		}
	}
	return true
}

can_extend :: proc(d: ^Design, leg: Leg) -> bool {
	return rod_at(&d.power, Leg{air = leg.air}, leg.length) >= leg.rod
}

// Supply only the pressure needed to carry half the machine and the
// requested extra force. The rod can follow the rising pressure, but
// cannot retreat behind its starting point when the lever comes back.
standing_air :: proc(m: ^Machine, w: ^physics.World, d: ^Design, wish: Wish, metre: f32, f: ^Feel, poses: ^[LEGS]Pose) -> bool {
	c, l := &m.charge, &d.load
	side := wish.side
	for &a in side do a = clamp(a, 0, 1)
	for spent, i in c.spent do if spent do side[i] = 0
	if side == {} && c.active == {} do return false
	if m.gait.walks || wish.move != {} || wish.look.x != 0 {
		c.active = {}
		return false
	}
	if pressure_in_tank(&m.power, &d.power) < l.min_pressure || l.kick <= 0 {
		// Don't start another pulse when the compressor crosses the threshold.
		for v, i in side do if v > 0 do c.spent[i] = true
		if c.active == {} do return false
		side = {}
	}
	poses^ = stand(m, w, d, metre)
	for &pose, i in poses {
		leg := m.power.legs[i]
		if side[i] > 0 {
			if !c.active[i] {
				c.rest[i] = leg.rod
				c.active[i] = true
			}
			pose.order.ceiling = OUTSIDE + (f.mass * GRAVITY / LEGS + side[i] * l.kick) / d.power.piston
			pose.order.fill = 1
		} else if c.active[i] {
			pose.order.empty = 1
			if leg.rod <= c.rest[i] {
				c.active[i] = false
				continue
			}
		} else do continue
		pose.order.lock = false
		pose.order.stop = c.rest[i]
	}
	return true
}
