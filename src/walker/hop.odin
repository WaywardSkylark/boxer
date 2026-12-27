// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// A leap out of the walk, from one foot to the other. Late in a step the standing leg pushes the machine off, through the middle of
// all mass, so that nothing turns in the air. There its speed ahead stays as it is, and only the legs can be moved: the other foot
// goes where the walk would want it for that speed, and comes down as the next standing one.
Hop_Def :: struct {
	low:   f64,      // metres the hips stay lower until it pushes
	push:  f64,      // the force, times the weight. 0: it can't leap
	off:   f64,      // from hip to ankle: at this length the foot lets go. Before the knee is at its end, or that turns the machine
	lands: f64,      // and this long is the leg that comes down
}
Hop :: struct {
	wants: f64,      // 0 to 1: it will leap as soon as the step allows it
	now:   enum u8 {Walks, Pushes, Flies, Lands},
	time:  f64,      // since then
	floor: f64,      // height of the ankle where it will land
	stood: [2]f64,   // how high the ankle is over the ground it stands on, and whether that is known
	trails: [3]f64,  // where the foot that pushed was under its hip as it let go
}

// Ask for one, 1 is as high as it can. Does nothing for a machine that isn't walking.
leap_off :: proc "contextless" (m: ^Machine, d: ^Design, how: f64) {
	if d.hop.push > 0 && m.gait.walks && !m.gait.last && m.hop.now == .Walks do m.hop.wants = clamp(how, 0, 1)
}

// `beyond` is how far ahead and left of a foot that comes down the point should be where the machine would come to rest.
@(private)
leaping :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, level: [2][3]f64, catch: [3]f64, beyond: [2]f64, rest, both, dt: f64, metre: f32) -> (poses: [LEGS]Pose, leaps: bool) {
	EARLY := HOPK[2]           // seconds before the other foot would come down
	LONGEST :: 0.4         // seconds it may push
	AWAY :: 0.05           // seconds a foot may still touch after it let go
	LANDING := HOPK[5]     // seconds until the walk itself carries it again
	WIDE :: 0.55           // metres from under the hip a foot may come down
	l, g := &m.hop, &m.gait
	l.time += dt
	other := 1 - g.stance
	if l.now == .Lands {
		if l.time <= LANDING && HOPK2[2] == 0 do return
		if l.time <= LANDING {
			// The other foot waits. Swinging at once it would tip the machine, or scrape along the ground.
			g.began, g.from, g.off = g.time, f.ankles[other], true
			poses[g.stance] = lands(m, w, d, f, d.gait.tall, metre)
			poses[other] = drawn_up(d, f, other, l.trails)
			return poses, true
		}
		l^ = {}
	}
	if l.wants == 0 do return
	if l.now == .Walks {
		if !g.off || g.leans || g.last || rest > EARLY || !m.record.stands[g.stance] do return
		l.now, l.time, l.floor = .Pushes, 0, f.ankles[g.stance].z
	}
	hips: [LEGS][3]f64
	for &hip, i in hips do hip = f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart)
	foot := f.ankles[g.stance]
	if l.now == .Pushes {
		if l.time > LONGEST {
			l^ = {}
			return
		}
		if !m.record.stands[g.stance] || linalg.length(hips[g.stance] - foot) > d.hop.off {
			l.now, l.time, l.trails = .Flies, 0, foot - hips[g.stance]
		}
	}
	if l.now == .Flies && l.time > AWAY {
		if m.record.stands[other] {
			// The next step has begun: this foot stands, the one that pushed swings.
			g.stance, g.time, g.began, g.from = other, both, both, foot
			g.off, g.down, g.slides, g.was = true, false, 0, {}
			l.now, l.time, l.wants = .Lands, 0, 0
			poses[other] = lands(m, w, d, f, d.gait.tall, metre)
			poses[1 - other] = drawn_up(d, f, 1 - other, l.trails)
			return poses, true
		}
		if m.record.stands[g.stance] {
			l^ = {}
			return
		}
	}

	falls := f.middle.z - l.floor - d.hop.lands
	air := (f.speed.z + math.sqrt(max(f.speed.z * f.speed.z + 2 * GRAVITY * falls, 0))) / GRAVITY
	to := catch + f.speed * air - level[0] * beyond.x - level[1] * beyond.y
	m.record.foothold[other] = {to.x, to.y, l.floor}
	// As much higher or lower as the ground is there. Seen in the last step already, as it was there as well.
	_, under, stood := surface_under(m, w, foot, 0, metre)
	if l.now == .Pushes && stood do l.stood = {foot.z - under, 1}
	if grade, there, found := surface_under(m, w, {to.x, to.y, foot.z}, air, metre); found && l.stood[1] > 0 {
		_ = grade
		l.floor = there + l.stood[0]
	}
	// As it will hang under the hip then.
	hangs := to - f.speed * air - hips[other]
	hangs.z = 0
	if l.now == .Pushes && HOPK2[3] > 0 {
		// Moved aside while the other one pushes, it would tip the machine.
		hangs += level[1] * linalg.dot(f.ankles[other] - hips[other] - hangs, level[1])
	}
	if long := linalg.length(hangs); long > WIDE do hangs *= WIDE / long
	poses[other].speed = HOPK[1] if l.now == .Pushes else 12
	poses[other].at = reaching(d, f, other, hips[other] + hangs - {0, 0, d.hop.lands}, 0)
	pose := &poses[g.stance]
	if l.now == .Flies {
		pose^ = drawn_up(d, f, g.stance, l.trails)
		return poses, true
	}
	pose^ = through_the_middle(m, w, d, f, g.stance, f.mass * GRAVITY * (1 + (d.hop.push - 1) * l.wants), metre)
	return poses, true
}

// The leg that pushed stays behind: swung ahead in the air it would tip the machine on its nose.
@(private = "file")
drawn_up :: proc(d: ^Design, f: ^Feel, leg: int, trails: [3]f64) -> (pose: Pose) {
	hip := f.middle + f.axes[1] * (d.apart if leg == 0 else -d.apart)
	pose.speed = HOPK[4]
	pose.at = reaching(d, f, leg, hip + trails + {0, 0, HOPK2[1]}, 0)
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
	SOON := HOPK[3]        // seconds until nothing should turn
	MOST := HOPK2[0]       // of what the sideways motor has. The chassis hangs beside the leg: pushing harder, it would tip off it
	from := f.ankles[leg] - {0, 0, underside(d)} + f.forward * d.parts[.Foot].middle.x
	high := max(f.at.z - from.z, 0.5)
	upright := (f.forward * (linalg.dot(f.spins, f.left) + HOPK[0] * f.pitch) - f.left * (linalg.dot(f.spins, f.forward) + HOPK[0] * f.roll)) / (SOON * high)
	pose.speed, pose.free, pose.pushing = 3, m.has, true
	up := up
	for _ in 0 ..< 2 {
		force := [3]f64{0, 0, up}
		force.xy = (f.at - from).xy * (up / high)
		pose.torque = carrying(m, w, d, leg, from, force + upright, {}, metre)
		most := MOST * d.joints[.Sideways].motor.torque
		if abs(pose.torque[.Sideways]) <= most do break
		up *= max(most / abs(pose.torque[.Sideways]), 0.5)
	}
	return
}
HOPK := [6]f64{300, 3, .12, .05, 6, .15}
HOPK2 := [4]f64{.8, .15, 0, 0}
