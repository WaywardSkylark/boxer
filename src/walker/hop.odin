// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// A leap out of the walk, from one foot to the other. Late in a step the standing leg pushes the machine off, through the middle of
// all mass, so that nothing turns in the air. There its speed ahead stays as it is, and only the legs can be moved: the other foot
// goes where the walk would want it for that speed, and comes down as the next standing one.
Hop_Def :: struct {
	push:  f64,      // the force, times the weight. 0: it can't leap
	rise:  f64,      // metres a second upwards: so fast the foot lets go. The height it leaps comes from this, however low it was before
	off:   f64,      // from hip to ankle: at this length it lets go in any case. Before the knee is at its end, or that turns the machine
	lands: f64,      // and this long is the leg that comes down
}
Hop :: struct {
	wants: f64,      // 0 to 1: it will leap as soon as the step allows it
	now:   enum u8 {Walks, Pushes, Flies, Lands},
	time:  f64,      // since then
	floor: f64,      // height of the ankle where it will land
	stood: [2]f64,   // how high the ankle is over the ground it stands on, and whether that is known
	below: f64,      // metres the hips stay under their usual height: as low as it was when asked, and after it landed less and less
	long:  f64,      // how far the ankle was below the hip as it let go
	trails: [3]f64,  // where the foot that pushed was under its hip as it let go
}

// Ask for one, 1 is as high as it can. Does nothing for a machine that isn't walking. It should have gone low and slower for a few
// steps before, as with the button held: out of full stride it falls.
leap_off :: proc "contextless" (m: ^Machine, d: ^Design, how: f64) {
	if d.hop.push > 0 && m.gait.walks && !m.gait.last && m.hop.now == .Walks do m.hop.wants = clamp(how, 0, 1)
}

// `beyond` is how far ahead and left of a foot that comes down the point should be where the machine would come to rest.
@(private)
leaping :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, level: [2][3]f64, catch: [3]f64, beyond: [2]f64, rest, both, dt: f64, metre: f32) -> (poses: [LEGS]Pose, leaps: bool) {
	EARLY :: 0.12          // seconds before the other foot would come down
	LONGEST :: 0.4         // seconds it may push
	AWAY :: 0.05           // seconds a foot may still touch after it let go
	LANDING :: 0.15        // seconds until the walk itself carries it again
	CLEAR :: 0.08          // metres
	RISES :: 0.15          // metres a second. Faster, the leg that landed throws it up again and the next one finds nothing to carry
	WIDE :: 0.55           // metres from under the hip a foot may come down
	l, g := &m.hop, &m.gait
	if l.now != .Walks do l.time += dt
	if l.wants == 0 do l.below = max(l.below - RISES * dt, 0)
	other := 1 - g.stance
	if l.now == .Lands {
		if l.time <= LANDING do return
		l^ = {below = l.below}
	}
	if l.wants == 0 do return
	hips: [LEGS][3]f64
	for &hip, i in hips do hip = f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart)
	foot := f.ankles[g.stance]
	if l.now == .Walks {
		if l.below == 0 do l.below = max(d.gait.tall - (hips[g.stance].z - foot.z), 0)
		if !g.off || g.leans || g.last || rest > EARLY || !m.record.stands[g.stance] do return
		l.now, l.time, l.floor = .Pushes, 0, f.ankles[g.stance].z
	}
	if l.now == .Pushes {
		if l.time > LONGEST {
			l^ = {below = l.below}
			return
		}
		if !m.record.stands[g.stance] || f.speed.z > d.hop.rise * l.wants || linalg.length(hips[g.stance] - foot) > d.hop.off {
			l.now, l.time, l.trails, l.long = .Flies, 0, foot - hips[g.stance], hips[g.stance].z - foot.z
		}
	}
	if l.now == .Flies && l.time > AWAY {
		if m.record.stands[other] {
			// The next step has begun: this foot stands, the one that pushed swings.
			g.stance, g.time, g.began, g.from = other, both, both, foot
			g.off, g.down, g.slides, g.was = true, false, 0, {}
			l.now, l.time, l.wants = .Lands, 0, 0
			poses[other] = lands(m, w, d, f, d.gait.tall - l.below, metre)
			poses[1 - other] = drawn_up(d, f, 1 - other, l.trails)
			return poses, true
		}
		if m.record.stands[g.stance] {
			l^ = {below = l.below}
			return
		}
	}

	// Low as it lets go, it lands on a leg that is as short.
	long := min(d.hop.lands, l.long) if l.now == .Flies else d.hop.lands
	falls := f.middle.z - l.floor - long
	air := (f.speed.z + math.sqrt(max(f.speed.z * f.speed.z + 2 * GRAVITY * falls, 0))) / GRAVITY
	to := catch + f.speed * air - level[0] * beyond.x - level[1] * beyond.y
	m.record.foothold[other] = {to.x, to.y, l.floor}
	// As much higher or lower as the ground is there. Seen in the last step already, as it was there as well.
	_, under, stood := surface_under(m, w, foot, 0, metre)
	if l.now == .Pushes && stood do l.stood = {foot.z - under, 1}
	if _, there, found := surface_under(m, w, {to.x, to.y, foot.z}, air, metre); found && l.stood[1] > 0 {
		l.floor = there + l.stood[0]
	}
	// As it will hang under the hip then.
	hangs := to - f.speed * air - hips[other]
	hangs.z = 0
	if far := linalg.length(hangs); far > WIDE do hangs *= WIDE / far
	// Off the ground until the machine comes down: a foot that touches while the other one pushes trips it.
	lowest := l.floor + (CLEAR if l.now == .Pushes || f.speed.z > 0 else 0)
	hangs.z = max(hips[other].z - long, lowest) - hips[other].z
	poses[other].speed = 3 if l.now == .Pushes else 12
	poses[other].at = reaching(d, f, other, hips[other] + hangs, 0)
	pose := &poses[g.stance]
	if l.now == .Flies {
		pose^ = drawn_up(d, f, g.stance, l.trails)
		return poses, true
	}
	pose^ = through_the_middle(m, w, d, f, g.stance, f.mass * GRAVITY * d.hop.push, metre)
	return poses, true
}

