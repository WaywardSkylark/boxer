// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// What the pilot gives: two sticks, a load button and two triggers.
Wish :: struct {
	move:    [2]f64,      // forward and left, -1 to 1 each: speed over the ground
	look:    [2]f64,      // turning left, and nose down, -1 to 1 each
	load:    f64,         // hold to load the legs, let go to jump
	side:    [LEGS]f64,   // extra effort on the left and right, 0 to 1
	run:     f64,         // 0 to 1: from walking as fast as it can to running as fast as it can
}

Gait_Def :: struct {
	forward, aside: f64,       // metres a second at a full stick
	back:           f64,       // the same backwards
	turning:        f64,       // radians a second at a full stick,
	pull:           f64,       // but at speed only so much that it pulls sideways with this: metres a second squared
	gaining:        f64,       // how fast the wished speed may change, metres a second squared, and the turning, radians a second squared
	carries:        f64,       // the leg motor's part of its force that always helps to carry
	lifts:          f64,       // how much of the rest it uses for each metre the leg is too short
	sway:           f64,       // metres a second from side to side at the end of a step, in place
	slim:           f64,       // the part of it that is gone at full speed: a wide step twists the chassis
	braking:        f64,       // ordinary deceleration towards zero, m/s²
	firm_braking:   f64,       // on straight release, m/s². Zero disables it.
	brake_from:     f64,       // minimum speed at release, m/s
	brake_ease:     f64,       // start reducing the extra braking here, m/s
	brake_grade:    f64,       // maximum rise per metre for a timed landing on a slope
	brake_end:      f64,       // back to ordinary braking here, m/s
	brake_grip:     f64,       // shear / normal load demonstrated on the ground
	step_speed:     f64,       // approach speeds in metres a second
	uphill, downhill: f64,
	step_grade:      f64,      // maximum absolute rise per metre on either tread
	step_min, step_max: f64,   // range of riser heights in metres
	up_grade, down_grade: f64, // slow above this rise or fall per metre
	fill_grade:     f64,       // above this grade help a short leg with air
	fill_rod, refill_rod: f64, // below these lengths on landing and transfer
	lift:           f64,       // how high a foot goes over the ground
	rod:            f64,       // how far the rods should be out while walking in place
	strides:        f64,       // and how much further at full speed: a long step loses more height
	tall:           f64,       // with knees: from hip to ankle while it walks,
	beat:           f64,       // seconds for a step,
	apart:          f64,       // each foot's distance from the middle, 0: right under the hips,
	slides:         f64,       // and metres the standing foot may slide in a step before it goes slower. 0: it doesn't mind
	evens:          f64,       // on knees, of what a step lacks aside the next foothold makes up for so much. 0 where the feet see to that themselves
	slant:          f64,       // on knees, seconds for a step on a slope, where a longer one rocks more and more. 0: as elsewhere
	calm:           f64,       // on knees, nodding is damped by no more than so much a second of the chassis' inertia. 0: by its weight only
}

// What the control remembers. Plain values, part of the machine.
Gait :: struct {
	leans:   bool,             // before the first step
	walks:   bool,
	stance:  int,              // the leg that carries
	time:    f64,              // since it began to
	rises:   bool,             // the body has been at its lowest
	rest:    f64,              // seconds until then
	late:    f64,              // since the other foot should be down
	off:     bool,             // the other foot has left the ground,
	began:   f64,              // at this time
	from:    [3]f64,           // and here
	aims:    bool,
	to:      [3]f64,           // where it should press on the ground again
	down:    bool,             // and is back on it
	prime:   bool,             // one more tick of air under a short uphill landing
	step_up: bool,             // the other foot must still clear the riser
	calm:    f64,              // 0 to 1: grows while it treads in place to stand
	last:    bool,             // this step ends in standing
	over:    f64,              // how far to the left of the middle the weight was then, metres. From there it goes there slowly
	speed:   [2]f64,           // the wished one, forward and left, after `gaining`
	heading: [2]f64,           // where the chassis should look
	turning: f64,              // and how fast that turns left, radians a second, after `gaining`
	started: bool,
	was:     [2][2]f64,        // the middle of both feet when they last came down, the newest first,
	leaves:  f64,              // and how much further right than planned a foot has to come down for the wished way aside, metres
	grip_time: f64,           // how long to trust the last loaded contact, seconds
	braking: bool,             // released at speed on a straight course
	careful: f64,              // with knees: no faster than this since a foot slid, metres a second. 0: it hasn't
	slides:  f64,              // and so many metres the standing one has slid in this step
	slid:    f64,              // and in the step before
}

