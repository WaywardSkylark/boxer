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
	fastest: f64,        // metres a second with all of `Wish.run`. With none of it as fast as the gait walks
	gaining: f64,        // metres a second squared
	braking: f64,
	from:    f64,        // it starts to run at this speed, and walks again below `until`
	until:   f64,
	air:     [2]f64,     // seconds between two feet, at the speed it starts with and at the fastest
	rod:     f64,        // how far the rods are out when a foot comes down
	lift:    f64,        // how much shorter a leg is while it swings
	changes: f64,        // metres a second it gains or loses in one step at most
	enough:  f64,        // and gains nothing when it leaves the ground slower than wished by so much
	lean:    [2]f64,     // radians the chassis leans forward, at the same speeds as `air`: so the hips push it on
	sway:    f64,        // metres a second from side to side
	beside:  f64,        // how far a foot stays on its own side of the middle, metres
	matches: f64,        // the part of the ground's speed the foot has when it comes down
	swings:  f64,        // how fast the swinging leg's hip comes back to its curve: radians a second for each radian
	most:    f64,        // and with how much torque at most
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
	short:   f64,        // metres a second it is too slow upwards when it leaves the ground
	speed:   f64,        // the wished one, after `gaining`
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

// Whether it should run now. It begins on one leg, when the other has just left the ground.
@(private)
starts_to_run :: proc "contextless" (m: ^Machine, d: ^Design, f: ^Feel, wish: Wish) -> bool {
	g := &m.gait
	if wish.run <= 0 || !g.walks || !g.off || g.down || g.speed.x < d.run.from || g.time > 0.25 do return false
	m.run = {runs = true, leg = g.stance, on = true, speed = g.speed.x, ground = f.ankles[g.stance].z, swung = g.time - g.began}
	m.run.from = g.from - f.at + f.speed * m.run.swung
	m.run.time = g.time
	return true
}

@(private)
run :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, wish: Wish, dt: f64, metre: f32) -> (poses: [LEGS]Pose) {
	TWIST, TWIST_BACK, PIVOT :: 250, 1500, 90
	LAG :: 0.045
	r, g := &m.run, &m.gait
	ahead := [3]f64{g.heading.x, g.heading.y, 0}
	left := [3]f64{-g.heading.y, g.heading.x, 0}
	want := d.gait.forward + (d.run.fastest - d.gait.forward) * clamp(wish.run, 0, 1) if wish.run > 0 else clamp(wish.move.x, 0, 1) * d.gait.forward
	want = max(want, d.run.until - 0.1)
	r.speed += clamp(want - r.speed, -d.run.braking * dt, d.run.gaining * dt)
	part := clamp((r.speed - d.run.from) / max(d.run.fastest - d.run.from, 0.1), 0, 1)
	lean := math.lerp(d.run.lean[0], d.run.lean[1], part)
	air := math.lerp(d.run.air[0], d.run.air[1], part)

	r.time += dt
	r.swung += dt
	leg := &m.power.legs[r.leg]
	spring := d.power.spring * (leg.rod - leg.length)
	if r.on {
		r.pressed |= spring > 0.5 * f.mass * GRAVITY
		r.ground = f.ankles[r.leg].z
		if r.pressed && spring < CARRIES {
			// Off the ground.
			r.from, r.swung = f.ankles[r.leg] - f.at, 0
			r.leg = 1 - r.leg
			r.on, r.pressed, r.time = false, false, 0
		}
	} else if spring > CARRIES && touches(m, w, r.leg, metre) {
		r.on, r.time = true, 0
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
		r.help = clamp(r.help + 0.5 * (GRAVITY * air / 2 - l.speed.z), -1, 1)
		r.short = max(GRAVITY * air / 2 - l.speed.z, 0)
		now = l
		next = other
	}
	side := f64(1) if next == 0 else -1
	// After standing on that leg it should go forward as fast as wished, and to the side of the other.
	// Only a little more or less than it has: a foot far behind the weight throws it forward, but not up again.
	is := linalg.dot(now.speed, ahead)
	// And only what is left of the leg's work after the leap itself.
	gains := d.run.changes * clamp(1 - r.short / d.run.enough, -1, 1)
	wants := [2]f64{clamp(r.speed, is - d.run.changes, is + gains), -side * d.run.sway}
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
		high := min(height(d, f, next, to, d.run.rod), l.at.z + up * up / (2 * GRAVITY) - r.ground)
		if i == 0 do lands = high
		falls(&l, r.ground + high)
		if i == 0 do touch = l
		foot := l.at + ahead * to.x + left * to.y - {0, 0, high}
		carried(d, f.mass, &l, foot, hips[next], linalg.length(l.at + hips[next] - foot), 1)
		end = {linalg.dot(l.speed, ahead), linalg.dot(l.speed, left)}
	}
	for &x, i in r.to[next] {
		x += clamp((wants[i] - ends[0][i]) / clamp((ends[i + 1][i] - ends[0][i]) / A_BIT, -20, -1), -0.05, 0.05)
	}
	r.to[next].x = clamp(r.to[next].x, 0, 1.1)
	r.to[next].y = clamp(r.to[next].y * side, d.run.beside, 0.6) * side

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
			pose.torque[.Sideways] = (d.run.level * f.roll + d.run.steady * f.rolling) * share + lever * load
			turns, _ := physics.state_of(w, joint_number(m, i, .Turn))
			pose.torque[.Turn] = (TWIST * f.turning - TWIST_BACK * off) * share - PIVOT * (f.turning + f64(turns.speed))
			pose.torque[.Ankle] = press * load
			slides := physics.state_of(w, joint_number(m, i, .Slide)) or_else {}
			pose.torque[.Slide] = r.help * d.joints[.Slide].motor.torque * (1 if slides.speed > 0 else -1)
			continue
		}
		// In the air. The foot goes along a curve that begins with the ground's speed and nearly ends with it.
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
				// Up at once and over the ground, down only at the end.
				b := clamp(s / 0.3, 0, 1)
				e := clamp((s - 0.6) / 0.4, 0, 1)
				over := r.ground - f.at.z + d.run.lift * b * (2 - b)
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
		pose.lift = !(i == r.leg && !r.on && (f.ankles[i].z < r.ground + 0.01 || touches(m, w, i, metre)))
		pose.order = {lock = !pose.lift, empty = 1}
	}
	if r.on do poses[r.leg].torque[.Forward] -= swinging
	return
}
