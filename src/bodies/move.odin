// SPDX-License-Identifier: GPL-2.0-or-later
package bodies

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// Moves a body on its legs, however many: one body in the physics with all the weight, pushed only by the ground under standing feet, as
// hard as the drives at the joints can. Legs in the air have weight for their own drives and come down where they really are. The legs
// make two sets that take turns: a run for two legs, a trot for four, four and four for eight.
//
// After Raibert's hoppers (the foothold steers the speed, the push the height) and, for one body with light legs, Kim and others,
// arXiv 1909.06586. Left out: what a swinging leg does to the trunk, and the air.

GRAVITY :: 9.8

Wish :: struct {
	speed: [2]f64,       // metres a second, ahead and to the left
	turn:  f64,          // radians a second to the left
}
Foot :: struct {
	stands: bool,
	on:     physics.Handle,
	hold:   V3,          // where `home` is, in the body it stands on
	point:  V3,          // where it is in the own body, as drawn
	speed:  V3,          // of that, in the air
	ground: f64,         // its height where it stands or is going to
	left:   f64,         // and where it stood last
	over:   f64,         // the highest ground found on its way through the air
	aim:    V3,          // where it is going to, in the world
	most:   f64,         // how high the ground under the trunk may be taken, or the leg doesn't reach down there
	heel:   f64,         // radians a flat foot is tipped over its front edge
	angles, spins: [TURNS]f64,
	held:   [PULLS]f64,  // newton
	hooked: [TURNS]bool, // the springs with a clutch,
	loose:  [TURNS]f64,  // the angle where each was loose when it was hooked in,
	wound:  [TURNS]f64,  // and how far the joint was from there in the last step
	push:   V3,          // newton on the body in the last step
	weak:   f64,         // the part of its share of the push it could give
	wants:  [TURNS]f64,  // newton metres that were wanted of a joint too weak for them, before the load was shared around it. 0: it could
	lacks:  [TURNS]f64,  // and the part of that it couldn't give
	turning: V3,         // what the limb turns with about the trunk's centre, newton metre seconds
	swung:  bool,        // it was in the air the step before
	along:  V3,          // the speed that friction has brought its hold to, in the world, level
}
Book :: struct {
	work:   f64,         // joules the drives gave
	taken:  f64,         // and took back
	cost:   f64,         // for holding
	tendon: f64,         // lost in the tendons
	knocks: f64,         // when feet came down
	springs: f64,        // those with a clutch gave, less what they took up: what is in them and in `clutches` is missing here
	clutches: f64,       // lost when a spring was let go
	rounding: f64,
}
Mover :: struct {
	first:   u64,
	mass:    f64,
	inertia: V3,
	centre:  V3,         // of mass, as drawn
	legs:    []Leg_Def,  // borrowed from the arena of the Body
	feet:    []Foot,
	limbs:   []Leg_Def,  // that carry no foot
	hands:   []Foot,     // of those
	against: f64,        // how much of the leg's angle on their side they go the other way
	balance: Balance,
	nature:  Nature,
	habits:  Habits,
	catch:   Catch,
	spun:    f64,        // how fast it turned about the upright the step before
	twist:   V3,         // newton metres its own limbs turn the trunk with now
	twists:  bool,       // the trunk feels its legs and limbs turn about the upright. Off: neither, as if one took back what the other gives
	tall:    f64,        // the trunk's middle over the ground, standing
	hips:    f64,        // the legs' roots over it
	sweep:   f64,        // how far a foot may go to each side of its place
	time:    [2]f64,     // since the set came down or left
	from:    [2]f64,     // how far the set's feet were ahead of their places when they came down
	lasts:   [2]f64,     // and how long it was to stand
	goes:    bool,
	readies: bool,       // shifts its weight before the first step
	broad:   bool,       // one set alone can hold it level
	heading: f64,        // radians to the left, where it should look
	speed:   [2]f64,
	more:    f64,        // metres a second, learned: what a walk must be planned faster to come out as wished
	shifts:  [2]f64,     // metres: how far the spot is from the plan's
	trim:    [2]f64,     // metres, learned: feet further back or to the side keep the speed
	energy:  f64,
	grip:    f64,        // of the ground. The caller says it
	trusts:  f64,        // the grip it plans its turns with. 0: the ground's own, as if it always knew
	skids:   f64,        // newton seconds along the ground that its feet asked for and the ground did not hold
	floor:   f64,        // the height of the ground under the trunk, of the plane through the feet
	slope:   [2]f64,     // of that plane, along x and y of the world
	climbs:  f64,        // metres a second, how fast that height changes for the trunk
	fallen:  bool,
	book:    Book,
	stays, flies: f64,   // seconds, of the last step
	short:   []f64,      // for each leg, the worst part a joint had of what was asked, lately
	weakest: [TURNS]f64, // seconds, of each joint of any leg: how long and how far it couldn't give what was wanted of it
	missed:  f64,        // the part of the wanted push that no sharing could give, in the last step
}
Seen :: struct {
	at, speed, ahead: V3,
	stored, front:    f64,
	fallen:           bool,
}

seen :: proc(m: ^Mover, w: ^physics.World, metre: f32) -> (s: Seen) {
	t := trunk_of(m, w, metre)
	s = {at = t.centre, speed = t.speed, ahead = t.turn * V3{1, 0, 0}, stored = m.energy, fallen = m.fallen}
	for &l in m.legs do for p in l.sole[:l.soles] do s.front = max(s.front, l.home.x + p.x)
	return
}

