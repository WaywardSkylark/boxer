// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:fmt"
import "core:math"
import "core:math/linalg"

// Where a leg's parts are for given joints, which joints bring its foot to a place, and what its drives can turn with.

V3 :: [3]f64
M3 :: matrix[3, 3]f64
TURNS :: 8           // joints' axes in a leg, at most
CHAIN :: 6           // its parts
PULLS :: 16          // its drives

Turn :: struct {     // one axis of one joint
	link:   int,     // the first part of the chain that moves with it
	axis:   V3,      // as drawn
	limits: [2]f64,
}
Pull :: struct {
	drive:  int,     // in the plan
	levers: [TURNS]f64,
	most:   f64,     // newton; newton metres of a motor
	speed:  f64,
	both:   bool,
	stiff:  f64,     // of the tendon, newton for each metre. 0: it has none
	back:   f64,
	cost:   f64,
}
Leg_Def :: struct {
	bones:  [CHAIN]int,        // in the body, from the trunk outwards
	links:  int,
	turns:  [TURNS]Turn,
	count:  int,
	carries: int,              // the first turns of them bring the foot to its place, the others hold it level
	pulls:  [PULLS]Pull,
	drives: int,
	root:   V3,                // of its first joint, as drawn
	home:   V3,                // the point that is brought to a place: the ankle of a flat foot, else the tip
	flat:   bool,
	sole:   [4]V3,             // points on the ground, from `home`, as drawn
	soles:  int,
	reach:  f64,               // from the root to `home`, stretched
	mass:   f64,
	light:  f64,               // what of it moves with the foot when it is stretched, kilograms
	quick:  f64,               // about the most its foot can gain, metres a second squared
	set:    int,               // the legs of one set swing together
	grip, claws: f64,
	springs: [TURNS]Spring,    // beside the drives
	strong: [TURNS][2]f64,     // the most it turns with, to fewer and to more degrees
}

Spring :: struct {
	stiff, rest: f64,        // newton metres for each radian, loose at `rest`
	clutch: bool,            // else it is always hooked in
	throws: f64,             // seconds: the leg's way from one side to the other by this spring alone
}

// A leg as it is: every part's joint and how it is turned from the drawing.
Shape :: struct {
	at:    [CHAIN]V3,
	turn:  [CHAIN]M3,
	axis:  [TURNS]V3,          // as they lie now, more degrees around them
	home:  V3,
}

@(private)
around :: proc "contextless" (axis: V3, angle: f64) -> M3 {
	s, c := math.sincos(angle)
	x, y, z, t := axis.x, axis.y, axis.z, 1 - c
	return M3{
		t * x * x + c, t * x * y - s * z, t * x * z + s * y,
		t * x * y + s * z, t * y * y + c, t * y * z - s * x,
		t * x * z - s * y, t * y * z + s * x, t * z * z + c,
	}
}