// The leg that pushed stays behind: swung ahead in the air it would tip the machine on its nose.
@(private = "file")
drawn_up :: proc(d: ^Design, f: ^Feel, leg: int, trails: [3]f64) -> (pose: Pose) {
	TUCK :: 0.15           // metres it is drawn up
	hip := f.middle + f.axes[1] * (d.apart if leg == 0 else -d.apart)
	pose.speed = 6
	pose.at = reaching(d, f, leg, hip + trails + {0, 0, TUCK}, 0)
	return
}

// The leg takes the machine up again. What the ground pushes with jumps from step to step then, so it is planned and not measured.
@(private)
lands :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, tall: f64, metre: f32) -> Pose {
	STIFF, CALM :: 60, 12     // metres a second squared for each metre, and for each metre a second
	leg := m.gait.stance
	hip := f.middle + f.axes[1] * (d.apart if leg == 0 else -d.apart)
	up := GRAVITY + STIFF * (tall - (hip.z - f.ankles[leg].z)) - CALM * f.speed.z
	return through_the_middle(m, w, d, f, leg, f.mass * clamp(up, 0.3 * GRAVITY, 2.5 * GRAVITY), metre)
}

// One leg pushes with this force upwards, and ahead and aside so that it goes through the middle of all mass. Past it by what still
// turns and by what the chassis leans.
@(private = "file")
through_the_middle :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, leg: int, up: f64, metre: f32) -> (pose: Pose) {
	RIGHTS :: 300          // kg m² each second for each radian the chassis leans
	SOON :: 0.05           // seconds until nothing should turn
	from := f.ankles[leg] - {0, 0, underside(d)} + f.forward * d.parts[.Foot].middle.x
	high := max(f.at.z - from.z, 0.5)
	upright := (f.forward * (linalg.dot(f.spins, f.left) + RIGHTS * f.pitch) - f.left * (linalg.dot(f.spins, f.forward) + RIGHTS * f.roll)) / (SOON * high)
	pose.speed, pose.free, pose.pushing = 3, m.has, true
	force := [3]f64{0, 0, up}
	force.xy = (f.at - from).xy * (up / high)
	pose.torque = carrying(m, w, d, leg, from, force + upright, {}, metre)
	return
}
