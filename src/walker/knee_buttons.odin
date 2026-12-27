// SPDX-License-Identifier: GPL-2.0-or-later
package walker

// A changes the height requested of the carrying legs. Only the joint
// drives can deliver the resulting force, at the usual cost and limits.
Knee_Buttons_Def :: struct {
	boost, bend: f64, // fractional stride gain and turn input
	crouched: f64, // walking speed fraction while loading
	current: f64, // extra current available to the pressed leg
	dip, sinks: f64, // metres and metres per second
	push, duration: f64, // extra extension requested in metres, seconds
	damping: f64, // share of ordinary damping during extension
	both: bool, // wait for double support before extending
}

Knee_Buttons :: struct {
	effort: [LEGS]f64,
	dip, time, extra: f64,
}

@(private)
knee_buttons :: proc(m: ^Machine, d: ^Design, wish: Wish, dt: f64, tuned: ^Design) -> (^Design, Wish) {
	b, def := &m.buttons, &d.buttons
	b.effort = {}
	if def^ == {} do return d, wish
	if wish.side == {} && wish.load == 0 && b.dip == 0 && b.time == 0 && m.assist.turn == 0 do return d, wish
	tuned^ = d^
	gait := &tuned.gait
	command := wish
	left, right := clamp(wish.side.x, 0, 1), clamp(wish.side.y, 0, 1)
	if def.current > 0 {
		cool := 1.0
		for leg in m.warm do for joint in leg do cool = min(cool, clamp((HOT - joint.winding) / (HOT - WARM), 0, 1))
		b.effort = [LEGS]f64{left, right} * (def.current * cool)
	}
	scale := 1 + min(left, right) * def.boost
	if (wish.load > 0 || b.dip > 0 || b.time > 0) && def.crouched > 0 do scale *= def.crouched
	gait.forward *= scale
	gait.back *= scale
	gait.aside *= scale
	command.look.x += (right - left) * def.bend

	// Follow only the extra yaw from the triggers, including its run-out.
	g := &m.gait
	limit := min(gait.turning, gait.pull / max(abs(g.speed.x), 0.1))
	change := gait.gaining * dt
	hand := g.turning - m.assist.turn
	hand += clamp(clamp(wish.look.x, -1, 1) * limit - hand, -change, change)
	turn := g.turning + clamp(clamp(command.look.x, -1, 1) * limit - g.turning, -change, change)
	m.assist.turn = turn - hand if g.walks else 0

	// Releasing midway through a step keeps the crouch until both
	// soles carry weight. A short pull requests only part of the stroke.
	if wish.load > 0 {
		b.dip = min(def.dip * min(wish.load, 1), b.dip + def.sinks * dt)
	} else if b.dip > 0 && (!def.both || m.record.stands[0] && m.record.stands[1]) {
		b.time, b.extra = def.duration, def.push * b.dip / def.dip
		b.dip = 0
	}
	gait.tall -= b.dip
	if b.time > 0 {
		b.time = max(b.time - dt, 0)
		gait.tall += b.extra
		tuned.damping *= def.damping
	}
	return tuned, command
}

@(private)
carrying_height :: proc(m: ^Machine, d: ^Design, dt: f64) -> (height, damping: f64) {
	p, b := &m.placed, &m.buttons
	rate := d.placed.sinks * dt
	p.height += clamp(d.gait.tall - b.dip - p.height, -rate, rate)
	if b.time > 0 {
		p.height = d.gait.tall
		return p.height + b.extra, SLOW * d.buttons.damping
	}
	return p.height, SLOW
}
