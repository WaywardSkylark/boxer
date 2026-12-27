// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Running: one leg at a time, and between two of them the machine is in the air. The spring throws it, the leg's motor puts back
// what each landing costs. Where the next foot comes down decides everything else: how fast it is afterwards, and to which side
// it goes. That place is looked for with the same rough machine as for walking, one weight on a leg without weight.

Run_Def :: struct {
	forward, sideways: Motor_Def, // the hips' while it runs
	pull:    f64,        // it turns so much that this pulls sideways, metres a second squared
	fastest: f64,        // metres a second with all of `Wish.run`. With none of it as fast as the gait walks
	gaining: f64,        // metres a second squared
	braking: f64,
	from:    f64,        // it starts to run at this speed
	until:   f64,        // it slows down to this,
	walks:   f64,        // and walks from the next step that begins slower than that
	over:    [2]f64,     // and its weight comes over to the foot that lands at least and at most so fast: metres a second
	softly:  f64,        // and comes down no faster than this
	air:     [2]f64,     // seconds between two feet, at the speed it starts with and at the fastest
	out:     f64,        // and starts to run on a leg whose rod is out so far
	rod:     f64,        // how far the rods are out when a foot comes down
	lift:    f64,        // how much shorter a leg is while it swings
	changes: f64,        // metres a second it gains in one step at most,
	slows:   f64,        // and this part of its speed it loses
	steep:   [2]f64,     // metres up or down for each metre: it starts to run where it is less, and walks before it is more,
	looks:   [2]f64,     // looking so many seconds ahead
	slips:   [2]f64,     // and when a foot slides so many metres in a step, it walks for so many seconds
	shaky:   [2]f64,     // leaning so far to a side in radians, or going sideways so many metres a second, it would rather walk
	calms:   f64,        // for so many seconds
	sees:    f64,        // seconds ahead it slows down for a slope
	slower:  [2]f64,     // metres a second it wishes less for each metre it goes up, and down, in a metre
	rises:   f64,        // how fast it wants to come back to its height: metres a second for each metre
	enough:  f64,        // and gains nothing when it leaves the ground slower than wished by so much
	lean:    [2]f64,     // radians the chassis leans forward, at the same speeds as `air`: so the hips push it on
	sway:    f64,        // metres a second from side to side
	slides:  [2]f64,     // metres a foot slides in a step: up to the first it brakes with all it has, from the second on as
	gently:  f64,        // the part of that
	slippery: f64,       // the part of its speed it wishes where they slide
	last_air, last_sway, last_beside: f64, // the same while it slows down to walk
	beside:  f64,        // how far a foot stays on its own side of the middle, metres
	matches: f64,        // the part of the ground's speed the foot has when it comes down
	swings:  f64,        // how fast the swinging leg's hip comes back to its curve: radians a second for each radian
	most:    f64,        // and with how much torque at most
	quickens: f64,       // radians a second a hip may gain within one step of the world
	watts:   f64,        // for the hips of both legs together
	quiet:   f64,        // in the air it may lean over so fast: radians a second. Beyond that a leg holds it back,
	aloft:   f64,        // with this many times `steady`
	level, steady: f64,  // the chassis over the standing leg: newton metres for each radian, and for each radian a second
}

// What the control remembers. Plain values, part of the machine.
Run :: struct {
	runs:    bool,
	leg:     int,        // the leg that carries, or lands next
	on:      bool,       // it is on the ground,
	pressed: bool,       // and has been pressed
	time:    f64,        // since it left the ground or came down
	swung:   f64,        // since the other leg left the ground
	from:    [3]f64,     // where that was, from the middle of all weight
	ground:  f64,        // height of the last foot's ankle
	to:      [LEGS][2]f64, // forward and left, from the middle of all weight: where each foot comes down
	help:    f64,        // -1 to 1: how much the leg's motor adds to the bounce
	low:     f64,        // metres it lands lower than it should
	short:   f64,        // metres a second it is too slow upwards when it leaves the ground
	speed:   f64,        // the wished one, after `gaining`
	ends:    bool,       // it slows down to walk
	calms:   f64,        // seconds until it may run again
	grade:   [3]f64,     // how much the ground rises for each metre
	stood:   [3]f64,     // where the foot on the ground was a step ago,
	slid:    f64,        // metres it has slid since it was pressed
	slides:  f64,        // the same for the steps before
}

