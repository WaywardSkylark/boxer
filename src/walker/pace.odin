// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Seconds until the foot in the air should come down, and for a whole step at the present pace.
Beat :: struct {left, whole: f64}
// By the clock: every step as long as the design says.
@(private)
clock_beat :: proc "contextless" (d: ^Design, g: ^Gait) -> Beat {return {d.gait.beat - (g.time if g.walks else 0), d.gait.beat}}

// Walking on knees. The legs hold the hips at one height, so the weight moves like a pendulum upside down with a level path. Of its
// place and speed only one sum grows by itself: `at + speed / rate`, the point where a foot would bring it to rest. The next foot
// comes down at a distance from that point which makes the following step as long as wished.
// After Englsberger, Ott, Albu-Schäffer: Three-Dimensional Bipedal Walking Control Based on Divergent Component of Motion, 2015,
// and Khadiv and others: Step Timing Adjustment, arXiv 1610.02377. The time of a step stays the same here.
// `beat` is the time of this step: a clock's, or that of a crank which turns with the step.
@(private)
pace :: proc(m: ^Machine, w: ^physics.World, base: ^Design, f: ^Feel, input: Wish, beat: Beat, dt: f64, metre: f32) -> (poses: [LEGS]Pose) {
	LEVEL, STEADY :: 19, 7                 // the chassis over the standing leg: newton metres a kilogram for each radian, and for each radian a second
	TWIST, TWIST_BACK :: 0.42, 2.5         // the same around the upright
	LATE :: 0.3                            // seconds a foot may look for the ground
	LAG :: 0.045                           // seconds a joint's motor is behind where it is sent
	SLOWER, SLOWEST :: 0.7, 0.2            // where a foot slides it goes on with this part of its speed, but no slower than so many metres a second
	TRIES :: 0.02                          // and gains so much of it a second
	SLIPS, EASES :: 0.2, 0.6               // at so many metres a second of sliding the hip gives up this part of its torque, or it throws the foot further out
	BEARS :: 0.4                           // under this part of its share a foot gets less of the hip's torque: just come down it would be thrown aside, and the machine falls
	ACROSS :: 0.03                         // metres of rise a metre from where a flat foot stands on its upper edge only
	LEVELS :: 0.001                        // metres of difference in height that still are level ground
	GAP :: 0.05                            // metres between two soles, at least
	beat := beat
	if m.gait.walks && base.gait.slant > 0 {
		if leans, _, stood := surface_under(m, w, f.ankles[m.gait.stance], 0, metre, group = {m.first, m.first + BODIES}); stood {
			sooner := (base.gait.beat - base.gait.slant) * min(linalg.length(leans.xy) / ACROSS, 1)
			beat.left, beat.whole = beat.left - sooner, beat.whole - sooner
		}
	}
	// In a step shorter than this the foot goes on evenly and starts sooner: its fastest moment would be too much for the hip.
	hurry := clamp((0.36 - beat.whole) / 0.04, 0, 1)
	both := 0.08 - 0.016 * hurry           // seconds on both feet
	g := &m.gait
	if !g.started do g.started, g.heading = true, f.forward.xy
	pressed: [LEGS][3]f64
	for &load, i in m.record.load {
		load, pressed[i] = on_foot(m, w, i, metre)
		m.record.stands[i] = load > CARRIES
	}

	tuned: Design
	d, wish := knee_buttons(m, base, input, dt, &tuned)
	want := [2]f64{clamp(wish.move.x, -1, 1) * (d.gait.forward if wish.move.x > 0 else d.gait.back), clamp(wish.move.y, -1, 1) * d.gait.aside}
	turns := clamp(wish.look.x, -1, 1) * min(d.gait.turning, d.gait.pull / max(abs(g.speed.x), 0.1))
	still := want == 0 && turns == 0
	rate := math.sqrt(GRAVITY / max(f.at.z - min(f.ankles[0].z, f.ankles[1].z), 0.5))
	catch := f.at + f.settles / rate
	middle := d.parts[.Foot].middle.x
	if !g.walks {
		if off, leaps := leaps(m, w, d, base, f, metre); leaps do return off
		foot, falls := tips(d, f, catch)
		if d.shaft.watts > 0 && !falls do foot = g.stance     // the cranks wait ready for this one
		if d.gait.beat == 0 || still && !falls || !m.record.stands[0] || !m.record.stands[1] do return stand(m, w, d, metre)
		g^ = {started = true, walks = true, leans = true, stance = foot, heading = f.forward.xy}
	}
	g.time += dt
	g.turning += clamp(turns - g.turning, -d.gait.gaining * dt, d.gait.gaining * dt)
	g.heading = turned(g.heading, g.turning * dt)
	// Where a foot slides it was too fast. From there it tries again, a little at a time.
	if g.careful > 0 {
		g.careful += TRIES * dt
		if asked := linalg.length(want); asked > g.careful do want *= g.careful / asked
		if g.careful > max(d.gait.forward, d.gait.back, d.gait.aside) do g.careful = 0
	}
	eases := 1.0
	if d.gait.slides > 0 {
		was, slips := g.slides, sliding(m, w, g.stance, f.mass, metre)
		g.slides += slips * dt
		eases -= EASES * clamp(slips / SLIPS, 0, 1)
		// On dry ground one step scuffs that far now and then, on wet ground one after the other does.
		if was <= d.gait.slides && g.slides > d.gait.slides && g.slid > d.gait.slides / 2 do g.careful = max(linalg.length(g.speed) * SLOWER, SLOWEST)
	}
	for &v, i in g.speed do v += clamp(want[i] - v, -d.gait.gaining * dt, d.gait.gaining * dt)

	other := 1 - g.stance
	side := f64(1) if g.stance == 0 else -1
	ahead := [3]f64{g.heading.x, g.heading.y, 0}
	left := [3]f64{-g.heading.y, g.heading.x, 0}
	foot := f.ankles[g.stance]
	own := [2]u64{m.first, m.first + BODIES}
	leans, under, stood := surface_under(m, w, foot, 0, metre, group = own)
	// A board tips on its inner edge, as the weight is between the feet. Across a slope both stand on the upper one: a leg can't tilt its foot.
	inner := d.parts[.Foot].half.y if d.flat else 0
	rims := [LEGS]f64{-inner, inner}
	across := linalg.dot(leans, left) if stood else 0
	if d.flat {
		for &rim in rims do rim += (math.copy_sign(inner, across) - rim) * min(abs(across) / ACROSS, 1)
	}
	reach := d.parts[.Foot].half.x if d.flat else d.parts[.Foot].half.x - d.parts[.Foot].half.z

	// Where that point will be when the foot comes down, and from there the foothold.
	rest := max(beat.left - dt, 0)
	grown := growth(rate * beat.whole)
	grows := growth(rate * max(rest, 0.1))
	step := g.speed * beat.whole
	shares := rate * both / 4                               // while both feet carry, the old one still pushes it on: this part of their distance
	before := step * (1 / (grown - 1) - shares)             // it is this far ahead of a foot that comes down
	aims := middle + step.x + before.x                      // and this far ahead of the standing one at the end
	is := linalg.dot(catch - foot, ahead)
	press := clamp((aims - is * grows) / (1 - grows), middle - 0.8 * reach, middle + 0.8 * reach)
	grows = growth(rate * rest)
	end := press + (is - press) * grows
	edge := rims[g.stance]
	if m.record.stands[g.stance] do edge = clamp(linalg.dot(pressed[g.stance] - foot, left), -d.parts[.Foot].half.y, d.parts[.Foot].half.y)
	track := 2 * (d.gait.apart if d.gait.apart > 0 else d.apart)
	apart := track - side * (rims[other] - rims[g.stance])
	comes := apart * (1 / (1 + grown) + shares) + side * rims[other]      // and this far beside it, on the inside
	least := 2 * inner + GAP
	if d.toes != {} {
		// A foot that can tip sideways presses where it brings the feet as far apart as the hips.
		least = 2 * d.toes[1].y + GAP
		soon := growth(rate * max(rest, 0.1))
		edge = clamp((step.y + before.y - side * (2 * d.apart - comes) - linalg.dot(catch - foot, left) * soon) / (1 - soon), -0.8 * d.toes[1].y, 0.8 * d.toes[1].y)
	}
	if legs, leaping := leaping(m, w, d, f, {ahead, left}, catch, {before.x + middle, before.y + g.leaves - side * comes}, {step.x, side * track - step.y}, dt, metre); leaping do return legs
	aside := edge + (linalg.dot(catch - foot, left) - edge) * grows
	to := [2]f64{end - before.x - middle, aside - before.y - g.leaves - side * comes}
	if to.y * -side < least do to.y = -side * least
	g.to = foot + ahead * to.x + left * to.y
	// As much higher as the ground is there.
	grade, there, found := surface_under(m, w, g.to, rest, metre, group = own)
	if !stood || !found do grade = {}
	else if abs(there - under) > LEVELS do g.to.z += there - under
	m.record.foothold[other] = g.to

	// Out of standing the other foot pushes first, until it is as if the standing one had just come down.
	if g.leans do g.leans, g.time = -side * linalg.dot(catch - foot, left) > comes - side * (rims[0] + rims[1]), 0
	if g.last {
		// Both feet are down for good, and the weight swings back from this one. Over the middle it stands.
		g.last = still
		if off := side * linalg.dot(catch - (f.ankles[0] + f.ankles[1]) / 2, left); still && (off < 0.05 || g.time > beat.whole) {
			g^ = {started = true, heading = g.heading}
			return stand(m, w, d, metre)
		}
	}
	// First the weight goes over to the standing foot.
	if !g.off && !g.last && g.time >= both do g.off, g.began, g.from = true, g.time, f.ankles[other]
	carries := [LEGS]f64{}
	carries[g.stance] = 1
	if !g.off {
		carries[g.stance] = 0.5 + 0.5 * min(g.time / both, 1) if !g.leans else 0.1
		carries[other] = 1 - carries[g.stance]
	}
	m.record.carries, m.record.press = carries, {press, edge}
	off := linalg.dot(ahead, f.left)
	// Down a slope the front edge of a flat foot hangs lower: touching the ground midway costs the next step its strength.
	// Half of that in height is enough, all of it costs a loaded machine a quarter of its speed.
	lift := d.gait.lift
	if d.flat do lift += max(-linalg.dot(grade, ahead) * math.sign(g.speed.x), 0) * d.parts[.Foot].half.x / 2
	calm := min(STEADY, d.gait.calm * nods(d) / f.mass) if d.gait.calm > 0 else STEADY
	for &pose, leg in poses {
		if leg == other && g.off {
			part := clamp((g.time - g.began + LAG) / max(g.time - g.began + rest, 0.01), 0, 1)
			smooth := math.lerp(part * part * (3 - 2 * part), part, 0.6 * hurry)
			at := g.from + (g.to - g.from) * smooth
			half := (2 * part - 1) * (2 * part - 1)
			at.z = g.to.z + (g.from.z - g.to.z) * (1 - smooth) + lift * (1 - half * half) - max(g.time - beat.whole, 0) * 0.5
			pose.speed = 12 + 4 * hurry
			pose.at = reaching(d, f, leg, at, off + g.turning * rest)
			pose.at[.Ankle] -= linalg.dot(grade, ahead)      // toes up when it goes up; small enough to be its own angle
			if d.flat do pose.at[.Ankle] = lying(f, pose.at, grade) + sags(m, w, f, leg, grade)
			g.down = part > 0.8 && (m.record.stands[leg] || g.time > beat.whole + LATE)
			continue
		}
		pose.speed = 3
		pose.free = {.Forward, .Ankle, .Sideways, .Turn}
		share, load := carries[leg], m.record.load[leg]
		level := f.mass * share * clamp(load / max(BEARS * share * f.mass * GRAVITY, CARRIES), 0, 1)
		hip := f.middle + f.axes[1] * (d.apart if leg == 0 else -d.apart) + f.axes[2] * d.hip
		knee := f.middle + f.axes[1] * (d.apart if leg == 0 else -d.apart)
		ankle := f.ankles[leg]
		// The ground pushes through the middle of all mass.
		above := (hip.z - ankle.z) / max(f.at.z - ankle.z, 0.5)
		on := rims[leg]
		lever := linalg.dot(hip - ankle, f.left) - on - (linalg.dot(f.at - ankle, f.left) - on) * above
		under := ankle + ahead * press
		tips := linalg.dot(f.middle - under, f.forward) - linalg.dot(f.at - under, f.forward) * (f.middle.z - ankle.z) / max(f.at.z - ankle.z, 0.5)
		pose.torque[.Forward] = (LEVEL * f.pitch + calm * f.pitching) * level - tips * load
		pose.torque[.Sideways] = (LEVEL * f.roll + STEADY * f.rolling) * level + lever * load
		pose.torque[.Turn] = (TWIST * f.turning - TWIST_BACK * off) * level
		if leg == g.stance {
			pose.torque[.Sideways] *= eases
			pose.torque[.Turn] *= eases
		}
		pose.torque[.Ankle] = press * load
		length := linalg.length(knee - ankle)
		// As high over the ground in the middle: on a slope one leg is longer than the other.
		tall := d.gait.tall - m.hop.below + (linalg.dot(leans, f.middle - ankle) if stood else 0)
		up := share * (f.mass * GRAVITY + LEGS * (d.stiff * (tall - (knee.z - ankle.z)) - d.damping * f.speed.z))
		press_down(m, w, d, leg, max(up, 0) * length / max(knee.z - ankle.z, 0.3), &pose)
	}
	if g.down {
		between := (f.ankles[0] + f.ankles[1]) / 2
		width := abs(linalg.dot(f.ankles[0] - f.ankles[1], left))
		ends := still && g.speed == 0 && g.turning == 0 && abs(width - track) < 0.25 && abs(linalg.dot(catch - between, ahead) - middle) < reach / 2
		// What it went aside in the last two steps, as a left and a right one differ, against what it should have. In a turn the way ahead
		// was a bit to the right of what is ahead now.
		if d.gait.evens > 0 && g.was[1] != 0 {
			lacks := step.y - step.x * g.turning * beat.whole - linalg.dot(between.xy - g.was[1], left.xy) / 2
			g.leaves = clamp(g.leaves + d.gait.evens * lacks, -0.1, 0.1)
		}
		g.was = {between.xy, g.was[0]}
		g.last = ends
		g.stance = other
		g.time, g.began, g.down, g.off = 0, 0, false, false
		g.slid, g.slides = g.slides, 0
	}
	return
}