// What the control did in the last step, for looking at it.
Record :: struct {
	foothold: [LEGS][3]f64,    // where the swinging foot should come down
	stands:   [LEGS]bool,
	load:     [LEGS]f64,       // newton along each leg
	carries:  [LEGS]f64,       // the share of the weight each leg should have,
	press:    [2]f64,          // and how far ahead and left of the ankle it should press, metres. Of machines with knees that walk
}

steer :: proc(m: ^Machine, w: ^physics.World, d: ^Design, wish: Wish, dt: f64, metre: f32) -> (poses: [LEGS]Pose) {
	LEAN :: 0.6         // seconds, to stand on one foot and back
	START :: 0.08       // metres beside the foot
	CALM :: 0.1         // metres a second
	if d.placed.high > 0 do return placed(m, w, d, wish, dt, metre)
	f := feel(m, w, d, metre)
	if d.shaft.watts > 0 do return walks_cranked(m, w, d, &f, wish, dt, metre)
	if .Knee in d.has do return pace(m, w, d, &f, wish, clock_beat(d, &m.gait), dt, metre)
	g := &m.gait
	if !g.started do g.started, g.heading = true, f.forward.xy

	for &load, i in m.record.load {
		leg := m.power.legs[i]
		slide := physics.state_of(w, joint_number(m, i, .Slide)) or_else {}
		load = d.power.spring * (leg.rod - leg.length) + f64(slide.motor / metre)
		m.record.stands[i] = load > CARRIES
	}
	if loading(m, w, d, wish, dt, metre, &f, &poses) do return
	if !g.walks {
		m.assist = {}
		m.bound = {}
		still := wish.move == 0 && wish.look.x == 0
		// Nor while it still bounces from a landing.
		carried := (m.record.load[0] + m.record.load[1]) / (f.mass * GRAVITY)
		going := f.at + f.speed * math.sqrt(max(f.at.z - min(f.ankles[0].z, f.ankles[1].z), 0.5) / GRAVITY)
		if foot, falls := tips(d, &f, going); falls && carried > 0.5 {
			begin(g, &f, foot)
			return walk(m, w, d, &f, still, still, dt, metre)
		}
		if still || !g.leans && (linalg.length(f.speed) > CALM || abs(carried - 1) > 0.2) {
			g.time += dt
			g.leans = false
			return stand(m, w, d, metre, g.over * (1 - eased(g.time / LEAN)))
		}
		// First the weight goes over one foot, nearly: from there it falls to the other side by itself.
		if !g.leans do g.leans, g.time, g.stance = true, 0, 0 if m.record.load[0] > m.record.load[1] else 1
		side := f64(1) if g.stance == 0 else -1
		half := linalg.dot(f.ankles[0] - f.ankles[1], f.left) / 2
		over := half - START
		is := linalg.dot(going - (f.ankles[0] + f.ankles[1]) / 2, f.left) * side
		g.time += dt
		if is < over - 0.02 do return stand(m, w, d, metre, over * side * eased(g.time / LEAN))
		begin(g, &f, g.stance)
	}
	return bounding(m, w, d, &f, wish, dt, metre)
}