// Stands it at this place: the ground under its middle.
start :: proc(m: ^Mover, w: ^physics.World, b: ^Body, first: u64, ground: V3, metre: f32) -> (problem: Problem) {
	context.allocator = arena_of(b)
	list := make([dynamic]Leg_Def)
	problem = legs_of(b, &list)
	if problem.text != "" do return
	limbs := make([dynamic]Leg_Def)
	problem = legs_of(b, &limbs, true)
	if problem.text != "" do return
	m^ = {first = first, legs = list[:], feet = make([]Foot, len(list)), short = make([]f64, len(list)), energy = b.plan.source.energy, limbs = limbs[:], hands = make([]Foot, len(limbs)), nature = b.plan.balance, against = AGAINST, grip = 0.8}
	m.habits = b.plan.habits
	sets(m)

	for bone in b.bones {
		m.mass += bone.mass
		m.centre += bone.middle * bone.mass
	}
	m.centre /= m.mass
	shapes := make([dynamic]physics.Shape)
	in_leg := make([]bool, len(b.bones))
	for &l in m.legs do for i in l.bones[:l.links] do in_leg[i] = true
	for bone, i in b.bones do if bone.of >= 0 && in_leg[bone.of] do in_leg[i] = true
	for bone, i in b.bones {
		half := bone.half if bone.thick <= 0 else V3{bone.thick, bone.thick, linalg.length(bone.end - bone.root)} / 2
		k, q := half * half / 3, (bone.middle - m.centre)
		q *= q
		// Legs count with their weight at the hips: how they hang changes all the time.
		if in_leg[i] do q, k = 0, {0.01, 0.01, 0.01}
		m.inertia += bone.mass * (V3{k.y + k.z, k.x + k.z, k.x + k.y} + {q.y + q.z, q.x + q.z, q.x + q.y})
	}
	for bone, i in b.bones do if !in_leg[i] {
		half := bone.half if bone.thick <= 0 else V3{bone.thick / 2, bone.thick / 2, linalg.length(bone.end - bone.root) / 2}
		if bone.thick > 0 do half = linalg.abs(bone.end - bone.root) / 2 + bone.thick / 2
		append(&shapes, physics.Shape{solid = physics.Box{units(half, metre)}, place = {units(bone.middle, metre), 1}, density = f32(bone.mass / (8 * half.x * half.y * half.z)) / (metre * metre * metre), friction = 0.6})
	}
	for &l in m.legs {
		half := V3{0.04, 0.04, 0.04}
		append(&shapes, physics.Shape{solid = physics.Box{units(half, metre)}, place = {units(l.root, metre), 1}, density = f32(l.mass / (8 * half.x * half.y * half.z)) / (metre * metre * metre), friction = 0.6})
	}

	low: f64
	for &l in m.legs {
		for p in l.sole[:l.soles] do low = min(low, l.home.z + p.z)
		m.hips += (l.root.z) / f64(len(m.legs))
	}
	m.tall = -low
	m.sweep = 1e9
	for &l in m.legs {
		beside := l.home - l.root
		m.tall = min(m.tall, math.sqrt(max((0.97 * l.reach) * (0.97 * l.reach) - beside.x * beside.x - beside.y * beside.y, 0.01)) - l.root.z + (l.home.z - low))
	}
	for &l in m.legs {
		beside, deep := l.home - l.root, 0.84 * (m.tall + l.root.z - (l.home.z - low))
		m.sweep = min(m.sweep, math.sqrt(max((m.habits.straight * l.reach) * (m.habits.straight * l.reach) - beside.y * beside.y - deep * deep, 0.0025)) - abs(beside.x), 0.8 * (m.tall + m.hips))
	}
	// And no further than its joints let it.
	for &l in m.legs do for side in ([2]f64{-1, 1}) do for m.sweep > 0.05 {
		angles: [TURNS]f64
		for k in 0 ..< l.count do angles[k] = 0.15 * (l.turns[k].limits[0] + l.turns[k].limits[1])
		to := l.home + {side * m.sweep, 0, 0}
		to.z = l.root.z - 0.92 * (m.tall + l.root.z - (l.home.z - low))
		if _, off := bring(b, &l, &angles, to, {0, 0, 1}, 60); off < 0.01 do break
		m.sweep *= 0.95
	}
	m.sweep = max(m.sweep, 0.05)

	at := ground + {0, 0, m.tall}
	if _, err := physics.create(w, {number = first, kind = .Free, place = {units(at, metre), 1}, gravity = 1, shapes = shapes[:]}); err != .None do return problem_of("the world doesn't take it: %v", err)
	t := trunk_of(m, w, metre)
	m.floor = ground.z
	for &foot, i in m.feet {
		l := &m.legs[i]
		foot.weak = 1
		foot.point = l.home
		foot.point.z = low - m.tall - low + (l.home.z - low)
		// A stretched leg can't tell which way to bend: towards where its joints have more room.
		for k in 0 ..< l.count do foot.angles[k] = 0.15 * (l.turns[k].limits[0] + l.turns[k].limits[1])
		off: f64
		_, off = bring(b, l, &foot.angles, foot.point, {0, 0, 1}, 60)
		if off > 0.01 do return problem_of("%s: the leg can't stand, its foot stays %.0f mm away", b.bones[l.bones[l.links - 1]].name, off * 1000)
		hit, found := physics.ray(w, units(t.at + foot.point + {0, 0, 0.2}, metre), units({0, 0, -1}, metre), t.body)
		if !found do continue
		foot.ground, foot.left = ground.z, ground.z
		stand_on(w, &foot, hit.body, t.at + foot.point, metre)
	}
	return
}

// Which legs swing together: every second one along each side, and the other way round on the other side.
@(private = "file")
sets :: proc(m: ^Mover) {
	for &l, i in m.legs {
		before := 0
		for &other, j in m.legs do if j != i && (other.home.y >= 0) == (l.home.y >= 0) && (other.home.x > l.home.x || other.home.x == l.home.x && j < i) do before += 1
		l.set = (before + (0 if l.home.y >= 0 else 1)) % 2
	}
	m.broad = true
	for set in 0 ..< 2 {
		rear, fore := f64(1e9), f64(-1e9)
		for &l in m.legs do if l.set == set do rear, fore = min(rear, l.home.x), max(fore, l.home.x)
		if fore - rear < 0.3 * (m.legs[0].root.z - m.legs[0].home.z) do m.broad = false
	}
}

// ---- Small things

@(private)
units :: proc "contextless" (v: V3, metre: f32) -> [3]f32 {return {f32(v.x), f32(v.y), f32(v.z)} * metre}
@(private)
metres :: proc "contextless" (v: [3]f32, metre: f32) -> V3 {return {f64(v.x), f64(v.y), f64(v.z)} / f64(metre)}

