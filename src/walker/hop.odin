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
	stiff: f64,      // metres a second squared, landing, for each metre below its height
	swings: f64,     // it lets go with so many times the spin its legs take up in the air. 0: a chassis so heavy that they hardly turn it
	stays: f64,      // seconds it takes both legs to stop its fall: the feet come down so much further ahead. 0: a strong one, it hardly matters
}
Hop :: struct {
	wants: f64,      // 0 to 1: it will leap as soon as the step allows it
	now:   enum u8 {Walks, Pushes, Flies, Lands},
	time:  f64,      // since then
	speed: f64,      // upwards, at which the feet let go this time
	floor: f64,      // height of the ankles where they will land, in the middle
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
	LANDING :: 0.08        // seconds both legs carry, until the walk goes on,
	FALLS, LATEST :: 0.2, 0.25         // and longer while it still falls so fast, but no longer than this
	BEGINS :: 0.1          // seconds into a step, at most, it goes on there
	TUCK :: 0.06           // metres the feet are drawn up in the middle of the flight
	LAG :: 0.03            // seconds a joint is behind where it is sent
	SINKS :: 0.2           // metres a second
	SPARE :: 0.04          // metres lower than the push is long
	RISES :: 0.15          // metres a second. Faster, the legs throw it up again and the next step finds nothing to carry
	PRESSES :: 0.03        // metres into the ground it is sent, to get there
	CALM :: 12             // landing: metres a second squared for each metre a second
	l, g := &m.hop, &m.gait
	if l.now != .Walks do l.time += dt
	if l.wants == 0 do l.below = max(l.below - RISES * dt, 0)
	hips: [LEGS][3]f64
	for &hip, i in hips do hip = f.middle + f.axes[1] * (d.apart if i == 0 else -d.apart)
	low := (hips[0].z - f.ankles[0].z + hips[1].z - f.ankles[1].z) / 2      // in the middle: on a slope one foot is higher
	if l.now == .Lands {
		if l.time <= LANDING || d.hop.stays > 0 && f.speed.z < -FALLS && l.time < LATEST {
			g.time, g.off = 0, false
			up := GRAVITY + d.hop.stiff * (d.gait.tall - l.below - low) - CALM * f.speed.z
			poses = both_push(m, w, d, f, f.mass * clamp(up, 0.3 * GRAVITY, 3 * GRAVITY), metre)
			// A foot that isn't down yet goes on down, or the other leg has to stop it all alone.
			for &pose, i in poses do if !m.record.stands[i] && m.record.stands[1 - i] {
				under := f.ankles[i]
				under.z = f.ankles[1 - i].z - PRESSES
				if _, there, found := surface_under(m, w, under, 0, metre, group = [2]u64{m.first, m.first + BODIES}); found && l.stood[1] > 0 do under.z = there + l.stood[0] - PRESSES
				pose = {speed = 8, at = reaching(d, f, i, under, 0)}
			}
			return poses, true
		}
		g.time = min(l.time, BEGINS)
		// From as low as it is now: pressed up faster, one leg carries more than its sideways motor holds, and it leans.
		l^ = {below = max(l.below, d.gait.tall - low)}
	}
	if l.wants == 0 do return
	if l.now == .Walks {
		// It goes low first, as far as the push is long.
		way := d.hop.rise * d.hop.rise * l.wants * l.wants / (2 * (d.hop.push - 1) * GRAVITY) + SPARE
		if l.below == 0 do l.below = max(d.gait.tall - low, 0)
		if l.below < way do l.below = min(l.below + SINKS * dt, way)
		if g.off || g.leans || g.last || !m.record.stands[0] || !m.record.stands[1] || low > d.gait.tall - way + SPARE do return
		l.now, l.time, l.floor, l.speed = .Pushes, 0, (f.ankles[0].z + f.ankles[1].z) / 2, d.hop.rise * l.wants
		if d.cam.stiff > 0 {
			// The knees have what the shaft can give. Half of it gets into the leap, and with cargo that is a lower one.
			has := 0.5 * spare_in_shaft(&m.shaft, &d.shaft, d.cam.gives)
			l.speed = min(l.speed, math.sqrt(2 * has / f.mass * (d.hop.push - 1) / d.hop.push))
		}
	}
	if l.now == .Pushes {
		if l.time > LONGEST {
			l^ = {below = l.below}
			return
		}
		if _, under, stood := surface_under(m, w, f.ankles[g.stance], 0, metre, group = [2]u64{m.first, m.first + BODIES}); stood do l.stood = {f.ankles[g.stance].z - under, 1}
		long: f64
		for hip, i in hips do long = max(long, linalg.length(hip - f.ankles[i]))
		if f.speed.z < l.speed && long < d.hop.off && (m.record.stands[0] || m.record.stands[1]) {
			g.time = 0
			// The legs will swing under it in the air, and that turns the chassis the other way. So it lets go with just as much spin.
			spin: [3]f64
			if d.hop.swings > 0 {
				hangs, air := comes_down(m, w, d, f, level, hips, catch, beyond, behind, l.speed, min(d.hop.lands, low), metre)
				for hang, i in hangs do spin += {hang.y - f.ankles[i].y + hips[i].y, f.ankles[i].x - hips[i].x - hang.x, 0}
				heavy := 0.0
				for part in d.parts do if part.middle.z < 0 do heavy += part.mass * part.middle.z * part.middle.z / d.ankle
				spin *= d.hop.swings * heavy / air
			}
			return both_push(m, w, d, f, f.mass * GRAVITY * d.hop.push, metre, spin), true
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

	hangs, air := comes_down(m, w, d, f, level, hips, catch, beyond, behind, f.speed.z, min(d.hop.lands, l.long), metre)
	// Evenly, a foot that hurries costs more than the leap.
	part := clamp((l.time + LAG) / max(l.time + air, 0.05), 0, 1)
	smooth := part * part * (3 - 2 * part)
	for &pose, i in poses {
		hang := l.from[i] + (hangs[i] - l.from[i]) * smooth
		hang.z += 4 * TUCK * part * (1 - part)
		pose.speed = 8
		pose.at = reaching(d, f, i, hips[i] + hang, 0)
	}
	return poses, true
}

// Where each foot will be from its hip as it comes down, and the seconds until then, if it rises this fast now.
@(private = "file")
comes_down :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, level: [2][3]f64, hips: [LEGS][3]f64, catch: [3]f64, beyond, behind: [2]f64, rises, long: f64, metre: f32) -> (hangs: [LEGS][3]f64, air: f64) {
	WIDE :: 0.55           // metres from under the hip a foot may come down
	l, stance := &m.hop, m.gait.stance
	air = (rises + math.sqrt(max(rises * rises + 2 * GRAVITY * (f.middle.z - l.floor - long), 0))) / GRAVITY
	feet: [LEGS][3]f64
	feet[stance] = catch + f.speed * (air + d.hop.stays) - level[0] * beyond.x - level[1] * beyond.y
	feet[1 - stance] = feet[stance] - level[0] * behind.x - level[1] * behind.y
	// As much higher or lower as the ground is there.
	floors: [LEGS]f64 = l.floor
	if l.stood[1] > 0 do for &floor, i in floors {
		if _, there, found := surface_under(m, w, {feet[i].x, feet[i].y, l.floor}, air, metre, group = [2]u64{m.first, m.first + BODIES}); found do floor = there + l.stood[0]
	}
	l.floor = (floors[0] + floors[1]) / 2
	for &hang, i in hangs {
		m.record.foothold[i] = {feet[i].x, feet[i].y, floors[i]}
		hang = feet[i] - f.speed * air - hips[i]
		hang.z = 0
		if far := linalg.length(hang); far > WIDE do hang *= WIDE / far
		hang.z = floors[i] - l.floor - long
	}
	return
}

// Both legs push, together with this force upwards, and ahead and aside so that it goes through the middle of all mass. Past it by
// what still turns and by what the chassis leans. The foot that is nearer to under the middle carries more.
@(private = "file")
both_push :: proc(m: ^Machine, w: ^physics.World, d: ^Design, f: ^Feel, up: f64, metre: f32, spin: [3]f64 = 0) -> (poses: [LEGS]Pose) {
	RIGHTS :: 300          // kg m² each second for each radian the chassis leans
	SOON :: 0.05           // seconds until nothing should turn
	LEAST := 0.3 if m.hop.now == .Pushes else 0.1       // of the force, on a foot that stands: one leg alone can't push it off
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
	spins := f.spins - spin
	force += (f.forward * (linalg.dot(spins, f.left) + RIGHTS * f.pitch) - f.left * (linalg.dot(spins, f.forward) + RIGHTS * f.roll)) / (SOON * high)
	for &pose, i in poses {
		pose.speed, pose.free, pose.pushing = 3, m.has, true
		if .Hock in m.has do carry(m, w, d, i, at[i], force * (part if i == 1 else 1 - part), {}, metre, &pose, m.hop.now != .Pushes)
		else do pose.torque = carrying(m, w, d, i, at[i], force * (part if i == 1 else 1 - part), {}, metre)
	}
	return
}