@(private)
stride :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, asked: Wish, dt: f64, metre: f32) -> [LEGS]Pose {
	g := &m.gait
	wish := paced(m, w, d, f, asked, dt, metre)
	if m.run.runs || starts_to_run(m, w, d, f, wish, dt, metre) {
		if running, runs := run(m, w, d, f, wish, dt, metre); runs do return running
	}
	turns := clamp(wish.look.x, -1, 1) * min(d.gait.turning, d.gait.pull / max(abs(g.speed.x), 0.1))
	g.turning += clamp(turns - g.turning, -d.gait.gaining * dt, d.gait.gaining * dt)
	g.heading = turned(g.heading, g.turning * dt)
	want := [2]f64{clamp(wish.move.x, -1, 1) * (d.gait.forward if wish.move.x > 0 else d.gait.back), clamp(wish.move.y, -1, 1) * d.gait.aside}
	requested := want.x
	// Share the look ahead between climbs, descents and risers. A
	// descent needs an extra stride in reserve for the longer drop.
	if want.x > min(d.gait.step_speed, d.gait.uphill, d.gait.downhill) {
		foot := f.ankles[g.stance]
		low, base, found_base := surface_under(m, w, foot, 0, metre)
		on_tread := found_base && tread(d, low)
		for distance in ([5]f64{0.5, 1.6, 2.8, 3.6, 4.0}) {
			sample := foot + f.forward * distance
			sample.z += 0.25
			grade, z, found := surface_under(m, w, sample, 0, metre, 1.5)
			if !found do continue
			// Use the downhill stride when descending towards a step.
			// On a rising or crosswise approach shorten the step down.
			rise := linalg.dot(grade, f.forward)
			if on_tread && tread(d, grade) {
				delta := step_height(m, w, foot, sample, low, grade, base, z, metre)
				if -delta > d.gait.step_min && -delta < d.gait.step_max {
					down := min(linalg.dot(low, f.forward), rise) < -abs(linalg.dot(low + grade, f.left)) / 2
					want.x = min(want.x, d.gait.downhill if low == 0 && grade == 0 || down else d.gait.step_speed)
					break
				}
				if distance <= 3.6 && delta > d.gait.step_min && delta < d.gait.step_max {
					down := linalg.dot(low, f.forward) < -abs(linalg.dot(low, f.left))
					want.x = min(want.x, d.gait.downhill if down else d.gait.step_speed)
					break
				}
			}
			if rise < -max(d.gait.down_grade, abs(linalg.dot(grade, f.left))) do want.x = min(want.x, d.gait.downhill)
			if distance <= 2.8 && rise > d.gait.up_grade do want.x = min(want.x, d.gait.uphill)
		}
	}
	// At 2 m/s the ordinary 0.5 m/s² takes four metres before the last step.
	// Only brake harder straight ahead, with enough grip under the stance foot.
	// Ease back as the steps shorten so a long braking stride cannot tip us
	// while the other foot is coming to rest.
	straight := g.speed.y == 0 && abs(g.turning) < 0.1
	fast := d.gait.firm_braking > d.gait.braking && g.speed.x >= d.gait.brake_from
	g.grip_time = max(0, g.grip_time - dt)
	if (g.braking || fast) && straight && holds(m, w, g.stance, metre, d.gait.brake_grip) {
		g.grip_time = 0.55 // one stride
	}
	if want != 0 || wish.look.x != 0 || g.grip_time == 0 || g.speed.x <= d.gait.brake_end {
		g.braking = false
	} else if fast && straight {
		g.braking = true
	}
	for &v, i in g.speed {
		most := (d.gait.braking if v * (want[i] - v) < 0 else d.gait.gaining) * dt
		// A shorter stride also shortens the rod the leg aims for.
		// On a partial slowdown ease that change so the spring can
		// keep lifting the weight into the next step. Leave the full
		// braking rate available for a stop or an obstacle ahead.
		if i == 0 && want.x == requested && requested > 0 && requested < v {
			rate := d.gait.braking
			// In a bend the outside leg also has to turn the weight.
			// Change pace no faster than when gaining speed there.
			if g.turning != 0 do rate = min(rate, d.gait.gaining)
			floor := d.gait.brake_from if g.turning != 0 else d.gait.brake_ease
			most = min(most, rate * max(v / d.gait.forward, floor / d.gait.forward) * dt)
		}
		if i == 0 && g.braking {
			part := (v - d.gait.brake_end) / max(d.gait.brake_ease - d.gait.brake_end, 0.001)
			most = math.lerp(d.gait.braking, d.gait.firm_braking, clamp(part, 0, 1)) * dt
		}
		v += clamp(want[i] - v, -most, most)
	}
	released := want == 0 && wish.look.x == 0
	return walk(m, w, d, f, g.speed == 0 && g.turning == 0, released, dt, metre)
}