@(private)
Trunk :: struct {
	body:                    physics.Handle,
	at, centre, speed, spin: V3,
	turn:                    M3,
}
@(private)
trunk_of :: proc(m: ^Mover, w: ^physics.World, metre: f32) -> (t: Trunk) {
	t.body, _ = physics.find(w, m.first)
	place, _ := physics.place_of(w, t.body)
	speed, spin, _ := physics.motion_of(w, t.body)
	_, centre, _ := physics.mass_of(w, t.body)
	t.at, t.centre, t.speed, t.spin = metres(place.at, metre), metres(centre, metre), metres(speed, metre), metres(spin, 1)
	for i in 0 ..< 3 {
		axis: [3]f32
		axis[i] = 1
		v := metres(linalg.quaternion128_mul_vector3(place.turn, axis), 1)
		t.turn[0, i], t.turn[1, i], t.turn[2, i] = v.x, v.y, v.z
	}
	return
}
@(private)
stand_on :: proc(w: ^physics.World, foot: ^Foot, on: physics.Handle, at: V3, metre: f32) {
	place, _ := physics.place_of(w, on)
	foot.on, foot.stands = on, true
	foot.hold = metres(linalg.quaternion128_mul_vector3(conj(place.turn), units(at, metre) - place.at), metre)
	moves, _ := physics.speed_at(w, on, units(at, metre))
	foot.along = metres({moves.x, moves.y, 0}, metre)
}
// Does the ground run away from under a foot? Friction pulls the hold along, by no more than `pulls`, metres a second squared: a stone
// kicked out from under it is soon ahead of that. A deck or a lift is not, however fast it goes.
@(private)
runs_away :: proc "contextless" (foot: ^Foot, ground: V3, pulls, dt: f64) -> bool {
	SLIPS :: 0.5         // metres a second
	way := V3{ground.x, ground.y, 0} - foot.along
	ahead := linalg.length(way)
	if ahead <= pulls * dt { foot.along += way; return false }
	foot.along += way * (pulls * dt / ahead)
	return ahead - pulls * dt > SLIPS
}
@(private)
held_at :: proc(w: ^physics.World, foot: ^Foot, metre: f32) -> (at, speed: V3, ok: bool) {
	place, there := physics.place_of(w, foot.on)
	if !there do return
	world := place.at + linalg.quaternion128_mul_vector3(place.turn, units(foot.hold, metre))
	moves, _ := physics.speed_at(w, foot.on, world)
	return metres(world, metre), metres(moves, metre), true
}
@(private)
speed_at :: proc "contextless" (t: ^Trunk, at: V3) -> V3 {return t.speed + linalg.cross(t.spin, at - t.centre)}

// ---- One step

@(private)
Course :: struct {
	nose:             f64,         // radians to the left, where the trunk looks
	ahead, left:      V3,          // level
	going, sideways:  f64,
	stays, flies:     f64,         // seconds. Flies below 0: both sets stand that long
	from, till:       f64,         // of a foot from its place
	beside:           f64,
	gains:            [2]f64,      // metres a second squared
	turns:            f64,
	high:             f64,         // the trunk's middle over the ground when a set comes down
	tips:             f64,         // seconds: how fast a body tips over a foot
	walks:            f64,         // 1: it walks on feet too few to hold it level, 0: it runs, or stands broad
	step:             f64,         // seconds from one set's coming down to the other's
}

@(private = "file")
course_of :: proc(m: ^Mover, t: ^Trunk, wish: Wish, dt: f64) -> (c: Course) {
	nose := t.turn * V3{1, 0, 0}
	c.ahead = linalg.normalize(V3{nose.x, nose.y, 0})
	c.nose = math.atan2(c.ahead.y, c.ahead.x)
	// Two legs go where it is to look, not where the trunk swings to and fro. A dog aimed so falls at its first step.
	if !m.broad do c.ahead.y, c.ahead.x = math.sincos(c.nose + clamp(math.remainder(m.heading - c.nose, math.TAU), -0.4, 0.4))
	c.left = {-c.ahead.y, c.ahead.x, 0}
	c.going, c.sideways = linalg.dot(t.speed, c.ahead), linalg.dot(t.speed, c.left)
	hip := m.tall + m.hips
	beat := math.sqrt(hip / GRAVITY)          // seconds, what a leg of this length takes for everything

	SLOWER :: 0.45                            // of a g
	for &v, i in m.speed {
		most := (m.habits.gathers if abs(wish.speed[i]) > abs(v) else SLOWER) * GRAVITY * dt
		v += clamp(wish.speed[i] - v, -most, most)
	}
	near := 0.25 * GRAVITY * beat * 2
	m.speed.x = clamp(m.speed.x, c.going - near, c.going + near)

	going := abs(c.going)
	// From walking to running, in parts of the speed at which a leg of this length would leave the ground.
	// Two legs change over later, about where people do, and by what is wished: their speed swings too much within a step.
	WALKS, RUNS := 0.40, 0.75
	if !m.broad do WALKS, RUNS = 0.70, 0.90
	runs := clamp(((going if m.broad else abs(m.speed.x)) / math.sqrt(GRAVITY * hip) - WALKS) / (RUNS - WALKS), 0, 1)
	c.stays = min(math.lerp(m.habits.stays[0], m.habits.stays[1], runs) * beat, 2 * m.sweep / max(going, 0.01))
	c.flies = max((math.lerp(m.habits.swings[0], m.habits.swings[1], runs) * beat - c.stays) / 2, -0.35 * c.stays)
	step := c.stays + c.flies
	KEEPS := m.habits.keeps
	if m.goes do for wrong, i in ([2]f64{m.speed.x - c.going, m.speed.y - c.sideways}) do m.trim[i] = clamp(m.trim[i] + 0.06 * wrong * dt, -0.12 * hip, 0.12 * hip)
	if m.goes && !m.broad && c.flies <= 0 do m.more = clamp(m.more + 0.3 * (m.speed.x - c.going) * dt, -0.5, 1)
	c.gains.x = clamp(KEEPS * (m.speed.x - c.going) / step, -0.5 * GRAVITY, 0.4 * GRAVITY)
	pulls := 0.5 * GRAVITY * min(m.trusts if m.trusts > 0 else m.grip, 1)
	c.turns = clamp(wish.turn, -pulls / max(going, 1), pulls / max(going, 1))
	c.gains.y = c.going * c.turns
	tall := m.tall + m.centre.z
	// The body tips over the standing foot like a pendulum on its head: `tips` seconds is its measure.
	tips := math.sqrt(tall / GRAVITY)
	even := tips * math.tanh(c.stays / 2 / tips)         // the foot this many seconds ahead keeps the speed
	turns_it := tips / math.sinh(step / tips) * step     // and a foot further by this for each m/s² changes it
	c.tips, c.step, c.walks = tips, step, 0 if m.broad else 1 - clamp(runs * 2, 0, 1)
	aside := 0 if m.broad && c.flies <= 0 else -c.gains.x * turns_it - m.trim.x
	way := c.going * even
	c.from, c.till = clamp(way + aside, -m.sweep, m.sweep), clamp(-way + aside, -m.sweep, m.sweep)
	c.beside = c.sideways * c.stays / 2 if m.broad else c.sideways * even + KEEPS / step * turns_it * (c.sideways - m.speed.y) - c.gains.y * turns_it - m.trim.y
	far := max(abs(c.from), abs(c.till))
	c.high = m.tall
	for &l in m.legs {
		beside := l.home - l.root
		x := abs(beside.x) + far * math.lerp(f64(1), 0.75, c.walks)      // a walker's heel comes up behind: not as low as for flat feet. Tried; under it a walk of 1 m/s stumbles
		c.high = min(c.high, math.sqrt(max((m.habits.straight * l.reach) * (m.habits.straight * l.reach) - beside.y * beside.y - x * x, 0.01)) - l.root.z + drop_of(&l))
	}
	m.stays, m.flies = c.stays, c.flies
	return
}
// `home` over the ground, for a flat foot.
@(private)
drop_of :: proc "contextless" (l: ^Leg_Def) -> (z: f64) {
	for p in l.sole[:l.soles] do z = max(z, -p.z)
	return
}