// Every part that ends on the ground makes a leg, up to the trunk. Or, `free`, every limb that doesn't.
@(private)
legs_of :: proc(b: ^Body, out: ^[dynamic]Leg_Def, free := false) -> Problem {
	next: for bone, last in b.bones {
		if bone.of < 0 do continue
		if free {
			for other in b.bones do if other.of == last do continue next
			for i := last; i >= 0; i = b.bones[i].of do if len(b.bones[i].touches) > 0 do continue next
			if card(bone.free) == 0 do continue
		} else if len(bone.touches) == 0 do continue
		// Toes ride on a flat foot. shortcut: they don't bend, a joint of their own when the push off the toes counts.
		if !free && len(b.bones[bone.of].touches) >= 3 do continue
		l: Leg_Def
		up: [CHAIN]int
		for i := last; b.bones[i].of >= 0; i = b.bones[i].of {
			if l.links == CHAIN do return problem_of("%s: more than %d parts to the trunk", bone.name, CHAIN)
			up[l.links] = i
			l.links += 1
		}
		for i in 0 ..< l.links do l.bones[i] = up[l.links - 1 - i]
		l.flat = len(bone.touches) >= 3
		l.root = b.bones[l.bones[0]].root
		part := b.plan.parts[bone.part]
		l.grip, l.claws = part.grip, part.claws
		l.home = bone.end if free else bone.root if l.flat else linalg.lerp(bone.touches[0], bone.touches[len(bone.touches) - 1], f64(0.5))
		l.soles = min(len(bone.touches), len(l.sole)) if l.flat else 0 if free else 1
		for i in 0 ..< l.soles do l.sole[i] = (bone.touches[i] - l.home) if l.flat else 0
		if l.flat do for toe in b.bones do if toe.of == last {
			l.mass += toe.mass
			for at in toe.touches do if l.soles < len(l.sole) {
				l.sole[l.soles] = at - l.home
				l.soles += 1
			}
		}
		for i in 0 ..< l.links {
			on := b.bones[l.bones[i]]
			l.mass += on.mass
			if l.flat && i == l.links - 1 do l.carries = l.count
			for axis in on.free {
				if l.count == TURNS do return problem_of("%s: more than %d axes in one leg", bone.name, TURNS)
				LOCAL := [Axis]V3{.sideways = {1, 0, 0}, .turn = {0, 0, 1}, .forward = {0, -1, 0}}
				l.turns[l.count] = {link = i, axis = on.frame * LOCAL[axis] * (-1 if on.mirrored else 1), limits = on.limits[axis]}
				for d, number in b.plan.drives do for name, k in d.over {
					part, which, _ := joint_named(b, name)
					if part != on.part || which != axis do continue
					if d.kind == .spring {
						l.springs[l.count] = {stiff = d.torque / abs(math.to_radians(d.wind)), rest = math.to_radians(d.rest), clutch = d.clutch}
						continue
					}
					n := -1
					for p, j in l.pulls[:l.drives] do if p.drive == number do n = j
					if n < 0 {
						if l.drives == PULLS do return problem_of("%s: more than %d drives in one leg", bone.name, PULLS)
						n = l.drives
						l.drives += 1
						motor := d.kind == .motor
						l.pulls[n] = {drive = number, most = d.torque if motor else d.force, speed = d.speed, both = motor, back = d.tendon.back, cost = d.cost}
						if d.tendon.stretch > 0 do l.pulls[n].stiff = d.force / d.tendon.stretch
					}
					l.pulls[n].levers[l.count] = 1 if d.kind == .motor else d.lever[k]
				}
				l.count += 1
			}
		}
		if !l.flat do l.carries = l.count
		if l.carries == 0 do return problem_of("%s: nothing in this leg turns", bone.name)
		for i in 0 ..< l.count {
			for p in l.pulls[:l.drives] {
				t := p.levers[i] * p.most
				l.strong[i][1] += abs(t) if p.both else max(t, 0)
				l.strong[i][0] += abs(t) if p.both else max(-t, 0)
			}
			spring := l.springs[i]
			if spring.clutch do spring = {}      // not always there to count on
			l.strong[i][1] += max(spring.stiff * (spring.rest - l.turns[i].limits[0]), 0)
			l.strong[i][0] += max(spring.stiff * (l.turns[i].limits[1] - spring.rest), 0)
			if l.strong[i] == 0 && free do continue next
			if l.strong[i] == 0 do return problem_of("%s: nothing drives the axis of %s", bone.name, b.bones[l.bones[l.turns[i].link]].name)
		}
		at := l.root
		for i in 1 ..< l.links {
			l.reach += linalg.length(b.bones[l.bones[i]].root - at)
			at = b.bones[l.bones[i]].root
		}
		if !l.flat do l.reach += linalg.length(l.home - at)
		for i in l.bones[:l.links] {
			far := linalg.length(b.bones[i].middle - l.root) / l.reach
			l.light += b.bones[i].mass * far * far
		}
		hip: f64
		for i in 0 ..< l.count do if l.turns[i].link == 0 do hip = max(hip, min(l.strong[i][0], l.strong[i][1]))
		l.quick = hip / (l.light * l.reach)
		drawn := shape_of(b, &l, {})
		for &spring, k in l.springs[:l.count] do if spring.clutch {
			turning := 0.01
			for bone, n in l.bones[:l.links] do if n >= l.turns[k].link {
				way := linalg.cross(drawn.axis[k], b.bones[bone].middle - drawn.at[l.turns[k].link])
				turning += b.bones[bone].mass * 1.1 * linalg.dot(way, way)
			}
			spring.throws = math.PI * math.sqrt(turning / spring.stiff)
		}
		append(out, l)
	}
	if len(out) == 0 && !free do return problem_of("%s: nothing in it touches the ground", b.plan.name)
	return {}
}

