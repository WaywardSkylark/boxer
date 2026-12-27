// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Stands exactly where it is told: on both feet or on one, crouches, leaps, and turns on the foot it stands on. For legs whose feet
// can be tipped both ways, so that the weight may be held over a single foot.
//
// It first finds the point of the ground to press on and the force the ground has to answer with. Each joint then gets the torque
// that brings this force from the foot to the chassis, with the weight of the parts below it.

Placed_Def :: struct {
	low, high: f64,      // from the hip to the ankle, metres: crouched, and where a leap ends its push. 0: the machine doesn't stand this way
	lift:      f64,      // how high a foot goes, metres
	turning:   f64,      // radians a second at a full stick,
	gaining:   f64,      // and how fast that may change, radians a second squared
	sinks:     f64,      // metres a second into the crouch and out of it
	shifts:    f64,      // seconds to bring the weight over one foot
	pushes:    f64,      // force of a leap, times its weight
}

// Plain values, part of the machine.
Placed :: struct {
	started: bool,
	does:    enum u8 {Stands, Pushes, Flies},
	height:  f64,        // wished, from hip to ankle
	deep:    f64,        // how far it is crouched for a leap, 0 to 1
	over:    f64,        // 0 between both feet, 1 on one,
	on:      int,        // this
	up:      [LEGS]bool, // that foot is off the ground on purpose
	place:   [3]f64,     // where the lifted foot was, from the hips, in the chassis' own directions
	heading: [2]f64,     // where the chassis should look
	turning: f64,        // and how fast that turns left
	time:    f64,        // since `does` changed
	settles: [2]f64,     // on one foot: how much further it has to press to have the weight right over it, ahead and left
}

@(private)
STIFF, SLOW :: 20e3, 3.5e3              // newton for each metre too low, and for each metre a second
@(private)
TURN, TURNS :: 1500, 220