@(private)
standing :: proc(m: ^Mover, set: int) -> bool {
	for foot, i in m.feet do if m.legs[i].set == set && foot.stands do return true
	return false
}
// How far the set's feet are ahead of their places.
@(private = "file")
ahead_of :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, c: ^Course, set: int, metre: f32) -> (x: f64) {
	n: f64
	for &foot, i in m.feet do if m.legs[i].set == set && foot.stands {
		at, _, _ := held_at(w, &foot, metre)
		x += linalg.dot(at - t.at, c.ahead) - m.legs[i].home.x
		n += 1
	}
	return x / max(n, 1)
}

step :: proc(m: ^Mover, w: ^physics.World, b: ^Body, wish: Wish, dt: f64, metre: f32) {
	if m.fallen do return
	t := trunk_of(m, w, metre)
	if t.turn[2, 2] < 0.4 || t.at.z - m.floor < 0.45 * m.tall { m.fallen = true; return }
	c := course_of(m, &t, wish, dt)
	feel_ground(m, w, &t, &c, dt, metre)

	m.heading = c.nose + clamp(math.remainder(m.heading + c.turns * dt - c.nose, math.TAU), -0.4, 0.4)
	still := wish == {} && linalg.length(m.speed) < 0.05 && linalg.length(t.speed.xy) < 0.35
	if !m.goes && !still {
		m.goes = true
		m.trim, m.more = 0, 0
		m.time, m.lasts, m.from = 0, c.stays, 0
		if m.readies = !m.broad; !m.readies do lift(m, 1)
	}
	if m.readies {
		beside: f64
		for &l in m.legs do if l.set == 0 do beside += l.home.y
		falls := t.centre + t.speed * c.tips - sole_of(m, w, &c, 0, metre)
		if abs(linalg.dot(falls, c.left)) < 2 * abs(beside) / (1 + math.exp(c.step / c.tips)) || m.time[0] > 1 {
			m.readies, m.time = false, max(-c.flies, 0)
			lift(m, 1)
		}
	}
	left: [2]f64
	stand := [2]bool{standing(m, 0), standing(m, 1)}
	keep_up(m, w, &t, &c, stand, dt, metre)
	for set in 0 ..< 2 {
		m.time[set] += dt
		if !stand[set] do continue
		left[set] = m.lasts[set] - m.time[set]
		// With its heel up a foot stays longer than the sweep of flat ones: until the leg is too short.
		if x := ahead_of(m, w, &t, &c, set, metre) * math.sign(c.going); x < -1.05 * m.sweep && (m.broad || c.flies > 0) do left[set] = 0
	}
	// Whose turn is it?
	if m.goes && !m.readies do for set in 0 ..< 2 do if stand[set] && left[set] <= dt / 2 && (c.flies > 0 || stand[1 - set]) {
		if stand[1 - set] && m.time[1 - set] > m.time[set] do continue      // the one that stands longer goes first
		lift(m, set)
		stand[set] = false
	}
	until: [2]f64          // it should come down
	switch {
	case stand[0] && stand[1]:
	case stand[0]: until[1] = left[0] + c.flies
	case stand[1]: until[0] = left[1] + c.flies
	case:
		first := 0 if m.time[0] > m.time[1] else 1
		over, up := t.at.z - m.floor - c.high, t.speed.z
		inside := up * up + 2 * GRAVITY * over
		until[first] = (up + math.sqrt(inside)) / GRAVITY if inside > 0 else 0
		until[1 - first] = until[first] + c.stays + c.flies
	}
	power := b.plan.source.power if m.energy > 0 else 0
	for &foot, i in m.feet {
		gave, lost := hook(&m.legs[i], &foot, c.stays + 2 * c.flies)
		m.book.springs += gave
		m.book.clutches += lost
	}
	turn: V3
	hangs: f64
	for &foot, i in m.feet do if foot.stands do foot.swung = false
	else {
		was := foot.angles
		swing(m, w, b, &t, &c, i, until[m.legs[i].set], &power, dt, metre)
		// shortcut: the hips' reactions about the other axes are left out; when bodies tumble in the air they count too.
		all, weighs := turning_of(m, b, &m.legs[i], was, foot.angles, dt)
		turns := V3{0, 0, all.z}
		if foot.swung && !foot.stands {
			turn -= turns - foot.turning
			hangs += weighs
		}
		foot.turning, foot.swung = turns, !foot.stands
	}
	was := make([][TURNS]f64, len(m.hands), context.temp_allocator)
	for hand, i in m.hands do was[i] = hand.angles
	swing_limbs(m, b, &power, dt)
	for &hand, i in m.hands {
		turns, _ := turning_of(m, b, &m.limbs[i], was[i], hand.angles, dt)
		turn -= turns - hand.turning
		hand.turning = turns
	}
	// shortcut: feeling them a human falls in every third walk at 1.4 m/s; on by default when it walks as well as without.
	if m.twists {
		// A leg in the air has to be turned along with the trunk, and the trunk's own inertia knows nothing of it. What the feet gave in
		// the last step turns both.
		feet := m.inertia.z * (t.spin.z - m.spun) - m.twist.z * dt
		turn.z = (m.inertia.z * turn.z - hangs * feet) / (m.inertia.z + hangs)
	} else do turn.z = 0
	m.spun = t.spin.z
	m.twist = t.turn * turn / dt
	twist(w, &t, m.twist * dt, metre)
	if still && m.goes {
		all := true
		for foot in m.feet do all &= foot.stands
		if all do m.goes = false
	}
	if stand[0] || stand[1] do carry(m, w, b, &t, &c, stand, left, still, power, dt, metre)
}

after :: proc(m: ^Mover, w: ^physics.World, metre: f32) {
	t := trunk_of(m, w, metre)
	pressing: [4]physics.Pressing
	if physics.pressing(w, t.body, pressing[:]) > 0 do m.fallen = true
}

@(private = "file")
lift :: proc(m: ^Mover, set: int) {
	m.time[set] = 0
	for &foot, i in m.feet do if m.legs[i].set == set && foot.stands {
		foot.stands = false
		foot.push = 0
		foot.over = foot.left
		// The leg goes on as it went.
	}
}

