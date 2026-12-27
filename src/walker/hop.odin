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
	now:   enum u8 {Walks, Pushes, Flies},
	time:  f64,      // since then
	floor: f64,      // height of the ankle it pushed with
}

// Ask for one, 1 is as high as it can. Does nothing for a machine that isn't walking.
leap_off :: proc "contextless" (m: ^Machine, d: ^Design, how: f64) {
	if d.hop.push > 0 && m.gait.walks && !m.gait.last && m.hop.now == .Walks do m.hop.wants = clamp(how, 0, 1)
}

// `beyond` is how far ahead and left of a foot that comes down the point should be where the machine would come to rest.
@(private)
leaping :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, level: [2][3]f64, catch: [3]f64, beyond: [2]f64, rest, both, dt: f64, metre: f32) -> (poses: [LEGS]Pose, leaps: bool) {
	EARLY :: 0.2           // seconds before the other foot would come down
	LONGEST :: 0.4         // seconds it may push
	SOON :: 0.05           // seconds until nothing should turn
	AWAY :: 0.05           // seconds a foot may still touch after it let go
	TUCK, BEHIND :: 0.15, 0.2    // metres: where the leg that pushed is carried
	WIDE :: 0.55           // metres from under the hip a foot may come down
	l, g := &m.hop, &m.gait
	if l.wants == 0 do return
	other := 1 - g.stance
	l.time += dt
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
		if !m.record.stands[g.stance] || linalg.length(hips[g.stance] - foot) > d.hop.off do l.now, l.time = .Flies, 0
	}
	if l.now == .Flies && l.time > AWAY {
		if m.record.stands[other] {
			// The next step has begun: this foot stands, the one that pushed swings.
			g.stance, g.time, g.began, g.from = other, both, both, foot
			g.off, g.down, g.slides, g.was = true, false, 0, {}
			l^ = {}
			return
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
	// As it will hang under the hip then.
	hangs := to - f.speed * air - hips[other]
	hangs.z = 0
	if long := linalg.length(hangs); long > WIDE do hangs *= WIDE / long
	poses[other].speed = 12
	poses[other].at = reaching(d, f, other, hips[other] + hangs - {0, 0, d.hop.lands}, 0)
	pose := &poses[g.stance]
	if l.now == .Flies {
		pose.speed = 8
		pose.at = reaching(d, f, g.stance, hips[g.stance] - level[0] * BEHIND - {0, 0, d.hop.lands - TUCK}, 0)
		return poses, true
	}
	from := foot - {0, 0, underside(d)} + level[0] * d.parts[.Foot].middle.x
	high := max(f.at.z - from.z, 0.5)
	force := [3]f64{0, 0, f.mass * GRAVITY * (1 + (d.hop.push - 1) * l.wants)}
	force.xy = (f.at - from).xy * (force.z / high)
	force += (f.forward * linalg.dot(f.spins, f.left) - f.left * linalg.dot(f.spins, f.forward)) / (SOON * high)
	pose.speed, pose.free, pose.pushing = 3, m.has, true
	pose.torque = carrying(m, w, d, g.stance, from, force, {}, metre)
	return poses, true
}
