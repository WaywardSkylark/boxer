// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

Assist_Def :: struct {
	push: f64, // N at full trigger
	travel: f64, // m of powered rod travel for a full stride
	bend_grade, on_grade: f64, // rise per metre and remaining share of a turn
	pull: f64, // m/s² sideways at full difference
	quick, sprint, enough, changes: f64, // running speed, lift reserve and speed gain in m/s
	lean: f64, // radians at full speed
}

Assist :: struct {
	turn: f64, // radians per second contributed by the triggers, for the rider's view
	rod: f64, // before opening the inlet
	feeding: bool,
	leg: int,
	help: [LEGS]f64, // how much stroke the last push actually delivered
}

@(private)
assisted :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, wish: Wish, dt: f64, metre: f32) -> (poses: [LEGS]Pose) {
	a, g, def := &m.assist, &m.gait, &d.assist
	side := wish.side
	for &v in side do v = clamp(v, 0, 1)
	if def.push <= 0 || def.travel <= 0 || side != {} && pressure_in_tank(&m.power, &d.power) < d.load.min_pressure {
		side = {}
	}
	if side == {} && a.turn == 0 {
		a^ = {}
		return stride(m, w, d, f, wish, dt, metre)
	}

	// Turning into a descent makes it harder to catch the next step.
	// Leave room to recover by reducing the difference between legs.
	if side.x != side.y {
		grade := m.run.grade
		if !m.run.runs do grade, _ = incline(m, w, f.ankles[g.stance], 0, metre)
		if linalg.length(grade) > def.bend_grade {
			common := min(side.x, side.y)
			side = common + (side - common) * def.on_grade
		}
	}
	for v, i in side do if v > 0 do m.charge.spent[i] = true

	// Follow the turn the stick alone would have made, including its
	// acceleration limit. The view takes only the difference, even as
	// the legs straighten after the rider lets go.
	hand := g.turning - a.turn
	want := clamp(wish.look.x, -1, 1) * turns_at_most(m, d)
	hand += clamp(want - hand, -d.gait.gaining * dt, d.gait.gaining * dt)
	bias := side.y - side.x
	order := wish
	order.look.x = clamp(wish.look.x + bias, -1, 1)
	plan := d^
	plan.run.pull = math.lerp(d.run.pull, def.pull, abs(bias))
	plan.gait.pull = math.lerp(d.gait.pull, def.pull, abs(bias))

	// Only plan a longer stride after the air has moved a rod.
	if a.feeding {
		extra := m.power.legs[a.leg].rod - a.rod
		a.help[a.leg] = max(a.help[a.leg], clamp(extra / def.travel, 0, 1))
	}
	sprint := min(side.x, side.y, max(a.help.x, a.help.y))
	if sprint > 0 && !m.run.runs && wish.run <= 0 {
		plan.gait.forward = math.lerp(d.gait.forward, def.quick, sprint)
	} else if wish.run > 0 && sprint > 0 {
		plan.run.fastest = math.lerp(d.run.fastest, def.sprint, sprint)
		plan.run.enough = math.lerp(d.run.enough, def.enough, sprint)
		plan.run.lean[1] = math.lerp(d.run.lean[1], def.lean, sprint)
		plan.run.changes = math.lerp(d.run.changes, def.changes, sprint)
	}
	poses = stride(m, w, &plan, f, order, dt, metre)
	a.turn = g.turning - hand if g.walks else 0
	i := m.run.leg if m.run.runs else g.stance
	leg, pose := m.power.legs[i], &poses[i]
	support := m.run.on if m.run.runs else !g.down
	if !support || side[i] == 0 || !pose.order.lock || m.record.load[i] < CARRIES {
		a.feeding = false
		return
	}
	if !a.feeding || a.leg != i {
		a.leg, a.rod, a.help[i] = i, leg.rod, 0
	}
	a.feeding = true
	feed_leg(pose, d, leg, side[i], def.push)
	if sprint > 0 && m.run.runs && !m.run.ends {
		slide, _ := physics.state_of(w, joint_number(m, i, .Slide))
		pose.pushing = slide.speed > 0
	}
	return
}

// The cylinder cannot push through the lock until its pressure can
// support the load. Do not let the ground drive the rod backwards.
@(private)
feed_leg :: proc(pose: ^Pose, d: ^Design, leg: Leg, amount, push: f64) {
	pose.order.fill = amount
	pose.order.ceiling = OUTSIDE + push * amount / d.power.piston
	pose.order.stop = leg.rod
	pose.order.lock = !can_extend(d, leg)
}