// Count only a force the ground has actually supplied. A lightly grazing
// toe or contact between two machine parts says nothing about the surface.
@(private = "file")
holds :: proc(m: ^Machine, w: ^physics.World, leg: int, metre: f32, grip: f64) -> bool {
	foot, _ := physics.find(w, body_number(m, leg, .Foot))
	contacts: [16]physics.Pressing
	n := physics.pressing(w, foot, contacts[:])
	for p in contacts[:min(n, len(contacts))] {
		if p.push < 300 * metre || linalg.length(p.rub) < f32(grip) * p.push do continue
		id, _ := physics.number_of(w, p.other)
		if id < m.first || id >= m.first + BODIES do return true
	}
	return false
}

// From standing into the first step, on this foot.
@(private = "file")
begin :: proc "contextless" (g: ^Gait, f: ^Feel, stance: int) {
	g^ = {started = true, walks = true, off = true, stance = stance, from = f.ankles[1 - stance], heading = f.forward.xy}
}

// Whether it falls when it goes on standing: the weight goes to a point beside the feet. Then it has to step there, and this is
// the foot to do it on.
@(private)
tips :: proc "contextless" (d: ^Design, f: ^Feel, going: [3]f64) -> (stance: int, falls: bool) {
	NEAR :: 0.05         // metres inside the foot
	middle := (f.ankles[0] + f.ankles[1]) / 2
	half := linalg.dot(f.ankles[0] - middle, f.left)
	aside, ahead := linalg.dot(going - middle, f.left), linalg.dot(going - middle, f.forward) - d.parts[.Foot].middle.x
	falls = abs(aside) > half - NEAR || abs(ahead) > d.parts[.Foot].half.x + NEAR
	// The foot on that side goes further out, as long as the weight isn't over it already.
	is := linalg.dot(f.at - middle, f.left)
	left := aside > 0
	if abs(is) < half / 2 || (is > 0) != left do left = !left
	return 0 if left else 1, falls
}