// The middle of a set's soles on the ground.
@(private)
sole_of :: proc(m: ^Mover, w: ^physics.World, c: ^Course, set: int, metre: f32) -> (at: V3) {
	n: f64
	for &foot, i in m.feet do if m.legs[i].set == set && foot.stands {
		held, _, _ := held_at(w, &foot, metre)
		mid := middle_of(&m.legs[i])
		at += held + c.ahead * mid.x + c.left * mid.y
		n += 1
	}
	return at / max(n, 1)
}
@(private)
middle_of :: proc "contextless" (l: ^Leg_Def, heel := 0.0) -> (mid: V3) {
	n: f64
	for p in l.sole[:l.soles] do if bears(l, p, heel) {
		mid += p
		n += 1
	}
	return mid / max(n, 1)
}
// With the heel up only the front edge bears.
@(private)
bears :: proc "contextless" (l: ^Leg_Def, p: V3, heel: f64) -> bool {
	return heel <= 0 || p.x >= front_of(l) - 0.02
}

@(private = "file")
front_of :: proc "contextless" (l: ^Leg_Def) -> (x: f64) {
	x = -1e9
	for p in l.sole[:l.soles] do x = max(x, p.x)
	return
}

// Bends the leg to where its foot stands. If it is too short for that, or the ankle too stiff, the heel comes up and the foot rolls over
// its front edge, by no more than it takes.
@(private = "file")
plant :: proc(b: ^Body, l: ^Leg_Def, foot: ^Foot, to_body: M3) -> (s: Shape, off: f64) {
	level := to_body * V3{0, 0, 1}
	if !l.flat do return bring(b, l, &foot.angles, foot.point, level, 3)
	MOST :: 1.0
	flat := foot.point
	fore := to_body * V3{0, 0, 1}
	aside := linalg.normalize(linalg.cross(fore, V3{1, 0, 0}))
	edge := flat + linalg.cross(aside, fore) * front_of(l) - fore * drop_of(l)
	heel := max(foot.heel - 0.03, 0)
	for {
		tips := around(aside, heel)
		angles := foot.angles
		to := edge + tips * (flat - edge)
		s, off = bring(b, l, &angles, to, tips * level, 12)
		stops := false        // an ankle bent as far as it goes
		for k in l.carries ..< l.count do stops |= angles[k] <= l.turns[k].limits[0] || angles[k] >= l.turns[k].limits[1]
		if off < 0.003 && !stops || heel >= MOST {
			foot.angles, foot.heel, foot.point = angles, heel, to
			return
		}
		heel += 0.03
	}
}

// Books what the drives did in a step, and gives the watts.
@(private)
pay :: proc(m: ^Mover, b: ^Body, l: ^Leg_Def, foot: ^Foot, forces, shortens: [PULLS]f64, dt: f64) -> (watts: f64) {
	back := b.plan.source.back
	for p, n in l.pulls[:l.drives] {
		was, is := foot.held[n], forces[n]
		way := shortens[n] * dt
		if p.stiff > 0 {
			way += (is - was) / p.stiff
			if gives := (was * was - is * is) / (2 * p.stiff); gives > 0 do m.book.tendon += gives * (1 - p.back)
		}
		work := (is + was) / 2 * way
		part := abs(is) / max(p.most, 1)
		cost := p.cost * part * part * dt
		m.book.cost += cost
		if work > 0 do m.book.work += work
		else do m.book.taken -= work
		used := cost + (work if work > 0 else work * back)
		m.energy -= used
		watts += used / dt
		foot.held[n] = is
	}
	return
}

@(private = "file")
swing :: proc(m: ^Mover, w: ^physics.World, b: ^Body, t: ^Trunk, c: ^Course, i: int, until: f64, power: ^f64, dt: f64, metre: f32) {
	l, foot := &m.legs[i], &m.feet[i]
	drop := drop_of(l)
	// Level axes seen from the body.
	to_body := linalg.transpose(t.turn)
	place := c.ahead * (l.home.x + c.from) + c.left * (l.home.y + clamp(c.beside, -0.6 * m.tall, 0.6 * m.tall))
	place += linalg.cross(V3{0, 0, 1}, place) * (c.turns * until)
	if c.walks > 0 do place = linalg.lerp(place, walk_to(m, w, t, c, i, until, metre), c.walks)
	place = find_ground(m, w, t, c, i, place, until, metre)
	goal := place + {0, 0, (foot.ground - m.floor - c.high if c.flies > 0 else foot.ground - t.at.z - m.climbs * until) + drop}
	time := max(until, dt)
	fall := t.speed.z - GRAVITY * min(time, max(c.flies, 0))
	if c.flies <= 0 do goal.z += min(0.7 * max(until - 0.02, 0), 0.08 * m.tall)      // not along the ground
	pace := -c.ahead * c.going - c.left * c.sideways - V3{0, 0, clamp(fall, -2, 0)}
	go_round(m, b, t, c, i, &goal, &pace, &time)
	// Up on the way, then down.
	whole := max(m.time[l.set] + time, dt)
	if lifts := m.habits.rises * whole; time > lifts {
		half := time - lifts
		// A walker lifts its feet just over what is there, a runner far. A step to an unusual place, aside or to other ground, goes with the
		// knee well bent: such a leg is quicker and has room left.
		odd := max(abs(linalg.dot(place, c.left) - l.home.y), abs(foot.left - foot.ground)) - 0.05 * m.tall
		ahead := t.at + t.turn * foot.point + c.ahead * (0.15 * m.tall)
		if hit, found := physics.ray(w, units({ahead.x, ahead.y, t.at.z}, metre), units({0, 0, -2 * m.tall}, metre), t.body); found do foot.over = max(foot.over, metres(hit.at, metre).z)
		up := goal.z + max(foot.over - foot.ground, 0) + math.lerp(min(0.3, 0.1 + 0.08 * abs(c.going)), clamp(m.habits.clears + 5 * odd / m.tall, m.habits.clears, 0.2), c.walks) * (m.tall + m.hips)
		drive_foot(m, b, l, foot, to_body * goal, to_body * pace, to_body * V3{0, 0, 1}, up, max(half, dt), time, power, dt)
	} else do drive_foot(m, b, l, foot, to_body * goal, to_body * pace, {}, 0, 0, time, power, dt)

	// Down?
	under := c.flies <= 0 && until < 0.06 && t.at.z + (t.turn * foot.point).z < foot.ground + drop - 0.005 && m.time[l.set] > 0.6 * whole && linalg.length((to_body * goal - foot.point).xy) < 0.1 * m.tall
	if until > 1.5 * dt && !under do return
	world := t.at + t.turn * foot.point
	hit, found := physics.ray(w, units(world + {0, 0, 0.3}, metre), units({0, 0, -0.3 - drop - 0.03 - (0.05 if c.flies <= 0 else 0)}, metre), t.body)
	if !found || hit.normal.z < 0.5 do return
	at := metres(hit.at, metre) + {0, 0, drop}
	moves, _ := physics.speed_at(w, hit.body, hit.at)
	// The foot has not quite the ground's speed: a knock.
	past := speed_at(t, at) + t.turn * foot.speed - metres(moves, metre)
	// Still on its way: rather a little late than hard, as long as others stand.
	if !under && until > -0.1 && linalg.length(past.xy) > 1 + abs(c.going) && standing(m, 1 - l.set) do return
	// The trunk stands for all the weight, the leg's too: what the ground takes along itself from a foot that comes late, it takes there.
	// The nearer the foot is to the hip, the more of the leg's weight it feels: `light` is for a stretched one.
	far := foot.point - l.root
	light := min(l.light * l.reach * l.reach / max(linalg.dot(far, far), 1e-6), l.mass)
	_ = physics.push(w, t.body, units(V3{-past.x, -past.y, 0} * light, metre), units(t.centre, metre))
	m.book.knocks += light * linalg.dot(past, past) / 2
	stand_on(w, foot, hit.body, at, metre)
	foot.heel = 0
	foot.point = to_body * (at - t.at)
	foot.ground, foot.left = at.z - drop, at.z - drop
	if m.time[l.set] > 0.05 || m.lasts[l.set] == 0 do m.lasts[l.set] = c.stays
	m.time[l.set] = 0
	m.from[l.set] = linalg.dot(at - t.at, c.ahead) - l.home.x
}