shape_of :: proc(b: ^Body, l: ^Leg_Def, angles: [TURNS]f64) -> (s: Shape) {
	turn := M3(1)
	at := l.root
	drawn := l.root
	k := 0
	for i in 0 ..< l.links {
		root := b.bones[l.bones[i]].root
		at += turn * (root - drawn)
		drawn = root
		for ; k < l.count && l.turns[k].link == i; k += 1 {
			s.axis[k] = turn * l.turns[k].axis
			turn = turn * around(l.turns[k].axis, angles[k])
		}
		s.at[i], s.turn[i] = at, turn
	}
	s.home = at + turn * (l.home - drawn)
	return
}

// How `home`, or another point that moves with the last part, goes with each axis.
@(private)
ways :: proc "contextless" (l: ^Leg_Def, s: ^Shape, point: V3) -> (j: [TURNS]V3) {
	for k in 0 ..< l.count do j[k] = linalg.cross(s.axis[k], point - s.at[l.turns[k].link])
	return
}

// The joints' speeds that move `home` so. No joint has to rush for a way the leg can hardly go.
@(private)
spins_for :: proc(l: ^Leg_Def, s: ^Shape, speed: V3) -> (spins: [TURNS]f64) {
	j := ways(l, s, s.home)
	m := M3(2e-3 * l.reach * l.reach)
	for k in 0 ..< l.carries do m += linalg.outer_product(j[k], j[k])
	x := linalg.inverse(m) * speed
	for k in 0 ..< l.carries do spins[k] = linalg.dot(j[k], x)
	return
}

// Bends the leg so that `home` comes to this place, from the angles it has. Both in the body as drawn. `level` is what the ground's
// up is there, for a flat foot. Gives how far it still is.
bring :: proc(b: ^Body, l: ^Leg_Def, angles: ^[TURNS]f64, to, level: V3, rounds := 4, back := 0.0) -> (s: Shape, off: f64) {
	s = shape_of(b, l, angles^)
	for round in 0 ..< rounds {
		e := to - s.home
		if round > 0 && linalg.length(e) < 1e-4 do break
		j := ways(l, &s, s.home)
		// A straight leg has no way to get shorter that a small turn would show: bend it a little first, to where the joint has room.
		if out := s.home - l.root; round == 0 && linalg.length(to - l.root) < linalg.length(out) - 5e-4 {
			bends := false
			for k in 0 ..< l.carries do if l.turns[k].link > 0 && linalg.dot(j[k], j[k]) > 1e-4 && abs(linalg.dot(j[k], out)) < 0.04 * linalg.length(j[k]) * linalg.length(out) {
				middle := (l.turns[k].limits[0] + l.turns[k].limits[1]) / 2
				angles[k] += 0.08 * math.sign(middle - angles[k])
				bends = true
			}
			if bends {
				s = shape_of(b, l, angles^)
				e, j = to - s.home, ways(l, &s, s.home)
			}
		}
		m := M3(1e-4)
		for k in 0 ..< l.carries do m += linalg.outer_product(j[k], j[k])
		// In the air, of all ways to be there slowly to the one most like the drawing: `back` of what the joints can turn without moving the foot.
		moves: V3
		for k in 0 ..< l.carries do moves -= j[k] * (back * angles[k])
		x := linalg.inverse(m) * (e - moves)
		for k in 0 ..< l.carries {
			angles[k] += clamp(linalg.dot(j[k], x) - back * angles[k], -0.3, 0.3)
			angles[k] = clamp(angles[k], l.turns[k].limits[0], l.turns[k].limits[1])
		}
		s = shape_of(b, l, angles^)
	}
	if l.flat do for _ in 0 ..< 2 {
		up := s.turn[l.links - 1] * V3{0, 0, 1}
		e := linalg.cross(up, level)
		for k in l.carries ..< l.count do angles[k] = clamp(angles[k] + linalg.dot(s.axis[k], e), l.turns[k].limits[0], l.turns[k].limits[1])
		s = shape_of(b, l, angles^)
	}
	return s, linalg.length(to - s.home)
}