@(private = "file")
walk :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, still, released: bool, dt: f64, metre: f32) -> (poses: [LEGS]Pose) {
	LEVEL, STEADY :: 11300, 4100           // the chassis over the standing leg: newton metres for each radian, and for each radian a second
	TWIST, TWIST_BACK :: 250, 1500         // the same around the upright
	PIVOT :: 90                            // against a foot that spins on the ground: newton metres for each radian a second
	OVER :: 1.13                           // how much faster it is at the end of a step than in its middle
	STEP :: 0.55                           // seconds, about
	BESIDE :: 0.21                         // metres between the feet, at least
	LAG :: 0.045                          // seconds a joint's motor is behind where it is sent
	EARLY :: 0.038                         // seconds the foot is down before the weight comes
	// shortcut: on wet ground (0.25) about 1 stop in 200 still ends in a fall while it treads in place, better footholds sideways when that matters
	QUIET :: 0.28                          // the sway that puts the feet as far apart as the hips,
	CALMS :: 1.5                           // and the seconds it takes to get there
	SETTLED :: 0.9                         // how much of that has to be over: braking still shakes it
	WIDTH :: 0.18                          // metres its feet may then be closer or further apart than the hips
	SLOW :: 0.35                           // metres a second it can stop from without a step
	LATE :: 0.11                           // seconds the old leg may still carry
	g := &m.gait
	taut: [LEGS]f64          // the springs' part of the load, the rest is the motor's
	for &t, i in taut do t = d.power.spring * (m.power.legs[i].rod - m.power.legs[i].length)
	g.time += dt
	// The step ends when the other foot is on the ground, not when the time is over.
	if g.down {
		if still && g.last {
			g.walks, g.down, g.last, g.time = false, false, false, 0
			g.over = linalg.dot(f.at + f.speed * math.sqrt(max(f.at.z - f.ankles[0].z, 0.5) / GRAVITY) - (f.ankles[0] + f.ankles[1]) / 2, f.left)
			return stand(m, w, d, metre, g.over)
		}
		g.stance = 1 - g.stance
		g.time, g.began, g.late, g.down, g.off, g.rises, g.aims = 0, 0, 0, false, false, false, false
	}
	other := 1 - g.stance
	if !g.off {
		g.off = taut[other] < CARRIES || g.time > LATE
		g.began, g.from = g.time, f.ankles[other]
	}
	side := f64(1) if g.stance == 0 else -1          // of the standing foot: 1 is left
	ahead := [3]f64{g.heading.x, g.heading.y, 0}
	left := [3]f64{-g.heading.y, g.heading.x, 0}

	// Where the weight is when the next foot should come down, and the foothold for the step after that.
	middle := d.parts[.Foot].middle.x
	fast := linalg.dot(f.speed, ahead) - OVER * g.speed.x
	reach := d.parts[.Foot].half.x - d.parts[.Foot].half.z
	press := clamp(middle + 0.32 * fast, middle - reach, middle + reach)
	foot := f.ankles[g.stance]
	b := Weight{at = f.at, speed = f.settles, mass = f.mass, reach = f.at.z - f.middle.z + d.ankle + d.power.stroke, helps = helps(d, m.power.legs[g.stance].rod, g.speed.x)}
	prop :: proc "contextless" (d: ^Design, f: ^Feel, ankle, ahead: [3]f64, press, load: f64) -> Prop {
		foot := ankle + ahead * press
		return {foot = foot, rest = linalg.length(f.at - foot) + load / d.power.spring, set = true}
	}
	stands := prop(d, f, foot, ahead, press, taut[g.stance])
	before := prop(d, f, f.ankles[other], ahead, press, taut[other])
	g.rises |= g.off && f.speed.z > 0 && m.record.load[g.stance] > LOW * f.mass * GRAVITY
	// A braking stride can flatten the bounce until the predicted crest
	// disappears. Finish the stride on time instead of lifting the foot
	// again to chase a later crest. On gentle slopes the body can still
	// outrun the feet after the speed request reaches zero. Keep the
	// limit through the first half of settling there. A slow release can
	// cross the easing speed midway through this swing. Use the speed
	// at normal touchdown so the foot never starts chasing a later crest.
	limit := 1.5
	remaining := max(0, STEP - g.time)
	slow_at_landing := g.speed.x - remaining * d.gait.braking < d.gait.brake_ease
	if released && slow_at_landing && g.calm < 0.5 && g.speed.y == 0 && g.turning == 0 {
		ground, _ := incline(m, w, foot, 0, metre)
		shallow := linalg.dot(ground, ground) <= d.gait.brake_grade * d.gait.brake_grade
		if shallow && (ground != 0 || g.braking && g.speed.x < d.gait.brake_ease) do limit = remaining
	}
	rest := bounce(d, &b, stands, before, 0 if g.off else LATE - g.time, g.rises, limit)
	g.rest = rest
	if rest == 0 && g.off do g.late += dt
	b.helps = helps(d, d.gait.rod, g.speed.x)
	if !g.aims do g.aims, g.to = true, {b.at.x, b.at.y, foot.z} + ahead * (0.2 * g.speed.x) + left * (-side * d.apart)
	// By the end of that step it looks further round.
	then := turned(g.heading, g.turning * (rest + STEP))
	on, over := [3]f64{then.x, then.y, 0}, [3]f64{-then.y, then.x, 0}
	g.to.z = foot.z
	grade, height := incline(m, w, g.to, rest, metre)
	// On a steep descent keep the swing level until the heel has cleared
	// the crest. The usual late extension then finds the lower ground.
	if !tread(d, grade) && linalg.dot(grade, ahead) < -abs(linalg.dot(grade, left)) do grade = {}
	if grade != 0 {
		z := height + d.parts[.Foot].half.z - d.parts[.Foot].middle.z - d.ankle
		// Don't pull the toe down early when the far tread is lower.
		if !tread(d, grade) || z > foot.z - d.gait.step_max / 2 do g.to.z = z
	}
	slow := still && abs(linalg.dot(b.speed, ahead)) < SLOW
	g.calm = min(g.calm + dt / CALMS, 1) if slow else 0
	sway := side * math.lerp(sways(d, g.speed.x), QUIET, g.calm)
	g.to = foothold(d, b, stands, LATE, g.to, on, over, {OVER * g.speed.x, g.speed.y + sway}, -side * BESIDE, grade)
	riser := tread(d, grade) && step_around_edge(m, w, d, &g.to, foot, ahead, rest, metre)
	to := g.to - ahead * middle
	to.z -= middle * linalg.dot(grade, ahead)
	// It can stand when the weight comes to rest in the middle between both feet, about as far apart as the hips are. Until
	// that is so it steps on, in place.
	going := b.at - foot + b.speed * math.sqrt(max(b.at.z - foot.z, 0.5) / GRAVITY)
	width := -2 * side * linalg.dot(going, left)
	g.last = g.calm > SETTLED && abs(width - 2 * d.apart) < WIDTH
	if g.last do to = foot + ahead * clamp(2 * (linalg.dot(going, ahead) - middle), -0.12, 0.12) - left * (side * width)
	m.record.foothold[other] = to

	// How far the chassis is turned from where it should look.
	off := linalg.dot(ahead, f.left)

	all := max(m.record.load[0], 0) + max(m.record.load[1], 0)
	// Take the landing request before the new swing can clear it.
	prime := g.prime
	for &pose, leg in poses {
		load := max(m.record.load[leg], 0)
		share := load / max(all, CARRIES)
		if leg == other && g.off {
			after := g.time - g.began + LAG
			part := clamp(after / max(after + rest - EARLY - LAG, 0.1), 0, 1)
			smooth := part * part * (3 - 2 * part)
			at := g.from + (to - g.from) * smooth
			// Up at once, or the toes drag along the ground, and down only at the end.
			half := (2 * part - 1) * (2 * part - 1)
			at.z = to.z + (g.from.z - to.z) * (1 - smooth) + d.gait.lift * (1 - half * half)
			// Too early on the ground is a step too short, too late one that falls: then it reaches down.
			// Raise the leading foot before reaching the step. The trailing
			// toe starts next to the wall and must clear it even sooner.
			trailing := g.step_up && tread(d, grade) && foot.z - g.from.z > 0.04
			if riser do at.z += 0.05 * (1 - half * half) + (to.z - foot.z) * (1 - smooth) * min(part * 3, 1)
			if trailing do at.z += (foot.z - g.from.z) * (1 - smooth) * min(part * 4, 1)
			at.z -= g.late * 2
			pose.speed = 12
			pose.at = reaching(d, f, leg, at, off + g.turning * (rest + STEP / 2))
			if riser || trailing do pose.at[.Ankle] -= 0.5 * clamp((0.8 - part) * 3, 0, 1)
			if grade != 0 do pose.at[.Ankle] -= math.atan(linalg.dot(grade, ahead))
			// Locked when the weight comes down on it: longer than at the first touch, and that is the height of the next step.
			g.down = part > 0.8 && (f.speed.z <= 0 || g.late > 0.1) && touches(m, w, leg, metre)
			if g.down do g.step_up = riser
			pose.lift = !g.down
			pose.order = {lock = g.down, empty = 1}
			g.prime = false
			// Climbing steals spring travel on each transfer. Put air
			// behind the piston only once the new foot has support.
			if g.down && (riser || linalg.dot(grade, ahead) > d.gait.fill_grade) && to.z - foot.z > d.gait.step_min && m.power.legs[leg].rod < d.gait.fill_rod {
				g.prime = true
				pose.order = {fill = 1}
			}
			continue
		}
		// A leg on the ground: its hip holds the chassis, its ankle shifts the weight along the foot.
		slides := physics.state_of(w, joint_number(m, leg, .Slide)) or_else {}
		pose.speed = 3
		pose.order.lock = true
		if prime && leg == g.stance && g.time == 0 && foot.z > f.ankles[other].z + 0.04 && m.power.legs[leg].rod < d.gait.refill_rod {
			pose.order = {fill = 1}
		}
		pose.free = {.Forward, .Ankle, .Sideways, .Turn}
		// The push of the ground should go through the middle of all mass. The hips lie lower, and on one leg the rest of the
		// machine hangs on this hip from the side.
		hip := f.middle + f.axes[1] * (d.apart if leg == 0 else -d.apart) + f.axes[2] * d.hip
		ankle := f.ankles[leg]
		above := (hip.z - ankle.z) / max(f.at.z - ankle.z, 0.5)
		lever := linalg.dot(hip - ankle, f.left) - linalg.dot(f.at - ankle, f.left) * above
		under := ankle + ahead * press
		tips := linalg.dot(f.middle - under, f.forward) - linalg.dot(f.at - under, f.forward) * (f.middle.z - ankle.z) / max(f.at.z - ankle.z, 0.5)
		pose.torque[.Forward] = (LEVEL * f.pitch + STEADY * f.pitching) * share - tips * load
		pose.torque[.Sideways] = (LEVEL * f.roll + STEADY * f.rolling) * share + lever * load
		// How fast the foot itself spins on the ground. It may stand on little more than a point: then this gives way.
		turns, _ := physics.state_of(w, joint_number(m, leg, .Turn))
		pose.torque[.Turn] = (TWIST * f.turning - TWIST_BACK * off) * share - PIVOT * (f.turning + f64(turns.speed))
		pose.torque[.Ankle] = press * load
		pose.free += {.Slide}
		pose.torque[.Slide] = helps(d, m.power.legs[leg].rod, g.speed.x)[int(slides.speed > 0)]
	}
	return
}

