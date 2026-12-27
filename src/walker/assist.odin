// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

Assist_Def :: struct {
	pressure: [2]f64, // Pa absolute, from no assistance to full pressure
	push: f64, // N at full trigger
	travel: f64, // m of powered rod travel for a full stride
	limit_grade, share, brace: f64, // first rise per metre to limit the push, total share and support from the other leg
	bend_grade, on_grade: f64, // rise per metre and remaining share of a turn
	pull: f64, // m/s² sideways at full difference
	quick, climb, descend: f64, // walking speeds in m/s on gentle, rising and falling ground
	walking, outside: f64, // fraction of valve and pressure demand during a walking step
	sprint, enough, changes: f64, // running speed, lift reserve and speed gain in m/s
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
	if def.push <= 0 || def.travel <= 0 || def.pressure.y <= def.pressure.x {
		side = {}
	}
	if side != {} {
		// Taper through the bottom of the tank instead of switching on
		// and off as the compressor restores a little pressure.
		p := pressure_in_tank(&m.power, &d.power)
		side *= clamp((p - def.pressure.x) / (def.pressure.y - def.pressure.x), 0, 1)
	}
	if side == {} && a.turn == 0 {
		a^ = {}
		return stride(m, w, d, f, wish, dt, metre)
	}

	// Turning into a descent makes it harder to catch the next step.
	// Leave room to recover by reducing the difference between legs.
	grade := m.run.grade
	if !m.run.runs do grade, _ = incline(m, w, f.ankles[g.stance], 0, metre)
	grade_size := linalg.length(grade)
	steep := grade_size >= def.bend_grade
	// Leave a margin for the first unpowered landing. On steeper
	// ground a little help from the inside leg keeps the turn upright.
	if steep {
		side = (def.share - def.brace) * side + def.brace * max(side.x, side.y)
	} else if grade_size > def.limit_grade {
		side *= def.share
	}
	if side.x != side.y && steep {
		common := min(side.x, side.y)
		side = common + (side - common) * def.on_grade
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

	// At running speed only ask for more after the air has moved a rod.
	if a.feeding {
		extra := m.power.legs[a.leg].rod - a.rod
		a.help[a.leg] = max(a.help[a.leg], clamp(extra / def.travel, 0, 1))
	}
	sprint := min(side.x, side.y)
	if m.run.runs && wish.run > 0 do sprint = min(sprint, max(a.help.x, a.help.y))
	// While steering on one leg keep the walk moving through a dip
	// in the stick. Braking hard in a bend tips the rider outside.
	if wish.move.x > 0 {
		pull := sprint if m.run.runs else max(side.x, side.y)
		order.move.x = math.lerp(wish.move.x, 1, pull)
		// A little hysteresis keeps a dwindling supply from restarting
		// the run as soon as the compressor puts a little air back.
		if m.run.runs && sprint > 0.25 || !steep && sprint > 0.5 && g.speed.x >= d.gait.forward - 0.1 {
			order.run = max(order.run, sprint)
		}
	}
	if sprint > 0 && !m.run.runs && steep {
		rise := linalg.dot(grade, f.forward)
		speed := def.quick
		if rise > d.gait.step_grade do speed = def.climb
		if rise > d.gait.up_grade do speed = def.descend
		if rise < -d.gait.down_grade do speed = def.descend
		plan.gait.forward = math.lerp(d.gait.forward, speed, sprint)
		plan.gait.downhill = math.lerp(d.gait.downhill, def.descend, sprint)
		plan.gait.uphill = math.lerp(d.gait.uphill, speed, sprint)
		plan.gait.fill_grade = min(d.gait.fill_grade, def.bend_grade)
	}
	if order.run > 0 && sprint > 0 {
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
	// A walking leg carries the weight longer. Full pressure here
	// holds the rod out too far for the foot to swing clear.
	amount := side[i]
	if !m.run.runs do amount *= math.lerp(def.walking, def.outside, abs(bias))
	feed_leg(pose, d, leg, amount, def.push)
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