@(private)
placed :: proc(m: ^Machine, w: ^physics.World, d: ^Design, wish: Wish, dt: f64, metre: f32) -> (poses: [LEGS]Pose) {
	LOADED :: 40                        // newton
	LEVEL, STEADY :: 2500, 350          // of the chassis: newton metres for each radian, and for each radian a second
	TOO_FAR :: 0.07                     // metres beside the foot it stands on
	TOUCH :: 0.15                       // of the whole crouch: less makes no leap
	BACK :: 1.0                         // how much further than needed it presses, to come back
	f := feel(m, w, d, metre)
	p := &m.placed
	if !p.started do p^ = {started = true, height = d.stands, heading = f.forward.xy}

	load: [LEGS]f64
	stands: [LEGS]bool
	for &l, i in load {
		l, _ = on_foot(m, w, i, metre)
		stands[i] = l > LOADED
		m.record.load[i], m.record.stands[i] = l, stands[i]
	}
	any_down := stands[0] || stands[1]
	if p.does == .Stands && p.time > 0.3 && p.over == 0 && p.deep == 0 || m.gait.walks {
		if steps, walks := walks_placed(m, w, d, &f, wish, dt, metre); walks do return steps
	}

	// ---- What it does
	p.time += dt
	switch p.does {
	case .Stands:
		if !any_down && p.time > 0.1 do p.does, p.time = .Flies, 0
		else if wish.load > 0 do p.deep = clamp((d.stands - (f.middle.z - (f.ankles[0].z + f.ankles[1].z) / 2)) / (d.stands - d.placed.low), 0, 1)
		else {
			if p.deep > TOUCH do p.does, p.time = .Pushes, 0
			else do p.deep = 0
		}
		// The deeper, the more the bent joints have to hold. When they get too hot for that it comes up again.
		cool := 1.0
		for leg in m.warm do for joint in leg do cool = min(cool, clamp((HOT - joint.winding) / (HOT - WARM), 0, 1))
		aim := d.stands + (d.placed.low - d.stands) * clamp(wish.load, 0, 1) * cool
		p.height += clamp(aim - p.height, -d.placed.sinks * dt, d.placed.sinks * dt)
	case .Pushes:
		if !any_down || p.time > 0.6 do p.does, p.time = .Flies, 0
	case .Flies:
		if any_down && p.time > 0.05 do p.does, p.time, p.height, p.deep = .Stands, 0, d.stands, 0
	}
	// A trigger lifts its foot, once the weight is over the other.
	lifts := -1
	if p.does == .Stands && p.time > 0.3 && p.deep == 0 do for side, i in wish.side do if side > 0.5 && lifts < 0 do lifts = i
	if lifts >= 0 && (p.over == 0 || p.on == 1 - lifts) do p.on, p.over = 1 - lifts, min(p.over + dt / d.placed.shifts, 1)
	else if !p.up[1 - p.on] || p.does != .Stands do p.over = max(p.over - dt / d.placed.shifts, 0)

	ankles := (f.ankles[0] + f.ankles[1]) / 2
	middle := [2]f64{(d.toes[0].x + d.toes[3].x) / 2, 0}
	target := ankles + (f.ankles[p.on] - ankles) * eased(p.over) + f.forward * (middle.x * (1 - eased(p.over)))
	if p.over > 0 do target += foot_axes(m, w, p.on)[0] * (middle.x * eased(p.over))
	held := f.ankles[p.on] if p.up[1 - p.on] else ankles
	high := max(f.at.z - held.z + underside(d), 0.4)
	going := f.at + f.speed * math.sqrt(high / GRAVITY)
	away := (going - target).xy
	other := 1 - p.on
	if p.does != .Stands do p.up = false
	else if lifts == other && p.over >= 1 && !p.up[other] && linalg.length(away) < 0.03 {
		p.up[other] = true
		r := f.ankles[other] - f.middle
		// Out of the way: when the machine has turned by a quarter, the other leg's hock is where this one was. And far enough beside
		// for toes that point sideways.
		AHEAD, BESIDE :: 0.25, 0.38
		p.place = {linalg.dot(r, f.forward) + AHEAD, max(linalg.dot(r, f.left), BESIDE) if other == 0 else min(linalg.dot(r, f.left), -BESIDE), 0}
	} else if p.up[other] && linalg.dot(away, f.left.xy) * (1 if other == 0 else -1) > TOO_FAR do lifts = -1     // the foot catches it
	if lifts != other && p.up[other] && stands[other] do p.up[other] = false

	turns := clamp(wish.look.x, -1, 1) * d.placed.turning if p.up[1 - p.on] else 0
	if turns != 0 {
		// The foot stays, so the hip's joint has to come to rest before its end. Turning left takes it down.
		END :: 0.25
		at := f64((physics.state_of(w, joint_number(m, p.on, .Turn)) or_else {}).position)
		left := d.joints[.Turn].high - END + (at if turns > 0 else -at)
		turns = math.copy_sign(min(abs(turns), math.sqrt(max(left, 0) * d.placed.gaining)), turns)
	}
	p.turning += clamp(turns - p.turning, -d.placed.gaining * dt, d.placed.gaining * dt)
	if p.does == .Stands do p.heading = turned(p.heading, p.turning * dt)
	else do p.heading, p.turning = f.forward.xy, 0

	// ---- The ground's answer
	press := going + (going - target) * BACK
	if p.up[1 - p.on] {
		SETTLING, MOST :: 1.0, 0.05
		p.settles += {linalg.dot(away, f.forward.xy), linalg.dot(away, f.left.xy)} * (SETTLING * dt)
		p.settles = {clamp(p.settles.x, -MOST, MOST), clamp(p.settles.y, -MOST, MOST)}
		press += f.forward * p.settles.x + f.left * p.settles.y
	} else do p.settles = 0
	force := [3]f64{0, 0, f.mass * GRAVITY}
	if p.does == .Pushes do force.z *= 1 + (d.placed.pushes - 1) * p.deep
	else do force.z = clamp(force.z + STIFF * (p.height - (f.middle.z - held.z)) - SLOW * f.speed.z, 0, 3 * force.z)
	pitching, rolling := LEVEL * f.pitch + STEADY * f.pitching, LEVEL * f.roll + STEADY * f.rolling
	off := math.atan2(f.forward.x * p.heading.y - f.forward.y * p.heading.x, f.forward.x * p.heading.x + f.forward.y * p.heading.y)
	spin := clamp(TURN * off - TURNS * (f.turning - p.turning), -d.joints[.Turn].motor.torque, d.joints[.Turn].motor.torque)

	share: [LEGS]f64
	switch {
	case p.up[0] || !stands[0]: share = {0, 1}
	case p.up[1] || !stands[1]: share = {1, 0}
	case:
		line := (f.ankles[0] - f.ankles[1]).xy
		share[0] = clamp(linalg.dot(press.xy - f.ankles[1].xy, line) / max(linalg.dot(line, line), 1e-6), 0, 1)
		share[1] = 1 - share[0]
	}
	between := f.ankles[0] * share[0] + f.ankles[1] * share[1]
	at: [LEGS][3]f64
	from: [3]f64
	for &a, i in at {
		// As near to that point as the toes, and the motor that has to press them down, let it be.
		axes := foot_axes(m, w, i)
		r := press - between
		most := force.z * max(share[i], 0.1)
		ahead := min(0.9 * d.joints[.Ankle].motor.torque / most, d.toes[1].x)
		aside := min(0.9 * d.joints[.Tip].motor.torque / most, d.toes[3].y)
		a = f.ankles[i] - {0, 0, underside(d)} + axes[0] * clamp(linalg.dot(r, axes[0]), max(d.toes[3].x, -ahead), ahead) + axes[1] * clamp(linalg.dot(r, axes[1]), -aside, aside)
		from += a * share[i]
	}
	force.xy = (f.at - from).xy * (force.z / high)
	force += f.forward * (pitching / high) - f.left * (rolling / high)

	// ---- The legs
	for &pose, i in poses {
		if share[i] == 0 && p.up[i] || !stands[i] || p.does == .Flies {
			lifted := p.up[i] && lifts == i
			pose.speed = 8 if p.does != .Stands else 5
			to: [3]f64
			if p.up[i] {
				to = f.middle + f.forward * p.place.x + f.left * p.place.y
				to.z = f.ankles[1 - i].z + (d.placed.lift if lifted else -0.03)
			} else {
				to = f.middle + f.left * (d.apart if i == 0 else -d.apart) + f.speed * 0.15
				to.z = f.middle.z - d.stands if p.does != .Stands else f.ankles[1 - i].z - 0.02
			}
			pose.at = reaching(d, &f, i, to, 0)
			pose.at[.Tip] = -(f.roll + pose.at[.Sideways])
			// It comes down softly: pressing with all it has it would tip the machine over.
			SOFTLY :: 0.2
			if p.does == .Stands && !lifted do for joint in m.has do pose.torque[joint] = SOFTLY * d.joints[joint].motor.torque
			pose.unhook = p.up[i]
			continue
		}
		carry(m, w, d, i, at[i], force * share[i], {0, 0, spin * share[i]}, metre, &pose, p.does == .Stands)
	}
	return
}