// The leg's motor carries a part of the weight, so that little is left in the spring when the leg is lifted: that would be lost.
// Each bounce loses some anyway. More push on the way up than on the way down brings it back.
@(private)
helps :: proc "contextless" (d: ^Design, rod, speed: f64) -> [2]f64 {
	most := d.joints[.Slide].motor.torque
	wished := d.gait.rod + d.gait.strides * min(abs(speed) / d.gait.forward, 1)
	more := clamp(d.gait.lifts * (wished - rod), -1, 1) * (1 - d.gait.carries) * most
	return {d.gait.carries * most - more, d.gait.carries * most + more}
}

@(private = "file")
sways :: proc "contextless" (d: ^Design, speed: f64) -> f64 {return d.gait.sway * (1 - d.gait.slim * min(abs(speed) / d.gait.forward, 1))}

@(private)
touches :: proc(m: ^Machine, w: ^physics.World, leg: int, metre: f32) -> bool {
	found: [8]physics.Touching
	foot, _ := physics.find(w, body_number(m, leg, .Foot))
	count := physics.touching(w, foot, found[:])
	for touch in found[:min(count, len(found))] {
		number, _ := physics.number_of(w, touch.other)
		own := number >= m.first && number < m.first + BODIES      // the foot lies at its own leg
		if !own && touch.gap < 0.005 * metre do return true
	}
	return false
}

