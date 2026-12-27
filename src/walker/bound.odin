// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "../lib/physics"

// The rider arms one push. Each pair gives the setting for the button
// alone and for both triggers at the last held tick.
Bound_Def :: struct {
	late: f64, // seconds into a stance before waiting for the next foot
	air, lift: f64, // flight target (s), toe lift (m)
	walk, run, careful: Takeoff,
}

Takeoff :: struct {
	sink, stop: f64, // time to compress (s), rod stop (m)
	rod, tuck: [2]f64, // landing rod and slider target on the way up (m)
	valve, unfold: [2]f64, // inlet fraction and vertical speed for reaching down (m/s)
	turn: f64, // share of the trigger difference available for steering
}

Bound :: struct {
	armed, pending, pushing, flight: bool,
	side: [LEGS]f64,
	sink, stop, rod, tuck, valve, unfold: f64,
}

// A release late in a stance waits for the next foot. The push uses
// the running controller's flight prediction, even for a single bound
// between two walking steps. It still decides when to go back to walking.
@(private)
bounding :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, wish: Wish, dt: f64, metre: f32) -> (poses: [LEGS]Pose) {
	b, r, def := &m.bound, &m.run, &d.bound
	order := wish
	if b.flight {
		if r.runs && !r.on {
			plan := d^
			plan.run.rod = b.rod
			poses = assisted(m, w, &plan, f, order, dt, metre)
			if !r.on && f.speed.z > b.unfold {
				for &pose in poses {
					pose.lift = true
					pose.at[.Slide] = min(pose.at[.Slide], b.tuck)
					pose.order = {empty = 1}
				}
			}
			return
		}
		b^ = {}
	}
	if !b.pending && def.late > 0 {
		if wish.load > 0 {
			b.armed = true
			b.side = wish.side
			order.side = {}
		} else if b.armed {
			b.armed = false
			b.pending = pressure_in_tank(&m.power, &d.power) >= d.load.min_pressure
		}
	}
	if !b.pending do return assisted(m, w, d, f, order, dt, metre)
	order.side = {}
	if !b.pushing {
		settings := def.run
		if !r.runs {
			g := &m.gait
			if g.down || g.time > def.late do return assisted(m, w, d, f, order, dt, metre)
			settings = def.walk
			// Turning from a walk or moving slowly gives less room
			// to recover. Skip the extra compression in those cases.
			if g.speed.x < d.run.from || abs(b.side.x - b.side.y) > def.walk.turn do settings = def.careful
			r^ = {
				runs = true, leg = g.stance, on = true, speed = g.speed.x,
				ground = f.ankles[g.stance].z, stood = f.ankles[g.stance],
				time = g.time, from = f.ankles[1 - g.stance] - f.at,
			}
		}
		if !r.on || r.time > def.late do return assisted(m, w, d, f, order, dt, metre)
		grade, _ := incline(m, w, r.stood, 0, metre)
		if grade.x * grade.x + grade.y * grade.y >= d.assist.limit_grade * d.assist.limit_grade {
			settings = def.careful
		}
		for &v in b.side do v = clamp(v, 0, 1)
		boost := min(b.side.x, b.side.y)
		b.side = (b.side - boost) * settings.turn
		b.sink, b.stop = settings.sink, settings.stop
		b.rod = math.lerp(settings.rod.x, settings.rod.y, boost)
		b.tuck = math.lerp(settings.tuck.x, settings.tuck.y, boost)
		b.valve = math.lerp(settings.valve.x, settings.valve.y, boost)
		b.unfold = math.lerp(settings.unfold.x, settings.unfold.y, boost)
		b.pushing = true
	}

	plan := d^
	order.side = b.side
	plan.run.air, plan.run.last_air = def.air, def.air
	plan.run.rod, plan.run.lift = b.rod, def.lift
	i := r.leg
	poses = assisted(m, w, &plan, f, order, dt, metre)
	if !r.on || !r.runs || i != r.leg {
		b.pending, b.pushing, b.flight = false, false, r.runs
		return
	}
	leg, pose := m.power.legs[i], &poses[i]
	if r.time < b.sink {
		pose.order = {stop = b.stop}
		pose.torque[.Slide] = -d.joints[.Slide].motor.torque
		return
	}
	// Hold the rod until the cylinder can support it. Open the damper
	// bypass on the rebound, with full damping again on landing.
	pose.order = {fill = b.valve, lock = !can_extend(d, leg), stop = leg.rod}
	slide := physics.state_of(w, joint_number(m, i, .Slide)) or_else {}
	if slide.speed > 0 || leg.length < d.power.travel {
		pose.pushing = true
		pose.torque[.Slide] = d.joints[.Slide].motor.torque
	}
	return
}