// A weight on one leg, until that leg leaves the ground, or before that until it lands.
@(private = "file")
Leap :: struct {
	at, speed: [3]f64,
	time:      f64,
}
@(private = "file")
STEP :: 1.0 / 240

// While it stands. `foot` is the ankle, `rest` the length from there to the hip at which the leg is loose, `hip` where that is
// from the weight. The leg pushes along itself, and its hip turns so that all the ground's push goes through the weight.
@(private = "file")
carried :: proc "contextless" (d: ^Design, mass: f64, l: ^Leap, foot, hip: [3]f64, rest, help: f64, pressed := false) {
	most := d.joints[.Slide].motor.torque
	fastest := d.joints[.Slide].motor.fastest
	pressed := pressed
	for t := 0.0; t < 1; t += STEP {
		leg := l.at + hip - foot
		long := max(linalg.length(leg), 0.1)
		leg /= long
		stretches := linalg.dot(leg, l.speed)
		pressed |= long < rest - 0.01
		if long >= rest && pressed && stretches > 0 || l.at.z - foot.z < 0.6 do return
		motor := help * most * clamp(2 - 2 * abs(stretches) / fastest, 0, 1)
		load := max(d.power.spring * (rest - long) - d.damping * stretches + (motor if stretches > 0 else -motor), 0) if long < rest else 0
		way := linalg.normalize(l.at - foot)
		load /= max(linalg.dot(way, leg), 0.5)
		l.speed += (way * load / mass - {0, 0, GRAVITY}) * STEP
		l.at += l.speed * STEP
		l.time += STEP
	}
}
// Falls until the weight is `high` over the ground.
@(private = "file")
falls :: proc "contextless" (l: ^Leap, z: f64) {
	root := l.speed.z * l.speed.z + 2 * GRAVITY * (l.at.z - z)
	t := (l.speed.z + math.sqrt(root)) / GRAVITY if root > 0 else 0
	t = max(t, 0)
	l.at += l.speed * t - {0, 0, GRAVITY * t * t / 2}
	l.speed.z -= GRAVITY * t
	l.time += t
}
// How high the weight is over an ankle that far forward and left of it, with the rod out by `rod`.
@(private = "file")
height :: proc "contextless" (d: ^Design, f: ^Feel, leg: int, to: [2]f64, rod: f64) -> f64 {
	aside := to.y - (d.apart if leg == 0 else -d.apart)
	long := d.ankle + rod
	down := d.hip + math.sqrt(max(long * long - to.x * to.x, 0.1))
	return math.sqrt(max(down * down - aside * aside, 0.1)) - d.hip + f.at.z - f.middle.z
}

// The height of an ankle whose foot stands there.
@(private = "file")
level_at :: proc "contextless" (r: ^Run, at: [3]f64) -> f64 {
	return r.ground + linalg.dot(r.grade, at - r.stood)
}

// Radians a second with a full stick, at the speed it has.
turns_at_most :: proc "contextless" (m: ^Machine, d: ^Design) -> f64 {
	return min(d.gait.turning, (d.run.pull if m.run.runs else d.gait.pull) / max(abs(m.gait.speed.x), 0.1))
}