// The leg brings this force from this point of the ground to the chassis.
@(private)
carry :: proc(m: ^Machine, w: ^physics.World, d: ^Design, leg: int, at, force, spin: [3]f64, metre: f32, pose: ^Pose, calm := true) {
	CALM :: 20                          // newton metres for each radian a second
	torques := carrying(m, w, d, leg, at, force, spin, metre)
	// Two joints could fold with the ankle staying where it is: the thigh and the part under the hock stay level.
	knee, hock := physics.state_of(w, joint_number(m, leg, .Knee)) or_else {}, physics.state_of(w, joint_number(m, leg, .Hock)) or_else {}
	FOLDS, FOLDING :: 2000, 60
	torques[.Hock] -= FOLDS * f64(knee.position + hock.position) + FOLDING * f64(knee.speed + hock.speed)
	if !m.coils[leg].held do torques[.Hock] -= d.coil.stiff * m.coils[leg].wound
	pose.torque, pose.free = torques, m.has
	// The hips' pieces are light, and turned by a quarter the leg swings around the same axis as the hip tips: then one of them could
	// swing by itself. A torque worked out once a step can't calm that, a damper within the step can.
	if calm do for joint in m.has do pose.drags[joint] = CALM
}

@(private)
underside :: proc "contextless" (d: ^Design) -> f64 {return d.parts[.Foot].half.z - d.parts[.Foot].middle.z - d.ankle}

@(private = "file")
wide :: proc "contextless" (v: [3]f32) -> [3]f64 {return {f64(v.x), f64(v.y), f64(v.z)}}

// Level: where the toes point, and left of that.
@(private)
foot_axes :: proc(m: ^Machine, w: ^physics.World, leg: int) -> [2][3]f64 {
	body, _ := physics.find(w, body_number(m, leg, .Foot))
	place, _ := physics.place_of(w, body)
	ahead := wide(linalg.quaternion128_mul_vector3(place.turn, [3]f32{1, 0, 0}))
	ahead.z = 0
	ahead /= max(linalg.length(ahead), 1e-6)
	return {ahead, {-ahead.y, ahead.x, 0}}
}

// What each joint of a leg turns with when the ground gives its foot this force at this point, and this torque, and the leg is at rest.
@(private = "file")
carrying :: proc(m: ^Machine, w: ^physics.World, d: ^Design, leg: int, at, force, spin: [3]f64, metre: f32) -> (torques: [Joint]f64) {
	hangs, moment: [3]f64          // the weight of the parts so far, and that times where it is
	#reverse for joint in ([?]Joint{.Sideways, .Turn, .Forward, .Slide, .Knee, .Hock, .Tip, .Ankle}) {
		if joint not_in m.has do continue
		body, _ := physics.find(w, body_number(m, leg, Part(joint)))
		place, _ := physics.place_of(w, body)
		mass, centre, _ := physics.mass_of(w, body)
		weight := [3]f64{0, 0, -f64(mass) * GRAVITY}
		hangs += weight
		moment += linalg.cross(wide(centre) / f64(metre), weight)
		point, axis := axis_of(d, joint)
		here := wide(place.at + linalg.quaternion128_mul_vector3(place.turn, vector(point - d.parts[Part(joint)].middle, metre))) / f64(metre)
		along := wide(linalg.quaternion128_mul_vector3(place.turn, axis))
		torques[joint] = -linalg.dot(along, linalg.cross(at - here, force) + spin + moment - linalg.cross(here, hangs))
	}
	return
}
