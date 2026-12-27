// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// A leap out of the walk. As a step begins both feet are on the ground, one ahead and one behind: both legs push then, through the
// middle of all mass, so that nothing turns in the air and nothing is thrown aside. In the air the speed ahead stays as it is, and
// only the legs can be moved: both feet go where they would be as a step begins, for that speed. So the walk goes on from there.
Hop_Def :: struct {
	push:  f64,      // the force, times the weight. 0: it can't leap
	rise:  f64,      // metres a second upwards: so fast the feet let go. The height it leaps comes from this, however low it was before
	off:   f64,      // from hip to ankle: at this length they let go in any case. Before the knee is at its end, or that turns the machine
	lands: f64,      // metres from the ankles up to the hips as they come down
}
Hop :: struct {
	wants: f64,      // 0 to 1: it will leap as soon as the step allows it
	now:   enum u8 {Walks, Pushes, Flies, Lands},
	time:  f64,      // since then
	speed: f64,      // upwards, at which the feet let go this time
	floor: f64,      // height of the ankles where they will land
	stood: [2]f64,   // how high the ankle is over the ground it stands on, and whether that is known
	below: f64,      // metres the hips stay under their usual height: as low as it was when asked, and after it landed less and less
	long:  f64,      // how far the ankles were below the hips as they let go
	from:  [LEGS][3]f64,   // and where each was from its hip
}

// Ask for one, 1 is as high as it can. Does nothing for a machine that isn't walking.
leap_off :: proc "contextless" (m: ^Machine, d: ^Design, how: f64) {
	if d.hop.push > 0 && m.gait.walks && !m.gait.last && m.hop.now == .Walks do m.hop.wants = clamp(how, 0, 1)
}

// `beyond` is how far ahead and left of the foot in front the point should be where the machine would come to rest, and `behind` how
// far behind and right of that the other foot is.
@(private)
leaping :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, level: [2][3]f64, catch: [3]f64, beyond, behind: [2]f64, dt: f64, metre: f32) -> (poses: [LEGS]Pose, leaps: bool) {
	LONGEST :: 0.4         // seconds it may push
	AWAY :: 0.05           // seconds a foot may still touch after it let go
	LANDING := KNOB[0]     // seconds both legs carry, until the walk goes on
	TUCK := KNOB[5]        // metres the feet are drawn up in the middle of the flight
	LAG :: 0.03            // seconds a joint is behind where it is sent
	SINKS :: 0.2           // metres a second
	SPARE :: 0.04          // metres lower than the push is long
	WIDE :: 0.55           // metres from under the hip a foot may come down
	RISES :: 0.15          // metres a second. Faster, the legs throw it up again and the next step finds nothing to carry
	STIFF := KNOB[1]       // metres a second squared for each metre below its height
	CALM := KNOB[2]        // and for each metre a second
	l, g := &m.hop, &m.gait
	if l.now != .Walks do l.time += dt
	if l.wants == 0 do l.below = max(l.below - RISES * dt, 0)
	other := 1 - g.stance
	hips: [LEGS][3]f64
	for &hip, i in hips do hip = f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart)
	low := hips[g.stance].z - f.ankles[g.stance].z
	if l.now == .Lands {
		if l.time <= LANDING {
			g.time, g.off = 0, false
			up := GRAVITY + STIFF * (d.gait.tall - l.below - low) - CALM * f.speed.z
			return both_push(m, w, d, f, f.mass * clamp(up, 0.3 * GRAVITY, KNOB[7] * GRAVITY), metre), true
		}
		g.time = l.time * KNOB[3]
		l^ = {below = l.below}
	}
	if l.wants == 0 do return
	if l.now == .Walks {
		if l.below == 0 do l.below = max(d.gait.tall - low, 0)
		// It goes low first, as far as the push is long.
		way := d.hop.rise * d.hop.rise * l.wants * l.wants / (2 * (d.hop.push - 1) * GRAVITY) + SPARE
		if l.below < way do l.below = min(l.below + SINKS * dt, way)
		if g.off || g.leans || g.last || !m.record.stands[0] || !m.record.stands[1] || low > d.gait.tall - way + SPARE / 2 do return
		l.now, l.time, l.floor, l.speed = .Pushes, 0, f.ankles[g.stance].z, d.hop.rise * l.wants
		if d.cam.stiff > 0 {
			// The knees have what the shaft can give. Half of it gets into the leap, and with cargo that is a lower one.
			has := KNOB[6] * spare_in_shaft(&m.shaft, &d.shaft, d.cam.gives)
			l.speed = min(l.speed, math.sqrt(2 * has / f.mass * (d.hop.push - 1) / d.hop.push))
		}
	}
	own := [2]u64{m.first, m.first + BODIES}
	if l.now == .Pushes {
		if l.time > LONGEST {
			l^ = {below = l.below}
			return
		}
		if _, under, stood := surface_under(m, w, f.ankles[g.stance], 0, metre, group = own); stood do l.stood = {f.ankles[g.stance].z - under, 1}
		long: f64
		for hip, i in hips do long = max(long, linalg.length(hip - f.ankles[i]))
		if f.speed.z < l.speed && long < d.hop.off && (m.record.stands[0] || m.record.stands[1]) {
			g.time = 0
			return both_push(m, w, d, f, f.mass * GRAVITY * d.hop.push, metre), true
		}
		l.now, l.time, l.long = .Flies, 0, low
		for hip, i in hips do l.from[i] = f.ankles[i] - hip
	}
	if l.time > AWAY && (m.record.stands[0] || m.record.stands[1]) {
		// The next step begins, on the same foot.
		g.time, g.began, g.off, g.down, g.slides, g.was = 0, 0, false, false, 0, {}
		l.now, l.time, l.wants, l.below = .Lands, 0, 0, max(d.gait.tall - low, 0)
		return both_push(m, w, d, f, f.mass * GRAVITY, metre), true
	}

	// Low as it let go, it lands as low.
	long := min(d.hop.lands, l.long)
	falls := f.middle.z - l.floor - long
	air := (f.speed.z + math.sqrt(max(f.speed.z * f.speed.z + 2 * GRAVITY * falls, 0))) / GRAVITY
	// Evenly, a foot that hurries costs more than the leap.
	part := clamp((l.time + LAG) / max(l.time + air, 0.05), 0, 1)
	smooth := part * part * (3 - 2 * part)
	feet: [LEGS][3]f64
	feet[g.stance] = catch + f.speed * air - level[0] * beyond.x - level[1] * beyond.y
	feet[other] = feet[g.stance] - level[0] * behind.x - level[1] * behind.y
	// As much higher or lower as the ground is there.
	if _, there, found := surface_under(m, w, {feet[g.stance].x, feet[g.stance].y, l.floor}, air, metre, group = own); found && l.stood[1] > 0 {
		l.floor = there + l.stood[0]
	}
	for &pose, i in poses {
		m.record.foothold[i] = {feet[i].x, feet[i].y, l.floor}
		// As it will hang under the hip then.
		hangs := feet[i] - f.speed * air - hips[i]
		hangs.z = 0
		if far := linalg.length(hangs); far > WIDE do hangs *= WIDE / far
		hangs.z = -long
		hangs = l.from[i] + (hangs - l.from[i]) * smooth
		hangs.z += 4 * TUCK * part * (1 - part)
		pose.speed = 8
		pose.at = reaching(d, f, i, hips[i] + hangs, 0)
	}
	return poses, true
}