// Whether it should run now. It begins on one leg, when the other has just left the ground.
@(private)
starts_to_run :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, wish: Wish, dt: f64, metre: f32) -> bool {
	g := &m.gait
	m.run.calms = max(m.run.calms - dt, 0)
	if wish.run <= 0 || m.run.calms > 0 || !g.walks || !g.off || g.down || g.speed.x < d.run.from || g.time > 0.25 || m.power.legs[g.stance].rod < d.run.out do return false
	if walks, _ := uneven(m, w, d, f, d.run.steep[0], d.run.looks[0], metre); walks do return false
	m.run = {runs = true, leg = g.stance, on = true, speed = g.speed.x, ground = f.ankles[g.stance].z, stood = f.ankles[g.stance], swung = g.time - g.began}
	m.run.from = g.from - f.at + f.speed * m.run.swung
	m.run.time = g.time
	return true
}

@(private)
run :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, wish: Wish, dt: f64, metre: f32) -> (poses: [LEGS]Pose, runs: bool) {
	TWIST, TWIST_BACK, PIVOT :: 250, 1500, 90
	LAG :: 0.045
	r, g := &m.run, &m.gait
	turns := clamp(wish.look.x, -1, 1) * turns_at_most(m, d)
	g.turning += clamp(turns - g.turning, -d.gait.gaining * dt, d.gait.gaining * dt)
	g.heading = turned(g.heading, g.turning * dt)
	ahead := [3]f64{g.heading.x, g.heading.y, 0}
	left := [3]f64{-g.heading.y, g.heading.x, 0}
	want := d.gait.forward + (d.run.fastest - d.gait.forward) * clamp(wish.run, 0, 1) if wish.run > 0 else clamp(wish.move.x, 0, 1) * d.gait.forward
	walks, climbs := uneven(m, w, d, f, d.run.steep[1], d.run.looks[1], metre)
	want -= d.run.slower[0 if climbs > 0 else 1] * abs(climbs)
	// It sways too much: walk for a while, before it is a fall.
	if abs(f.roll) > d.run.shaky[0] || abs(linalg.dot(f.speed, left)) > d.run.shaky[1] do r.calms = max(r.calms, d.run.calms)
	if r.slid > d.run.slips[0] do r.calms = d.run.slips[1]
	r.calms = max(r.calms - dt, 0)
	ends_soon := wish.run <= 0 || walks || r.calms > 0
	if ends_soon do want = d.run.until
	// Feet that slide already can't brake much as well, nor run as fast.
	holds := clamp((d.run.slides[1] - max(r.slides, r.slid)) / (d.run.slides[1] - d.run.slides[0]), 0, 1)
	brakes := math.lerp(d.run.gently, 1, holds)
	want = max(want * math.lerp(d.run.slippery, 1, holds), d.run.until)
	// It brakes from the speed it has, not from the one it was to have. Where it slides that gives it some calm steps first.
	if ends_soon && !r.ends && holds > 0.5 do r.speed = min(r.speed, linalg.dot(f.speed, ahead))
	r.ends = ends_soon
	r.speed += clamp(want - r.speed, -d.run.braking * brakes * dt, d.run.gaining * dt)
	part := clamp((r.speed - d.run.from) / max(d.run.fastest - d.run.from, 0.1), 0, 1)
	lean := math.lerp(d.run.lean[0], d.run.lean[1], part)
	air := math.lerp(d.run.air[0], d.run.air[1], part)

	sway, beside := d.run.sway, d.run.beside
	if ends_soon do air, sway, beside = d.run.last_air, d.run.last_sway, d.run.last_beside
	g.speed = {r.speed, 0}
	r.time += dt
	r.swung += dt
	r.grade, _ = incline(m, w, {f.at.x, f.at.y, level_at(r, f.at)}, 0, metre)
	leg := &m.power.legs[r.leg]
	spring := d.power.spring * (leg.rod - leg.length)
	if r.on {
		if r.pressed do r.slid += linalg.length(f.ankles[r.leg].xy - r.stood.xy)
		r.stood = f.ankles[r.leg]
		r.pressed |= spring > 0.5 * f.mass * GRAVITY
		r.ground = f.ankles[r.leg].z
		if r.pressed && spring < CARRIES {
			// Off the ground.
			r.from, r.swung = f.ankles[r.leg] - f.at, 0
			// Trust a slide at once. Only for a full stop, halve the old excess
			// with each foot that holds, or one slip can weaken the whole stop.
			fade := 0.5 if wish.run <= 0 && wish.move == 0 else 0.03
			r.slides, r.slid = max(r.slid, math.lerp(r.slides, r.slid, fade)), 0
			r.leg = 1 - r.leg
			r.on, r.pressed, r.time = false, false, 0
		}
	} else if spring > CARRIES && touches(m, w, r.leg, metre) {
		r.on, r.time = true, 0
		// Walking needs the weight to come over to the foot that lands. Half as much will do for the slowest steps.
		// And a soft landing.
		over := linalg.dot(f.speed, left) * (1 if r.leg == 0 else -1)
		if is := linalg.dot(f.speed, ahead); ends_soon && is < d.run.walks && over > d.run.over[0] * (0.5 if is < d.run.until else 1) && over < d.run.over[1] && f.speed.z > -d.run.softly {
			// The other leg is in the air already, so this is the beginning of a step.
			g^ = {started = true, walks = true, off = true, stance = r.leg, from = f.ankles[1 - r.leg], heading = g.heading, turning = g.turning, speed = {clamp(is, 0, d.gait.forward), 0}}
			m.run = {calms = r.calms}
			return poses, false
		}
	}
	leg = &m.power.legs[r.leg]
	spring = d.power.spring * (leg.rod - leg.length)
	other := 1 - r.leg

	// What comes: this leg's time on the ground, the next flight, and the time on the other leg.
	next := r.leg
	now := Leap{at = f.at, speed = f.settles}
	hips: [LEGS][3]f64
	for &hip, i in hips do hip = f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart) - f.at
	if r.on {
		foot := f.ankles[r.leg]
		rest := linalg.length(hips[r.leg] + f.at - foot) + spring / d.power.spring
		l := now
		carried(d, f.mass, &l, foot, hips[r.leg], rest, r.help, true)
		// Up as fast as the flight needs over ground that rises or falls, and to come back to its height.
		short := GRAVITY * air / 2 + linalg.dot(r.grade, l.speed) + d.run.rises * r.low - l.speed.z
		r.help = clamp(r.help + 0.5 * short, -1, 1)
		r.short = max(short, 0)
		now = l
		next = other
	}
	side := f64(1) if next == 0 else -1
	// By the end of that step it looks further round.
	then := turned(g.heading, g.turning * 0.5)
	on, over := [3]f64{then.x, then.y, 0}, [3]f64{-then.y, then.x, 0}
	// Metres a second squared to the left, in a bend.
	bend := r.speed * g.turning
	// After standing on that leg it should go forward as fast as wished, and to the side of the other.
	// Only a little more or less than it has: a foot far behind the weight throws it forward, but not up again.
	is := linalg.dot(now.speed, on)
	// And only what is left of the leg's work after the leap itself.
	gains := d.run.changes * clamp(1 - r.short / d.run.enough, -1, 1)
	wants := [2]f64{clamp(r.speed, is * (1 - d.run.slows * brakes), is + gains), -side * sway}
	A_BIT :: 0.02
	ends: [3][2]f64
	touch: Leap
	lands: f64
	for &end, i in ends {
		to := r.to[next]
		if i > 0 do to[i - 1] += A_BIT
		l := now
		// It may not have come up high enough for a leg that long: then it lands on a shorter one.
		up := max(l.speed.z, 0)
		aside := ahead * to.x + left * to.y
		ground := level_at(r, l.at + aside)
		high: f64
		// The second time with the ground where it really comes down.
		for _ in 0 ..< 2 {
			high = min(height(d, f, next, to, d.run.rod), l.at.z + up * up / (2 * GRAVITY) - ground)
			there := l
			falls(&there, ground + high)
			ground = level_at(r, there.at + aside)
		}
		if i == 0 do lands, r.low = high, max(height(d, f, next, to, d.run.rod) - high, 0)
		falls(&l, ground + high)
		if i == 0 do touch = l
		foot := l.at + ahead * to.x + left * to.y - {0, 0, high}
		carried(d, f.mass, &l, foot, hips[next], linalg.length(l.at + hips[next] - foot), 1)
		end = {linalg.dot(l.speed, on), linalg.dot(l.speed, over)}
	}
	for &x, i in r.to[next] {
		x += clamp((wants[i] - ends[0][i]) / clamp((ends[i + 1][i] - ends[0][i]) / A_BIT, -20, -1), -0.05, 0.05)
	}
	r.to[next].x = clamp(r.to[next].x, 0, 1.1)
	// In a bend the inner foot comes in under the weight, which leans that way.
	inside := max(bend * side, 0) * 0.2
	r.to[next].y = clamp(r.to[next].y * side, max(beside - inside, 0), 0.6) * side

	off := linalg.dot(ahead, f.left)
	swinging: f64
	for &pose, i in poses {
		load := max(m.record.load[i], 0)
		if i == r.leg && r.on {
			pose.speed = 3
			pose.order.lock = true
			pose.free = {.Forward, .Ankle, .Sideways, .Turn, .Slide}
			fast := linalg.dot(f.speed, ahead) - r.speed
			middle := d.parts[.Foot].middle.x
			reach := d.parts[.Foot].half.x - d.parts[.Foot].half.z
			press := clamp(middle + 0.1 * fast, middle - reach, middle + reach)
			hip := f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart) + f.axes[2] * d.hip
			ankle := f.ankles[i]
			above := (hip.z - ankle.z) / max(f.at.z - ankle.z, 0.5)
			lever := linalg.dot(hip - ankle, f.left) - linalg.dot(f.at - ankle, f.left) * above
			under := ankle + ahead * press
			tips := linalg.dot(f.middle - under, f.forward) - linalg.dot(f.at - under, f.forward) * (f.middle.z - ankle.z) / max(f.at.z - ankle.z, 0.5)
			share := clamp(load / (f.mass * GRAVITY), 0, 1)
			pose.torque[.Forward] = (d.run.level * (f.pitch - lean) + d.run.steady * f.pitching) * share - tips * load
			pose.torque[.Sideways] = (d.run.level * (f.roll + bend / GRAVITY) + d.run.steady * f.rolling) * share + lever * load
			turns, _ := physics.state_of(w, joint_number(m, i, .Turn))
			pose.torque[.Turn] = (TWIST * (f.turning - g.turning) - TWIST_BACK * off) * share - PIVOT * (f.turning + f64(turns.speed))
			pose.torque[.Ankle] = press * load
			slides := physics.state_of(w, joint_number(m, i, .Slide)) or_else {}
			pose.torque[.Slide] = r.help * d.joints[.Slide].motor.torque * (1 if slides.speed > 0 else -1)
			continue
		}
		// In the air. The foot goes along a curve that begins with the ground's speed and ends with it.
		rest := touch.time
		to := ahead * r.to[i].x + left * r.to[i].y
		to.z = -lands if i == next else -height(d, f, i, r.to[i], d.run.rod)
		pose.speed = 12
		if i != next {
			// Has just left the ground, and the other one lands next: it has a flight, a stand and another flight.
			rest += 0.3 + air
			if r.to[i] == 0 do r.to[i] = {0.15 * r.speed, d.run.beside if i == 0 else -d.run.beside}
		}
		swung := r.swung
		if i == r.leg && !r.on do swung = max(r.time + 0.3 + air, 0.1)
		// Now and a step later: the difference is how fast the hip should turn.
		ats: [2][Joint]f64
		for &joints, k in ats {
			t := LAG * (1 - f64(k)) + (LAG + dt) * f64(k)
			all := max(swung + rest, 0.1)
			s := clamp((swung + t) / all, 0, 1)
			speed := ahead * linalg.dot(f.speed, ahead)
			at := to
			if i == r.leg && !r.on {
				at = to + speed * d.run.matches * max(rest - t, 0)
				at.z = to.z
			} else {
				h1 := s * s * (3 - 2 * s)
				h10 := s * (1 - s) * (1 - s)
				h11 := -s * s * (1 - s)
				at = r.from * (1 - h1) + to * h1 - speed * all * h10 - speed * d.run.matches * all * h11
				// Clear the ground before the sole swings forward. A scuff
				// here brakes the chassis through both hips at once.
				lower := 0.8
				b := clamp(s / 0.2, 0, 1)
				e := clamp((s - lower) / (1 - lower), 0, 1)
				over := level_at(r, f.at + at) - f.at.z + d.run.lift * b * (2 - b)
				at.z = over + (max(to.z, over - d.run.lift) - over) * e * e * (3 - 2 * e)
			}
			at += f.at
			if k == 0 do m.record.foothold[i] = at
			joints = reaching(d, f, i, at, off)
		}
		pose.at = ats[0]
		// The hip pushes itself off the chassis for this, so it is no stronger than needed, and the other leg holds against it.
		hips := physics.state_of(w, joint_number(m, i, .Forward)) or_else {}
		rate := (ats[1][.Forward] - ats[0][.Forward]) / dt
		wished := rate + d.run.swings * (ats[0][.Forward] - f64(hips.position))
		pose.at[.Forward] = f64(hips.position) + wished * dt
		pose.torque[.Forward] = d.run.most
		swinging += f64(hips.motor / (metre * metre))
		pose.lift = !(i == r.leg && !r.on && (f.ankles[i].z < level_at(r, f.ankles[i]) + 0.01 || touches(m, w, i, metre)))
		pose.order = {lock = !pose.lift, empty = 1}
		// With no foot on the ground, stopping a leg turns the chassis instead. When that is too much, the one that has just left
		// the ground swings on to the side as the chassis needs it, and comes back when the other one stands.
		if tips := f.rolling - clamp(f.rolling, -d.run.quiet, d.run.quiet); !r.on && i != r.leg && tips != 0 {
			pose.free += {.Sideways}
			pose.torque[.Sideways] = d.run.steady * d.run.aloft * tips
		}
	}
	if r.on {
		stands := &poses[r.leg].torque[.Forward]
		stands^ -= swinging
		// Both hips at once would need more than all motors may have. The one that swings gets what the other leaves.
		swings := physics.state_of(w, joint_number(m, other, .Forward)) or_else {}
		takes: f64
		for joint in ([2]Joint{.Forward, .Sideways}) {
			motor := d.run.forward if joint == .Forward else d.run.sideways
			carries := physics.state_of(w, joint_number(m, r.leg, joint)) or_else {}
			takes += max(clamp(poses[r.leg].torque[joint], -motor.torque, motor.torque) * f64(carries.speed), 0)
		}
		poses[other].torque[.Forward] = clamp((d.run.watts - takes) / (abs(f64(swings.speed)) + d.run.quickens), d.run.most / 5, d.run.most)
	}
	return poses, true
}

// Before steep slopes, steps and holes it walks. Else `climbs` is the steepest it goes up, or down, for each metre in what
// comes soon: it slows down before that and not on it.
@(private = "file")
uneven :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, steep, looks: f64, metre: f32) -> (walks: bool, climbs: f64) {
	STEP_UP, APART :: 0.05, 0.4
	at := f.at
	at.z = min(f.ankles[0].z, f.ankles[1].z)
	is := linalg.dot(f.speed, f.forward)
	last: f64
	for way := 0.0; way < max(is * looks, 2); way += APART {
		grade, height, found := surface_under(m, w, at + f.forward * way, 0, metre, 1.5)
		if !found || linalg.length(grade) > steep || way > 0 && abs(height - last) > STEP_UP + steep * APART do return true, 0
		if up := linalg.dot(grade, f.forward); way <= is * d.run.sees && abs(up) > abs(climbs) do climbs = up
		last = height
		// Along the ground: the next one may be higher than this ray began.
		at.z = height
	}
	return
}
