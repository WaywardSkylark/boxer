// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math/linalg"
import "../lib/physics"

// A changes the height requested of the carrying legs. Only the joint
// drives can deliver the resulting force, at the usual cost and limits.
Knee_Buttons_Def :: struct {
	boost, bend: f64, // fractional stride gain and turn input
	crouched: f64, // walking speed fraction while loading
	current: f64, // extra current available to the pressed leg
	dip, sinks: f64, // metres and metres per second
	push, duration: f64, // extra extension requested in metres, seconds
	leap: f64, // from standing the legs press with this times the weight instead. 0: only the extension
	fastest: f64, // metres per second upwards: then the feet let go, however low it was. 0: only by the length of the legs
	rises: f64, // metres per second out of the crouch while it walks. 0: at once
	damping: f64, // share of ordinary damping during extension
	both: bool, // wait for double support before extending
}

Knee_Buttons :: struct {
	effort: [LEGS]f64,
	dip, time, extra: f64,
}

SLOW_LEAP :: 0.4 // of its walking speed. Slower, as it stops, a leap makes it fall: then it only shoves
LOW_LEAP :: 0.6 // of the whole crouch. After a short tap there is no way to push from: a shove as well

@(private)
knee_buttons :: proc(m: ^Machine, d: ^Design, wish: Wish, dt: f64, tuned: ^Design) -> (^Design, Wish) {
	b, def := &m.buttons, &d.buttons
	b.effort = {}
	if def^ == {} do return d, wish
	if !m.gait.walks do m.hop = {}     // none is left over for the next walk
	low := def.current > 0 && (wish.load > 0 || b.dip > 0 || m.hop != {}) // bent that far one leg can't hold it with what it has all day
	if wish.side == {} && wish.load == 0 && b.dip == 0 && b.time == 0 && m.assist.turn == 0 && !low do return d, wish
	tuned^ = d^
	gait := &tuned.gait
	command := wish
	left, right := clamp(wish.side.x, 0, 1), clamp(wish.side.y, 0, 1)
	if def.current > 0 {
		cool := 1.0
		for leg in m.warm do for joint in leg do cool = min(cool, clamp((HOT - joint.winding) / (HOT - WARM), 0, 1))
		b.effort = ([LEGS]f64{1, 1} if low else {left, right}) * (def.current * cool)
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
		// Pressed again before it leapt, or while it still rises after one: from as low as it is.
		if m.hop.now == .Walks do b.dip, m.hop = b.dip + m.hop.below, {}
		b.dip = min(def.dip * min(wish.load, 1), b.dip + def.sinks * dt)
	} else if m.hop.now != .Walks {
		// One leap after the other.
	} else if b.dip > 0 && b.time > 0 {
		b.dip = max(b.dip - def.rises * dt, 0)
	} else if b.dip > LOW_LEAP * def.dip && d.hop.push > 0 && g.walks && !g.last && g.speed.x > SLOW_LEAP * d.gait.forward {
		leap_off(m, d, b.dip / def.dip)
		b.dip = 0                  // the leap itself keeps it low until it has landed
	} else if b.dip > 0 && (!def.both || m.record.stands[0] && m.record.stands[1]) {
		b.time, b.extra = def.duration, def.push * b.dip / def.dip
		if def.rises == 0 || !g.walks do b.dip = 0
	}
	gait.tall -= b.dip
	tuned.stands -= b.dip
	if b.time > 0 {
		b.time = max(b.time - dt, 0)
		gait.tall += b.extra
		tuned.stands += b.extra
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

// Both legs press the machine off the ground. The push goes through the middle of all mass, and past it by what still turns: whatever
// turns when the feet leave goes on turning until it lands.
@(private)
leaps :: proc(m: ^Machine, w: ^physics.World, d, base: ^Design, f: ^Feel, metre: f32) -> (poses: [LEGS]Pose, still: bool) {
	SOON :: 0.05              // seconds until nothing should turn
	EARLY :: 0.06             // metres before it stands up straight the feet let go: a knee that hits its end turns the machine
	b := &m.buttons
	ankles := (f.ankles[0] + f.ankles[1]) / 2
	if b.time <= 0 || d.buttons.leap <= 0 do return
	// On its way up it isn't over before both feet are off: standing would go on pressing, and turn it.
	if f.speed.z > 0.3 && (m.record.stands[0] || m.record.stands[1]) do b.time = max(b.time, 0.04)
	long: f64
	for ankle, i in f.ankles do long = max(long, linalg.length(f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart) - ankle))
	if !m.record.stands[0] || !m.record.stands[1] || long > base.stands - EARLY || d.buttons.fastest > 0 && f.speed.z > d.buttons.fastest {
		for &pose, i in poses {
			hip := f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart)
			pose.speed = 8
			pose.at = reaching(d, f, i, hip + f.speed * {0.15, 0.15, 0} - {0, 0, base.stands - 2 * EARLY}, 0)
		}
		return poses, true
	}
	from := ankles - {0, 0, underside(d)} + f.forward * d.parts[.Foot].middle.x
	force := [3]f64{0, 0, f.mass * GRAVITY * (1 + (d.buttons.leap - 1) * b.extra / d.buttons.push)}
	high := f.at.z - from.z
	force.xy = (f.at - from).xy * (force.z / high)
	force += (f.forward * linalg.dot(f.spins, f.left) - f.left * linalg.dot(f.spins, f.forward)) / (SOON * high)
	for &pose, i in poses {
		pose.speed, pose.free, pose.pushing = 3, m.has, true
		at := f.ankles[i] - {0, 0, underside(d)} + f.forward * d.parts[.Foot].middle.x
		pose.torque = carrying(m, w, d, i, at, force / LEGS, {}, metre)
	}
	return poses, true
}