// Both legs push, together with this force upwards, and ahead and aside so that it goes through the middle of all mass. Past it by
// what still turns and by what the chassis leans. The foot that is nearer to under the middle carries more.
@(private = "file")
both_push :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, up: f64, metre: f32) -> (poses: [LEGS]Pose) {
	RIGHTS := KNOB[4]      // kg m² each second for each radian the chassis leans
	SOON :: 0.05           // seconds until nothing should turn
	LEAST :: 0.1           // of the force, on a foot that stands
	at: [LEGS][3]f64
	for &p, i in at do p = f.ankles[i] - {0, 0, underside(d)} + f.forward * d.parts[.Foot].middle.x
	across := at[1] - at[0]
	part := clamp(linalg.dot((f.at - at[0]).xy, across.xy) / max(linalg.dot(across.xy, across.xy), 1e-6), LEAST, 1 - LEAST)
	if !m.record.stands[0] && m.record.stands[1] do part = 1
	if !m.record.stands[1] && m.record.stands[0] do part = 0
	from := at[0] + across * part
	high := max(f.at.z - from.z, 0.5)
	force := [3]f64{0, 0, up}
	force.xy = (f.at - from).xy * (up / high)
	force += (f.forward * (linalg.dot(f.spins, f.left) + RIGHTS * f.pitch) - f.left * (linalg.dot(f.spins, f.forward) + RIGHTS * f.roll)) / (SOON * high)
	for &pose, i in poses {
		pose.speed, pose.free, pose.pushing = 3, m.has, true
		pose.torque = carrying(m, w, d, i, at[i], force * (part if i == 1 else 1 - part), {}, metre)
	}
	return
}
KNOB := [8]f64{.08, 60, 12, 1, 300, .06, .5, 3}