// The foot's way through the air, seen from the body, and what that asks of the drives.
@(private = "file")
drive_foot :: proc(m: ^Mover, b: ^Body, l: ^Leg_Def, foot: ^Foot, goal, pace, up: V3, high, half, time: f64, power: ^f64, dt: f64) {
	wants: V3
	// Never to where only a stretched leg would reach: that has no way of its own to bend back. The trunk comes down to it.
	goal := goal
	if out := goal - l.root; linalg.length(out) > 0.98 * l.reach do goal = l.root + out * (0.98 * l.reach / linalg.length(out))
	// Where the leg really has it: a stretched one doesn't quite reach the place it stood on.
	at := shape_of(b, l, foot.angles)
	foot.point = at.home
	// At the end the ground's speed counts, not the last centimetres.
	LATE :: 0.04
	time := max(time, math.sqrt(6 * linalg.length(goal - foot.point) / (4 * l.quick)) if time > 0 else 0)
	if time > LATE do wants = 6 * (goal - foot.point) / (time * time) - (4 * foot.speed + 2 * pace) / time
	else do wants = (pace - foot.speed) / max(time, 2 * dt)
	if half > 0 {
		z, vz := linalg.dot(foot.point, up), linalg.dot(foot.speed, up)
		lifts := 6 * (high - z) / (half * half) - 4 * vz / half if half > LATE else -vz / max(half, 2 * dt)
		wants += up * (lifts - linalg.dot(wants, up))
	}
	speed := foot.speed + wants * dt
	angles := foot.angles
	_, _ = bring(b, l, &angles, foot.point + (foot.speed + speed) / 2 * dt, {0, 0, 1}, 2, 0.03)
	// Every joint does what it can, and the leg goes as that makes it.
	heavy: [TURNS][TURNS]f64
	for bone, n in l.bones[:l.links] {
		on := b.bones[bone]
		middle := at.at[n] + at.turn[n] * (on.middle - on.root)
		j := ways(l, &at, middle)
		for k in 0 ..< l.count do for i in 0 ..< l.count do if max(l.turns[k].link, l.turns[i].link) <= n do heavy[k][i] += on.mass * 1.1 * linalg.dot(j[k], j[i])
	}
	torques, gains, fixed, got: [TURNS]f64
	forces, shortens: [PULLS]f64
	springs := springs_of(l, foot)
	does: [TURNS]enum {As_Wished, What_It_Can, Stopped}
	for k in 0 ..< l.count {
		heavy[k][k] += 0.01
		spin := clamp((angles[k] - foot.angles[k]) / dt, -40, 40) if k < l.carries else clamp((angles[k] - foot.angles[k]) * 20, -20, 20)
		most := 1.5 * max(l.strong[k][0], l.strong[k][1]) / heavy[k][k]
		fixed[k] = clamp((spin - foot.spins[k]) / dt, -most, most)
	}
	// Where one joint can't, the others are asked for what fits what it does: a knee turned for a thigh that doesn't follow only runs into
	// its stop. And a stop holds its joint without the drives.
	for _ in 0 ..< 5 {
		rows, given := heavy, got
		for k in 0 ..< l.count do if does[k] != .What_It_Can {
			rows[k], given[k] = {}, fixed[k]
			rows[k][k] = 1
		}
		gains = solve(rows, given, l.count)
		for k in 0 ..< l.count do switch does[k] {
		case .As_Wished:
			torques[k] = 0
			for i in 0 ..< l.count do torques[k] += heavy[k][i] * gains[i]
		case .Stopped: torques[k] = 0
		case .What_It_Can:
		}
		forces, shortens, got = pull(l, torques, springs, foot.spins, foot.held, dt)
		again := false
		for k in 0 ..< l.count {
			to := foot.angles[k] + (foot.spins[k] + gains[k] * dt) * dt
			held := clamp(to, l.turns[k].limits[0], l.turns[k].limits[1])
			if does[k] != .Stopped && abs(held - to) > 1e-7 {
				does[k], fixed[k], again = .Stopped, ((held - foot.angles[k]) / dt - foot.spins[k]) / dt, true
			} else if does[k] == .As_Wished && abs(got[k] - torques[k]) > 0.03 * max(l.strong[k][0], l.strong[k][1]) {
				does[k], again = .What_It_Can, true
			}
		}
		if !again do break
	}
	for k in 0 ..< l.count {
		is := clamp(foot.angles[k] + (foot.spins[k] + gains[k] * dt) * dt, l.turns[k].limits[0], l.turns[k].limits[1])
		foot.spins[k] = (is - foot.angles[k]) / dt
		foot.angles[k] = is
	}
	s := shape_of(b, l, foot.angles)
	foot.speed = (s.home - foot.point) / dt
	foot.point = s.home
	power^ -= max(pay(m, b, l, foot, forces, shortens, dt), 0)
}