// What the springs turn with now.
@(private)
springs_of :: proc "contextless" (l: ^Leg_Def, foot: ^Foot) -> (torques: [TURNS]f64) {
	for s, k in l.springs[:l.count] do if !s.clutch || foot.hooked[k] do torques[k] = s.stiff * ((foot.loose[k] if s.clutch else s.rest) - foot.angles[k])
	return
}

// Hooks a leg's springs in and out. In: where the joint passes the spring's loose angle, and the spring is loose just there, so that it
// brings no energy with it. Out: when it passes there again. What little is still in it then is given back, for the book.
// `air` is how long the leg may take for its way forward: slower than the spring throws it, the drives would only have to hold it back.
@(private)
hook :: proc "contextless" (l: ^Leg_Def, foot: ^Foot, air: f64) -> (gave, lost: f64) {
	for s, k in l.springs[:l.count] do if s.clutch {
		wound := foot.angles[k] - (foot.loose[k] if foot.hooked[k] else s.rest)
		passes := wound * foot.wound[k] <= 0
		if foot.hooked[k] do gave += s.stiff * (foot.wound[k] * foot.wound[k] - wound * wound) / 2
		foot.wound[k] = wound
		if !passes do continue
		if !foot.hooked[k] && air < 1.1 * s.throws {
			foot.hooked[k], foot.loose[k], foot.wound[k] = true, foot.angles[k], 0
		} else if foot.hooked[k] && air > 1.3 * s.throws {
			lost += s.stiff * wound * wound / 2
			foot.hooked[k] = false
			foot.wound[k] = foot.angles[k] - s.rest
		}
	}
	return
}

// What the drives can do of these torques beside the springs' own, and with which forces. `held` are the forces of the step before: a tendon takes up its part
// of the way, the muscle itself only the rest.
pull :: proc "contextless" (l: ^Leg_Def, asked, springs, speeds: [TURNS]f64, held: [PULLS]f64, dt: f64) -> (forces, shortens: [PULLS]f64, got: [TURNS]f64) {
	wanted := asked
	for i in 0 ..< l.count do wanted[i] -= springs[i]
	low, high: [PULLS]f64
	size: [TURNS]f64
	for i in 0 ..< l.count do size[i] = 1 / max(l.strong[i][0], l.strong[i][1])
	for p, n in l.pulls[:l.drives] {
		for i in 0 ..< l.count do shortens[n] += p.levers[i] * speeds[i]
		high[n] = p.most * clamp(1 - max(shortens[n], 0) / p.speed, 0, 1)
		if p.stiff > 0 {
			// Letting go, the tendon shortens by itself: the muscle has that much less way.
			high[n] = clamp((p.most * (1 - shortens[n] / p.speed) + held[n] * p.most / (p.stiff * dt * p.speed)) / (1 + p.most / (p.stiff * dt * p.speed)), 0, p.most)
		}
		if p.both do low[n] = -p.most * clamp(1 - max(-shortens[n], 0) / p.speed, 0, 1)
	}
	rest := wanted
	for _ in 0 ..< 24 {
		change: f64
		for p, n in l.pulls[:l.drives] {
			if p.most <= 0 do continue
			up, under: f64
			under = 0.002 / (p.most * p.most)
			up = -under * forces[n]
			for i in 0 ..< l.count {
				a := p.levers[i] * size[i]
				up += a * rest[i] * size[i]
				under += a * a
			}
			to := clamp(forces[n] + up / under, low[n], high[n])
			by := to - forces[n]
			if by == 0 do continue
			forces[n] = to
			change = max(change, abs(by) / p.most)
			for i in 0 ..< l.count do rest[i] -= p.levers[i] * by
		}
		if change < 1e-3 do break
	}
	got = asked - rest
	return
}

@(private)
problem_of :: proc(format: string, args: ..any) -> Problem {return {fmt.aprintf(format, ..args)}}