// The joints that bring this leg's ankle to a point, with the foot level.
@(private)
reaching :: proc(d: ^Design, f: ^Feel, leg: int, to: [3]f64, turn: f64) -> (at: [Joint]f64) {
	hip := f.middle + f.axes[1] * (d.apart if leg == 0 else -d.apart) + f.axes[2] * d.hip
	r := to - hip
	v := [3]f64{linalg.dot(r, f.axes[0]), linalg.dot(r, f.axes[1]), linalg.dot(r, f.axes[2])}
	at[.Turn] = clamp(turn, d.joints[.Turn].low, d.joints[.Turn].high)
	// Sideways first, so that what is left lies in the plane the turned leg swings in.
	aside := v.x * tangent(at[.Turn])
	down := math.sqrt(max(v.y * v.y + v.z * v.z - aside * aside, 0.01))
	at[.Sideways] = math.atan2(v.z, v.y) - math.atan2(-down, aside)
	if at[.Sideways] > math.PI do at[.Sideways] -= 2 * math.PI
	if at[.Sideways] < -math.PI do at[.Sideways] += 2 * math.PI
	back := -math.sqrt(v.x * v.x + aside * aside) * (1 if v.x >= 0 else -1)
	at[.Forward] = math.atan2(back, down - d.hip)
	at[.Slide] = clamp(math.sqrt(back * back + (down - d.hip) * (down - d.hip)) - d.ankle, 0, d.power.stroke)
	at[.Ankle] = -(f.pitch + at[.Forward])
	if .Knee in d.has do bend(d, math.sqrt(back * back + (down - d.hip) * (down - d.hip)), f.pitch, &at)
	return
}

// From 0 to 1, slow at both ends.
@(private)
eased :: proc "contextless" (part: f64) -> f64 {
	p := clamp(part, 0, 1)
	return p * p * (3 - 2 * p)
}
// A level direction, turned to the left by up to about half a radian. The system's own sine differs between Linux and Windows.
@(private)
turned :: proc "contextless" (v: [2]f64, left: f64) -> [2]f64 {return linalg.normalize(v + tangent(left) * [2]f64{-v.y, v.x})}
// Of small angles, up to about 0.6.
@(private = "file")
tangent :: proc "contextless" (x: f64) -> f64 {return x * (1 + x * x / 3 + 2 * x * x * x * x / 15)}