@(private)
Point :: struct {
	leg:   int,
	at:    V3,           // world
	from:  V3,           // the centre
	push:  V3,
	off:   bool,
}

JUMPS :: 0.07        // radians in one step
HOLDS :: 0.03        // of the turning, in weights times hip heights
@(private = "file")
carry :: proc(m: ^Mover, w: ^physics.World, b: ^Body, t: ^Trunk, c: ^Course, stand: [2]bool, left: [2]f64, still: bool, power, dt: f64, metre: f32) {
	weight := m.mass * GRAVITY
	hip := m.tall + m.hips
	to_body := linalg.transpose(t.turn)
	points: [64]Point
	count := 0
	shapes: [32]Shape
	moves: [32]V3
	middle: V3
	legs: f64
	rear, fore := f64(1e9), f64(-1e9)
	for &foot, i in m.feet {
		if !foot.stands do continue
		l := &m.legs[i]
		at, speed, there := held_at(w, &foot, metre)
		if !there { foot.stands = false; continue }
		moves[i] = speed
		before := foot.point
		foot.point = to_body * (at - t.at)
		was, heel := foot.angles, foot.heel
		off: f64
		shapes[i], off = plant(b, l, &foot, to_body)
		if runs := runs_away(&foot, speed, 0.95 * math.sqrt(l.grip * m.grip) * GRAVITY + l.claws / m.mass, dt); runs || off > 0.03 * l.reach + 0.01 {
			// No hold: the leg goes on as it went. The way to where the hold should be was on paper only, no drive gave that speed.
			foot.angles, foot.heel, foot.point = was, heel, shape_of(b, l, was).home
			foot.stands = false
			m.time[l.set] = 0
			continue
		}
		// How fast the joints go, from how fast the foot goes: a stretched leg's angles jump about.
		foot.speed = (foot.point - before) / dt
		// So was the way of a heel that comes up all at once.
		if foot.heel > heel + JUMPS do foot.speed = to_body * (speed - speed_at(t, at))
		foot.spins = spins_for(l, &shapes[i], foot.speed)
		for k in l.carries ..< l.count do foot.spins[k] = clamp((foot.angles[k] - was[k]) / dt, -15, 15)
		middle += at
		legs += 1
		x := linalg.dot(at - t.at, c.ahead)
		rear, fore = min(rear, x), max(fore, x)
		for s in l.sole[:l.soles] {
			if count == len(points) do break
			if !bears(l, s, foot.heel) do continue
			p := &points[count]
			count += 1
			p.leg = i
			p.at = at + (c.ahead * s.x + c.left * s.y + {0, 0, s.z} if l.flat else 0)
			p.from = p.at - t.centre
		}
	}
	if legs == 0 do return
	middle /= legs
	from := middle - t.centre

	// What the body should get: a push, and a torque around its centre.
	push, torque: V3
	// A broad body lies as the ground does, a narrow one stands upright on it.
	lies := linalg.normalize(V3{-m.slope.x, -m.slope.y, 1}) if m.broad else V3{0, 0, 1}
	up := linalg.normalize(lies * GRAVITY + c.left * c.gains.y + c.ahead * c.gains.x * 0.3 * (1 - c.walks))
	lean := linalg.cross(t.turn * V3{0, 0, 1}, up)
	quick := 0.5 / math.sqrt(hip / GRAVITY)
	stiff, damps := 20 * quick * quick * 4, 5.5 * quick * 2
	local := to_body * (lean * stiff - (t.spin - {0, 0, t.spin.z}) * damps)
	torque = t.turn * (local * m.inertia)
	torque.z = m.inertia.z * (30 * quick * quick * math.remainder(m.heading - c.nose, math.TAU) + 9 * quick * (c.turns - t.spin.z)) - m.twist.z
	// A foot that has to hold all of the leg's swing gives up staying upright for it: rather the trunk turns a little.
	if m.twists do torque.z = clamp(torque.z, -HOLDS * weight * hip, HOLDS * weight * hip)
	// More than legs can turn it with would only cost the push that carries it.
	if size, most := linalg.length(torque), 0.25 * weight * hip; size > most do torque *= most / size
	soft_push, soft_turn := V3{0.3, 0.3, 0.08} * weight, 0.007 * weight * hip      // upright before high: who tips falls
	if m.broad do soft_push.xy = 0.01 * weight      // enough feet to push without tipping

	both := stand[0] && stand[1]
	if !m.goes || still && both || c.flies <= 0 {
		rise := m.floor + c.high - t.at.z
		if !m.goes do rise = middle.z - drop_mean(m) + m.tall - t.at.z
		push.z = m.mass * clamp(GRAVITY + 16 * quick * quick * 4 * rise - 5 * quick * 2 * (t.speed.z - (m.climbs if m.goes else 0)), 1, 2 * GRAVITY)
		if m.goes {
			gain := c.gains
			push += (c.ahead * gain.x + c.left * (0.5 / c.stays * (m.speed.y - c.sideways) + gain.y)) * m.mass
			soft_push.xy = math.lerp(soft_push.x, 0.03 * weight, c.walks)
			if c.walks > 0 do push.xy = linalg.lerp(push.xy, walk_over(m, w, t, c, stand, left, push.z, metre).xy, c.walks)
		} else {
			soft_push.xy = 0.05 * weight
			// Pushed from a spot past the point it is falling to, as far as there are soles.
			low, high := V3(1e9), V3(-1e9)
			for p in points[:count] do for axis, k in ([2]V3{c.ahead, c.left}) {
				low[k], high[k] = min(low[k], linalg.dot(p.from, axis)), max(high[k], linalg.dot(p.from, axis))
			}
			for axis, k in ([2]V3{c.ahead, c.left}) {
				under, room := (low[k] + high[k]) / 2, 0.4 * (high[k] - low[k])
				falls := linalg.dot(t.speed, axis) * c.tips
				push -= axis * (clamp(under + 2 * (falls - under), under - room, under + room) * push.z / -from.z)
			}
		}
	} else {
		set := 0 if stand[0] else 1
		T := m.lasts[set]
		rest := clamp(left[set], dt / 2, T)
		q := clamp(rest / T, 0.02, 1)
		s1, c1 := math.sincos(math.PI * q)
		s2, c2 := math.sincos(2 * math.PI * q)
		gives := [2]f64{T * (1 - c1) / math.PI, -T * (1 - c2) / (2 * math.PI)}
		lifts := [2]f64{T * T * (s1 / (math.PI * math.PI) - q * c1 / math.PI), T * T * (q * c2 / (2 * math.PI) - s2 / (4 * math.PI * math.PI))}
		over := t.centre.z - t.at.z
		leaves_at := middle.z - drop_mean(m) + c.high + over
		lands_at := m.floor + c.high + over
		air := max(c.flies, 0.01)
		rises := clamp((lands_at - leaves_at) / air + GRAVITY * air / 2, -1.5, 3)
		speed := rises - t.speed.z + GRAVITY * rest
		way := leaves_at - t.centre.z - t.speed.z * rest + GRAVITY * rest * rest / 2
		A, B: f64
		if q > 0.35 {
			under := gives[0] * lifts[1] - gives[1] * lifts[0]
			A = (speed * lifts[1] - way * gives[1]) / under
			B = (gives[0] * way - lifts[0] * speed) / under
		} else do A = speed / max(gives[0], 1e-3)
		push.z = m.mass * clamp(A * s1 - B * s2, 0, 12 * GRAVITY)
		// The way there and back evens out through the hip. What gains speed goes through the centre.
		x := ahead_of(m, w, t, c, set, metre)
		gains := clamp(m.from[set] - c.going * T / 2, -m.sweep, m.sweep)
		over_hip := -(t.at.z + m.hips - middle.z)
		even := push.z * (x - gains) / over_hip
		push += c.ahead * (even + push.z * gains / from.z) + c.left * (linalg.dot(from, c.left) * push.z / from.z)
		if !m.broad do torque += c.left * (from.z * even - (x - gains) * push.z)
	}

	share_out(m, t, shapes[:], points[:count], push, torque, soft_push, soft_turn, dt)

	budget := power
	for &foot, i in m.feet do if foot.stands {
		l := &m.legs[i]
		sum: V3
		torques: [TURNS]f64
		grip := 0.95 * math.sqrt(l.grip * m.grip)
		for &p in points[:count] do if p.leg == i && !p.off {
			level := V3{p.push.x, p.push.y, 0}
			if size, most := linalg.length(level), grip * p.push.z + l.claws / f64(l.soles); size > most {
				m.skids += (size - most) * dt
				p.push = level * (most / size) + {0, 0, p.push.z}
			}
			j := ways(l, &shapes[i], to_body * (p.at - t.at))
			for k in 0 ..< l.count do torques[k] -= linalg.dot(t.turn * j[k], p.push)
			sum += p.push
		}
		springs := springs_of(l, &foot)
		forces, shortens, got := pull(l, torques, springs, foot.spins, foot.held, dt)
		share := f64(1)
		for k in 0 ..< l.count do if abs(torques[k]) > 0.04 * max(l.strong[k][0], l.strong[k][1]) {
			part := clamp(got[k] / torques[k], 0, 1)
			if part < 0.95 do m.weakest[k] += dt * (1 - part)
			share = min(share, part)
		}
		for lacks, k in foot.lacks do m.weakest[k] += dt * lacks
		if share < 0.98 {
			for &x in torques do x *= share
			forces, shortens, _ = pull(l, torques, springs, foot.spins, foot.held, dt)
		}
		watts: f64
		watt_part := f64(1)
		for _, n in l.pulls[:l.drives] do watts += forces[n] * shortens[n]
		if watts > max(budget, 0) {
			part := clamp(max(budget, 0) / watts, 0, 1)
			share *= part
			watt_part = part
			forces *= part
			watts *= part
		}
		budget -= max(watts, 0)
		foot.weak = share
		foot.push = 0
		// What a hooked spring turns with and the drives can't hold goes into the ground too.
		besides: V3
		hooks := false
		for h in foot.hooked do hooks |= h
		if hooks {
			j := ways(l, &shapes[i], foot.point)
			sum: V3
			under := M3(1e-4)
			for k in 0 ..< l.carries {
				over := springs[k] - torques[k] * watt_part
				for p, n in l.pulls[:l.drives] do over += p.levers[k] * forces[n]
				sum -= j[k] * over
				under += linalg.outer_product(j[k], j[k])
			}
			besides = t.turn * (linalg.inverse(under) * sum) / max(legs_points(points[:count], i), 1)
		}
		done: f64
		for &p in points[:count] do if p.leg == i && !p.off {
			push := p.push * share
			if hooks {
				push += besides
				push.z = max(push.z, 0)
				level := V3{push.x, push.y, 0}
				if size, most := linalg.length(level), grip * push.z + l.claws / f64(l.soles); size > most do push = level * (most / size) + {0, 0, push.z}
			}
			blow := push * dt
			was := speed_at(t, p.at) - moves[i]
			_ = physics.push(w, t.body, units(blow, metre), units(p.at, metre))
			spin: [3]f32
			speed: [3]f32
			speed, spin, _ = physics.motion_of(w, t.body)
			t.speed, t.spin = metres(speed, metre), metres(spin, 1)
			done += linalg.dot(blow, was + speed_at(t, p.at) - moves[i]) / 2
			if kicked, _, free := physics.mass_of(w, foot.on); free && kicked > 0 do _ = physics.push(w, foot.on, units(-blow, metre), units(p.at, metre))
			foot.push += push
		}
		gave: f64
		for _, n in l.pulls[:l.drives] do gave += forces[n] * shortens[n] * dt
		for k in 0 ..< l.count do gave += springs[k] * foot.spins[k] * dt
		m.book.rounding += done - gave
		pay(m, b, l, &foot, forces, shortens, dt)
	}
}

@(private = "file")
legs_points :: proc "contextless" (points: []Point, leg: int) -> (n: f64) {
	for p in points do if p.leg == leg && !p.off do n += 1
	return
}
@(private = "file")
drop_mean :: proc(m: ^Mover) -> (z: f64) {
	n: f64
	for &l, i in m.legs do if m.feet[i].stands {
		z += drop_of(&l)
		n += 1
	}
	return z / max(n, 1)
}
@(private = "file")
cross_with :: proc "contextless" (r: V3) -> M3 {return {0, -r.z, r.y, r.z, 0, -r.x, -r.y, r.x, 0}}

// The matrix is the same across its diagonal and has no direction with nothing in it.
@(private)
solve :: proc "contextless" (m: [$N][N]f64, y: [N]f64, n: int) -> (x: [N]f64) {
	m, y := m, y
	for i in 0 ..< n do for j in i + 1 ..< n {
		f := m[j][i] / m[i][i]
		for k in i ..< n do m[j][k] -= f * m[i][k]
		y[j] -= f * y[i]
	}
	for i := n - 1; i >= 0; i -= 1 {
		x[i] = y[i]
		for k in i + 1 ..< n do x[i] -= m[i][k] * x[k]
		x[i] /= m[i][i]
	}
	return
}