// The ankle that lays a board on the ground along its length. The leg's own plane levels it only while the leg hangs straight:
// tilted aside and turned at once, as in every bend, its front edge hangs down by the product of both and catches midway.
@(private = "file")
lying :: proc "contextless" (f: ^Feel, at: [Joint]f64, grade: [3]f64) -> f64 {
	aside, straight := math.sincos(at[.Sideways])
	left, ahead := math.sincos(at[.Turn])
	up := [3]f64{-grade.x, -grade.y, 1}
	over := [3]f64{linalg.dot(up, f.axes[0]), linalg.dot(up, f.axes[1]), linalg.dot(up, f.axes[2])}
	along := over.x * ahead + (over.y * straight + over.z * aside) * left
	return math.atan2(along, over.z * straight - over.y * aside) - at[.Forward] - at[.Knee]
}

// By how much the sole's front edge really hangs lower than its joints say: a loaded hip gives by some degrees. In the ankle's angle.
@(private = "file")
sags :: proc(m: ^Machine, w: ^physics.World, f: ^Feel, leg: int, grade: [3]f64) -> f64 {
	now: [Joint]f64
	for j in m.has {
		s, _ := physics.state_of(w, joint_number(m, leg, j))
		now[j] = f64(s.position)
	}
	sole, _ := physics.find(w, body_number(m, leg, .Foot))
	place, _ := physics.place_of(w, sole)
	along := linalg.quaternion128_mul_vector3(place.turn, [3]f32{1, 0, 0})
	rises := f64(along.z) - grade.x * f64(along.x) - grade.y * f64(along.y)
	return now[.Ankle] + rises - lying(f, now, grade)
}