// Local plane at the pad centre. A moving support advects the plane
// until the predicted landing. Re-sample each tick as the target moves.
// Retry past our own leg and sole without stepping through other bodies.
// That passes three parts at most, and not two that overlap: with `group` none of its bodies counts.
@(private)
incline :: proc(m: ^Machine, w: ^physics.World, at: [3]f64, rest: f64, metre: f32) -> (grade: [3]f64, height: f64) {
	grade, height, _ = surface_under(m, w, at, rest, metre)
	return
}

@(private)
surface_under :: proc(m: ^Machine, w: ^physics.World, at: [3]f64, rest: f64, metre: f32, depth: f32 = 1, group: [2]u64 = 0) -> (grade: [3]f64, height: f64, ok: bool) {
	from := [3]f32{f32(at.x), f32(at.y), f32(at.z + 0.35)} * metre
	skip: physics.Handle
	for _ in 0 ..< 3 {
		hit, found := physics.ray(w, from, {0, 0, -metre * depth}, skip, group)
		if !found do return
		id, _ := physics.number_of(w, hit.body)
		if id >= m.first && id < m.first + BODIES {
			skip = hit.body
			from.z = hit.at.z
			continue
		}
		if hit.normal.z < 0.8 do return
		ok = true
		if hit.normal.z < 0.999999 do grade = {-f64(hit.normal.x / hit.normal.z), -f64(hit.normal.y / hit.normal.z), 0}
		v, _ := physics.speed_at(w, hit.body, hit.at)
		height = (f64(hit.at.z) + (f64(v.z) - grade.x * f64(v.x) - grade.y * f64(v.y)) * rest) / f64(metre)
		return
	}
	return
}

@(private)
tread :: proc "contextless" (d: ^Design, grade: [3]f64) -> bool {
	return linalg.dot(grade, grade) <= d.gait.step_grade * d.gait.step_grade
}

// Compare the two planes at the edge. For parallel treads the difference
// is the same everywhere. If they tilt differently, narrow the interval
// so a continuous change of slope cannot look like a step.
@(private)
step_height :: proc(m: ^Machine, w: ^physics.World, from, to, low, high: [3]f64, base, top: f64, metre: f32) -> f64 {
	a, b := from, to
	for _ in 0 ..< 4 {
		if abs(linalg.dot(high - low, b - a)) < 0.02 do break
		mid := (a + b) / 2
		_, z, found := surface_under(m, w, mid, 0, metre)
		if !found do return 0
		if abs(z - base - linalg.dot(low, mid - from)) < 0.005 do a = mid
		else do b = mid
	}
	edge := (a + b) / 2
	return top - base - linalg.dot(low, edge - from) - linalg.dot(high, to - edge)
}

// Try the predicted centre first. When one end hangs over a riser,
// try nearer places on either side, preserving the lateral balance.
@(private)
step_around_edge :: proc(m: ^Machine, w: ^physics.World, d: ^Design, target: ^[3]f64, foot, ahead: [3]f64, rest: f64, metre: f32) -> bool {
	low, base, found := surface_under(m, w, foot, 0, metre)
	if !found || !tread(d, low) do return false
	margin := d.parts[.Foot].half.x * 1.1 // leave a tenth beyond each end
	for offset in ([9]f64{0, -0.09, 0.09, -0.18, 0.18, -0.27, 0.27, -0.36, 0.36}) {
		at := target^ + ahead * offset
		rear, back, heel := surface_under(m, w, at - ahead * margin, rest, metre)
		high, front, toe := surface_under(m, w, at + ahead * margin, rest, metre)
		if !heel || !toe || !tread(d, rear) || !tread(d, high) do return false
		front -= margin * linalg.dot(high, ahead)
		back += margin * linalg.dot(rear, ahead)
		delta := step_height(m, w, foot, at, low, high, base, front, metre)
		if delta < -d.gait.step_min do return false
		if abs(front - back) >= 0.005 do continue
		if delta >= d.gait.step_max do return false
		target.xy = at.xy
		if delta <= d.gait.step_min do return false
		target.z = foot.z + front - base
		return true
	}
	return false
}