// The chassis' inertia against nodding, around its own middle, kg m².
@(private = "file")
nods :: proc "contextless" (d: ^Design) -> (inertia: f64) {
	mass: f64
	at: [3]f64
	for b in d.chassis do mass, at = mass + b.mass, at + b.mass * b.middle
	at /= mass
	for b in d.chassis {
		off := b.middle - at
		inertia += b.mass * ((b.half.x * b.half.x + b.half.z * b.half.z) / 3 + off.x * off.x + off.z * off.z)
	}
	return
}

// e to the x, for x from 0 to about 3. The system's own differs between Linux and Windows.
@(private = "file")
growth :: proc "contextless" (x: f64) -> f64 {
	y := x / 16
	e := 1 + y * (1 + y / 2 * (1 + y / 3 * (1 + y / 4 * (1 + y / 5 * (1 + y / 6)))))
	for _ in 0 ..< 4 do e *= e
	return e
}

// How fast the sole slides over the ground, metres a second. Rolling isn't sliding. Less with less of the weight on it.
@(private = "file")
sliding :: proc(m: ^Machine, w: ^physics.World, leg: int, mass: f64, metre: f32) -> (speed: f64) {
	foot, _ := physics.find(w, body_number(m, leg, .Foot))
	found: [32]physics.Pressing
	count := physics.pressing(w, foot, found[:])
	for p in found[:min(count, len(found))] {
		number, _ := physics.number_of(w, p.other)
		if number >= m.first && number < m.first + BODIES do continue
		here, _ := physics.speed_at(w, foot, p.at)
		there, _ := physics.speed_at(w, p.other, p.at)
		over := (here - there).xy / metre
		speed += f64(linalg.length(over)) * f64(p.push / metre) / (mass * GRAVITY)
	}
	return
}
