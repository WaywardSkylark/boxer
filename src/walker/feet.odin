// SPDX-License-Identifier: GPL-2.0-or-later
package walker

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// A trial of another way to drive two legs: forces at the feet. The machine is one body with all its weight. A leg that stands isn't a
// body, its shape follows from hip and foot. What the chassis needs is asked of the ground under a standing foot, and it gets what the
// joints' motors, the bow in the leg, the power and the friction can give at that place and speed. A leg in the air has its own angle,
// inertia and motor, and comes down where it really is.
//
// After Raibert's hoppers: the foothold steers the speed, the push the height, the hip the lean. The forces for one body with light
// legs, and the foothold in a bend: Kim and others, arXiv 1909.06586.
//
// Nothing pushes without a foot on the ground. What is left out: the standing leg's own momentum, the air in the way of the toes.

Feet_Def :: struct {
	fastest:          f64,       // metres a second at a full stick
	gains, brakes:    f64,       // metres a second squared
	beat:             f64,       // seconds from one foot's landing to the other's
	stays:            f64,       // a foot stands no longer than this,
	sweep:            f64,       // and goes no further than this to each side of the hip, metres
	lands:            f64,       // hip to ankle when the foot comes down
	folds:            f64,       // and at least while the leg swings
	bow:              f64,       // the spring across knee and hock, newton metres for each radian. A clutch hooks it in at any bend
	wide:             f64,       // a foot comes down this far beside the middle
	reacts:           bool,      // the swinging leg turns the chassis the other way
}

Feet_Joint :: enum u8 {Sideways, Turn, Forward, Bend, Ankle}     // .Bend is knee and hock together: rods hold thigh and shank level
Foot_State :: enum u8 {Swings, Stands}
Foot :: struct {
	state:        Foot_State,
	on:           physics.Handle,
	hold:         [3]f64,        // the ankle: in the world, or in the body it stands on
	turned:       f64,           // where it wants to land: ahead of the hip
	time:         f64,           // since it came down or left
	from, till:   f64,           // metres ahead of the hip where it came down and will leave
	angle, speed: f64,           // of the leg in the air, forward is above 0
	long:         f64,           // hip to ankle
	hooked:       bool,
	hook:         f64,           // the bend at which the bow is loose
	bend:         f64,
}
Feet :: struct {
	first:    u64,
	mass:     f64,
	inertia:  [3]f64,
	above:    f64,              // the centre of mass over the hips' axes
	power:    Power,
	legs:     [LEGS]Foot,
	next:     int,              // the leg that comes down next, or stands
	runs:     bool,
	grip:     f64,              // of the ground. The caller says it, the physics doesn't tell
	floor:    f64,              // height of the ground where the next foot comes down
	speed:    [2]f64,           // wished, forward and left, as it is allowed to change
	fallen:   bool,
	heat:     [LEGS][Feet_Joint]f64,       // joules, for each motor
	most:     [LEGS][Feet_Joint]f64,       // the hardest it turned, newton metres
	short:    [LEGS][Feet_Joint]f64,       // seconds in which it had less than was asked
	push:     [LEGS][3]f64,     // newton, of the last step
	left_out: f64,              // seconds in which the power didn't do
	lost_bow: f64,
}
Feet_Seen :: struct {
	at, speed, forward: [3]f64,
	stored:             f64,
	fallen:             bool,
}

feet_seen :: proc(f: ^Feet, w: ^physics.World, d: ^Design, metre: f32) -> (s: Feet_Seen) {
	c := chassis_of(f, w, metre)
	s = {at = c.centre, speed = c.speed, forward = c.axes[0], fallen = f.fallen}
	s.stored = f.power.battery
	for &leg in f.legs do s.stored += in_bow(d, &leg)
	return
}

@(private = "file")
in_bow :: proc "contextless" (d: ^Design, leg: ^Foot) -> f64 {
	by := max(leg.bend - leg.hook, 0) if leg.hooked else 0
	return d.feet.bow * by * by / 2
}

feet_build :: proc(f: ^Feet, w: ^physics.World, d: ^Design, first: u64, place: physics.Place, metre: f32) -> physics.Error {
	f^ = {first = first, power = make_power(&d.power), grip = 0.8}
	leg_mass: f64
	for b in d.parts do leg_mass += b.mass
	shapes: [2 + LEGS]physics.Shape
	blocks: [2 + LEGS]Block
	for b, i in d.chassis do blocks[i] = b
	for leg in 0 ..< LEGS do blocks[2 + leg] = {mass = leg_mass, middle = {0, side_of(leg) * d.apart, 0}, half = {0.09, 0.07, 0.09}}
	for b, i in blocks {
		shapes[i] = box(b, SHELL, metre, b.middle)
		f.mass += b.mass
		f.above += b.mass * b.middle.z
	}
	f.above /= f.mass
	for b in blocks {
		h, at := b.half * b.half / 3, b.middle - {0, 0, f.above}
		q := at * at
		f.inertia += b.mass * ([3]f64{h.y + h.z, h.x + h.z, h.x + h.y} + {q.y + q.z, q.x + q.z, q.x + q.y})
	}
	physics.create(w, {number = first, kind = .Free, place = place, gravity = 1, shapes = shapes[:]}) or_return
	c := chassis_of(f, w, metre)
	for &leg, i in f.legs {
		leg = {state = .Stands, long = d.stands}
		at := c.at + c.axes[1] * side_of(i) * d.apart
		hit, found := physics.ray(w, vec(at, metre), {0, 0, -2 * metre}, c.body)
		if !found do continue
		stand_on(w, &leg, hit.body, meters(hit.at, metre) + {0, 0, ankle_high(d)}, metre)
	}
	return .None
}

@(private = "file")
side_of :: proc "contextless" (leg: int) -> f64 {return 1 if leg == 0 else -1}
@(private = "file")
vec :: proc "contextless" (v: [3]f64, metre: f32) -> [3]f32 {return vector(v, metre)}
@(private = "file")
meters :: proc "contextless" (v: [3]f32, metre: f32) -> [3]f64 {return {f64(v.x), f64(v.y), f64(v.z)} / f64(metre)}
@(private = "file")
ankle_high :: proc "contextless" (d: ^Design) -> f64 {return d.parts[.Foot].half.z - d.parts[.Foot].middle.z - d.ankle}

@(private = "file")
Chassis :: struct {
	body:              physics.Handle,
	at, centre, speed, spin: [3]f64,     // `at` is between the hips' forward axes
	axes:              [3][3]f64,
}
@(private = "file")
chassis_of :: proc(f: ^Feet, w: ^physics.World, metre: f32) -> (c: Chassis) {
	c.body, _ = physics.find(w, f.first)
	place, _ := physics.place_of(w, c.body)
	speed, spin, _ := physics.motion_of(w, c.body)
	_, centre, _ := physics.mass_of(w, c.body)
	c.at, c.centre, c.speed = meters(place.at, metre), meters(centre, metre), meters(speed, metre)
	c.spin = {f64(spin.x), f64(spin.y), f64(spin.z)}
	for i in 0 ..< 3 {
		axis: [3]f32
		axis[i] = 1
		c.axes[i] = meters(linalg.quaternion128_mul_vector3(place.turn, axis), 1)
	}
	return
}

// The ankle belongs to the body under it, which may move.
@(private = "file")
stand_on :: proc(w: ^physics.World, leg: ^Foot, on: physics.Handle, ankle: [3]f64, metre: f32) {
	place, _ := physics.place_of(w, on)
	leg.on = on
	leg.hold = meters(linalg.quaternion128_mul_vector3(conj(place.turn), vec(ankle, metre) - place.at), metre)
}
@(private = "file")
ankle_of :: proc(w: ^physics.World, leg: ^Foot, metre: f32) -> (at, speed: [3]f64, ok: bool) {
	place, there := physics.place_of(w, leg.on)
	if !there do return
	world := place.at + linalg.quaternion128_mul_vector3(place.turn, vec(leg.hold, metre))
	moves, _ := physics.speed_at(w, leg.on, world)
	return meters(world, metre), meters(moves, metre), true
}

// The triangle of the leg: thigh and shank count as one bone, they are level.
@(private = "file")
Bent :: struct {
	bend:     f64,       // of the knee, and of the hock the other way
	lever:    f64,       // metres the leg gets longer for each radian the bend gets less
	ahead:    f64,       // the thigh is this far ahead of the line from hip to ankle, radians
	gets:     f64,       // and how that grows with the bend
}
@(private = "file")
bent :: proc "contextless" (d: ^Design, long: f64) -> (b: Bent) {
	upper, lower := d.knee + d.ankle - d.hock, d.hock - d.knee
	l := clamp(long, d.reach[0], upper + lower - 0.002)
	cosine := clamp((l * l - upper * upper - lower * lower) / (2 * upper * lower), -1, 1)
	sine := math.sqrt(1 - cosine * cosine)
	b.bend = math.acos(cosine)
	b.lever = upper * lower * sine / l
	b.ahead = math.atan2(lower * sine, upper + lower * cosine)
	b.gets = (lower * lower + upper * lower * cosine) / (l * l)
	return
}

// About the hip, for a leg bent to this length.
@(private = "file")
swinging_mass :: proc "contextless" (d: ^Design, long: f64) -> (sum: f64) {
	b := bent(d, long)
	s1, c1 := math.sincos(b.ahead)
	s2, c2 := math.sincos(b.ahead - b.bend)
	thigh, shin := [2]f64{s1, -c1}, [2]f64{s2, -c2}
	knee := thigh * d.knee
	hock := knee + shin * (d.hock - d.knee)
	ankle := hock + thigh * (d.ankle - d.hock)
	points := [?]struct {at: [2]f64, mass: f64}{
		{thigh * -d.parts[.Upper].middle.z, d.parts[.Upper].mass},
		{(knee + hock) / 2, d.parts[.Shin].mass},
		{(hock + ankle) / 2, d.parts[.Shank].mass},
		{ankle, d.parts[.Ball].mass + d.parts[.Foot].mass},
	}
	for p in points do sum += p.mass * linalg.dot(p.at, p.at)
	return sum * 1.05      // the parts aren't points
}

@(private = "file")
motor_for :: proc "contextless" (d: ^Design, joint: Feet_Joint) -> Motor_Def {
	switch joint {
	case .Sideways: return d.joints[.Sideways].motor
	case .Turn:     return d.joints[.Turn].motor
	case .Forward:  return d.joints[.Forward].motor
	case .Ankle:    return d.joints[.Ankle].motor
	case .Bend:
		k, h := d.joints[.Knee].motor, d.joints[.Hock].motor
		return {k.torque + h.torque, min(k.fastest, h.fastest), k.heat + h.heat}
	}
	return {}
}
// The most it can turn with at this speed. Against the way it goes: all it has.
@(private = "file")
most_of :: proc "contextless" (m: Motor_Def, torque, speed: f64) -> f64 {
	if torque * speed <= 0 do return m.torque
	return m.torque * clamp(2 - 2 * abs(speed) / m.fastest, 0, 1)
}
@(private = "file")
Turns :: struct {torque, speed: f64}
@(private = "file")
watts_of :: proc "contextless" (d: ^Design, turns: [Feet_Joint]Turns) -> (heat, work: f64) {
	for t, joint in turns {
		m := motor_for(d, joint)
		if m.torque <= 0 do continue
		part := t.torque / m.torque
		heat += m.heat * part * part
		gives := t.torque * t.speed
		work += gives if gives > 0 else gives * d.power.returned       // what one motor brakes another can use
	}
	return
}
@(private = "file")
pay :: proc(f: ^Feet, d: ^Design, leg: int, turns: [Feet_Joint]Turns, dt: f64) {
	for t, joint in turns {
		m := motor_for(d, joint)
		if m.torque <= 0 do continue
		f.heat[leg][joint] += motor_step(&f.power, &d.power, m, t.torque * t.speed * dt, t.torque, dt)
		f.most[leg][joint] = max(f.most[leg][joint], abs(t.torque))
	}
}

// ---- One step

@(private = "file")
Plan :: struct {
	going, sideways: f64,        // speed ahead and to the left
	ahead, left:     [3]f64,     // level
	stays, flies:    f64,
	from, till:      f64,        // ahead of the hip, where a foot should come down and leave
	beside:          f64,        // of the centre, the next foothold
	leans:           [2]f64,     // metres a second squared, wished, ahead and to the left
	turning:         f64,
	hip:             f64,        // over the ankle, when a foot comes down and leaves
	long:            f64,        // of the leg then
	high:            f64,        // hip over the ground then
}

feet_step :: proc(f: ^Feet, w: ^physics.World, d: ^Design, wish: Wish, dt: f64, metre: f32) -> physics.Error {
	if f.fallen do return .None
	c := chassis_of(f, w, metre)
	p := plan_of(f, d, &c, wish, dt)
	if c.axes[2].z < 0.4 { f.fallen = true; return .None }
	power := d.power.motors_peak if f.power.battery > 2 * d.power.motors_peak * dt else 0

	// Out of the stand, and back into it.
	slow := linalg.length(f.speed) < 0.05 && linalg.length(c.speed.xy) < 0.5
	if !f.runs && !slow {
		f.runs = true
		other := &f.legs[1 - f.next]
		leg := &f.legs[f.next]
		leg.time, leg.from, leg.till = 0, 0, p.till
		leaves(f, w, d, &c, 1 - f.next, metre)
		other.time = 0
	}

	flight := c.speed.z      // for the landing below
	stands := 0
	for leg in f.legs do if leg.state == .Stands do stands += 1

	// The legs in the air first: what they take isn't there for the others.
	until := lands_in(f, w, d, &c, &p, metre)
	for &leg, i in f.legs do if leg.state == .Swings {
		mine := until if i == f.next else until + d.feet.beat
		if stands > 0 && f.runs && i != f.next do mine = until
		power -= swing(f, w, d, &c, &p, i, mine, power, dt, metre)
	}
	if stands > 0 {
		if f.runs do push_off(f, w, d, &c, &p, power, dt, metre) or_return
		else do stand_still(f, w, d, &c, &p, power, dt, metre) or_return
	} else if flight < 0.3 || until < 0 {
		touch_down(f, w, d, &c, &p, slow, metre)
	}
	return .None
}

// After the world's step: has the chassis hit something hard, or come too low?
feet_after :: proc(f: ^Feet, w: ^physics.World, d: ^Design, dt: f64, metre: f32) {
	c := chassis_of(f, w, metre)
	touching: [8]physics.Pressing
	if physics.pressing(w, c.body, touching[:]) > 0 do f.fallen = true
	if c.at.z - f.floor < 0.35 do f.fallen = true
}

@(private = "file")
plan_of :: proc(f: ^Feet, d: ^Design, c: ^Chassis, wish: Wish, dt: f64) -> (p: Plan) {
	e := &d.feet
	p.ahead = linalg.normalize([3]f64{c.axes[0].x, c.axes[0].y, 0})
	p.left = {-p.ahead.y, p.ahead.x, 0}
	p.going, p.sideways = linalg.dot(c.speed, p.ahead), linalg.dot(c.speed, p.left)

	wanted := [2]f64{clamp(wish.move.x, -0.3, 1) * e.fastest, clamp(wish.move.y, -1, 1) * 1.5}
	for &v, i in f.speed {
		most := (e.gains if abs(wanted[i]) > abs(v) else e.brakes) * dt
		v += clamp(wanted[i] - v, -most, most)
	}
	// It doesn't run away from what the legs manage.
	f.speed.x = clamp(f.speed.x, p.going - 1.5, p.going + 1.5)

	KEEPS :: 0.4       // the part of a wrong speed that one step takes away
	p.leans.x = clamp(KEEPS * (f.speed.x - p.going) / e.beat, -e.brakes * 1.3, e.gains * 1.3)
	pulls := 0.6 * GRAVITY * min(f.grip, 1)
	p.turning = clamp(wish.look.x * d.gait.turning, -pulls / max(abs(p.going), 1), pulls / max(abs(p.going), 1))
	p.leans.y = p.going * p.turning

	hip := d.stands + 0.02
	aside := -p.leans.x * (hip + f.above) / GRAVITY
	half := min(abs(p.going) * e.stays / 2, e.sweep - abs(aside))
	p.stays = clamp(2 * half / max(abs(p.going), 0.01), 0, e.stays) if abs(p.going) > 1 else e.stays
	way := p.going * p.stays / 2
	p.from, p.till = way + aside, -way + aside
	p.flies = max(e.beat - p.stays, 0.03)
	far := max(abs(p.from), abs(p.till))
	p.hip = min(hip, math.sqrt(e.lands * e.lands - far * far))
	p.long = math.sqrt(p.hip * p.hip + p.from * p.from)
	p.high = p.hip + ankle_high(d)
	tall := p.high + f.above
	p.beside = p.sideways * p.stays / 2 + 0.5 * tall / (GRAVITY * e.beat) * (p.sideways - f.speed.y) - p.leans.y * tall / GRAVITY
	return
}

// Seconds until the next foot should come down.
@(private = "file")
lands_in :: proc(f: ^Feet, w: ^physics.World, d: ^Design, c: ^Chassis, p: ^Plan, metre: f32) -> f64 {
	// The ground there: under where the hips will be, and where the foot goes from them.
	look := c.at + p.ahead * (p.from + p.going * p.flies)
	hit, found := physics.ray(w, vec(look + {0, 0, 0.3}, metre), {0, 0, -3 * metre}, c.body)
	if found do f.floor = f64(hit.at.z / metre)
	for &leg in f.legs do if leg.state == .Stands && f.runs do return left_of(&leg, p) + p.flies
	over, up := c.at.z - f.floor - p.high, c.speed.z
	inside := up * up + 2 * GRAVITY * over
	if inside < 0 do return 0
	return (up + math.sqrt(inside)) / GRAVITY
}

// Seconds this foot still stands.
@(private = "file")
left_of :: proc "contextless" (leg: ^Foot, p: ^Plan) -> f64 {
	if abs(p.going) < 1 do return max(p.stays - leg.time, 0)
	return clamp((leg.turned - leg.till) / p.going, 0, p.stays)
}

@(private = "file")
hip_of :: proc "contextless" (d: ^Design, c: ^Chassis, leg: int) -> [3]f64 {return c.at + c.axes[1] * side_of(leg) * d.apart}
@(private = "file")
speed_of :: proc "contextless" (c: ^Chassis, at: [3]f64) -> [3]f64 {return c.speed + linalg.cross(c.spin, at - c.centre)}

@(private = "file")
leaves :: proc(f: ^Feet, w: ^physics.World, d: ^Design, c: ^Chassis, i: int, metre: f32) {
	leg := &f.legs[i]
	ankle, _, _ := ankle_of(w, leg, metre)
	hip := hip_of(d, c, i)
	to, moves := ankle - hip, speed_of(c, hip)
	x, z := linalg.dot(to, c.axes[0]), linalg.dot(to, c.axes[2])
	vx, vz := -linalg.dot(moves, c.axes[0]), -linalg.dot(moves, c.axes[2])
	leg.long = clamp(linalg.length(to), d.feet.folds, d.feet.lands)
	leg.angle = math.atan2(x, -z)
	s, cosine := math.sincos(leg.angle)
	leg.speed = (vx * cosine + vz * s) / leg.long
	f.lost_bow += in_bow(d, leg)
	f.power.book.lost[.Catch] += in_bow(d, leg)
	leg.state, leg.time, leg.hooked = .Swings, 0, false
}

// The hip's motor brings the leg to where it has to land, with the speed of the ground. Gives the watts it takes.
@(private = "file")
swing :: proc(f: ^Feet, w: ^physics.World, d: ^Design, c: ^Chassis, p: ^Plan, i: int, until, power, dt: f64, metre: f32) -> f64 {
	leg := &f.legs[i]
	e := &d.feet
	leg.time += dt
	QUICK :: 9.0           // metres a second, for folding and stretching
	STRETCHES :: 0.05      // seconds before it lands
	time := max(until, dt)
	long := math.lerp(e.folds, p.long, clamp(1 - (time - STRETCHES) / STRETCHES, 0, 1))
	had, was := swinging_mass(d, leg.long), leg.long
	leg.long += clamp(long - leg.long, -QUICK * dt, QUICK * dt)
	has := swinging_mass(d, leg.long)

	pitch := math.asin(clamp(-c.axes[0].z, -1, 1))
	goal := math.atan2(p.from, p.hip) + pitch
	s, cosine := math.sincos(goal)
	pace := -(p.going * cosine + (c.speed.z - GRAVITY * time if until > 0 else c.speed.z) * s) / p.long
	// The gentlest way there.
	wants := 6 * (goal - leg.angle) / (time * time) - (4 * leg.speed + 2 * pace) / time if time > 3 * dt else (pace - leg.speed) / max(time, 2 * dt)
	torque := has * wants - (had - has) / dt * leg.speed
	motor := motor_for(d, .Forward)
	most := most_of(motor, torque, leg.speed)
	if abs(torque) > most do f.short[i][.Forward] += dt
	torque = clamp(torque, -most, most)
	turns: [Feet_Joint]Turns
	turns[.Forward] = {torque, leg.speed}
	heat, work := watts_of(d, turns)
	if heat + work > max(power, 0) && work > 0 {
		torque *= clamp(max(power, 0) / (heat + work), 0, 1)
		f.left_out += dt
	}
	before := had * leg.speed * leg.speed / 2
	after := (had * leg.speed + torque * dt) / has
	turns[.Forward] = {torque, (leg.speed + after) / 2}
	// Knee and hock pull the leg in and let it out, and get what that changes.
	bends := (bent(d, leg.long).bend - bent(d, was).bend) / dt
	folding := has * after * after / 2 - before - torque * (leg.speed + after) / 2 * dt
	if abs(bends) > 0.1 do turns[.Bend] = {folding / dt / bends, bends}
	else do f.power.book.rounding += folding
	pay(f, d, i, turns, dt)
	heat, work = watts_of(d, turns)
	leg.angle += (leg.speed + after) / 2 * dt
	leg.speed = after
	limits := d.joints[.Forward]
	leg.angle = clamp(leg.angle, -1.3, 1.5)
	_ = limits
	if e.reacts {
		body := c.axes[1] * torque      // the leg forward turns the nose up: around the left axis what hangs goes back
		twist(w, c, body * dt, metre)
	}
	return max(heat + work, 0)
}

@(private = "file")
twist :: proc(w: ^physics.World, c: ^Chassis, by: [3]f64, metre: f32) {
	size := linalg.length(by)
	if size < 1e-9 do return
	arm := linalg.normalize(linalg.cross(by, [3]f64{0.36, 0.48, 0.8}))
	blow := linalg.cross(by / size, arm) * size / 2
	_ = physics.push(w, c.body, vec(blow, metre), vec(c.centre + arm, metre))
	_ = physics.push(w, c.body, vec(-blow, metre), vec(c.centre - arm, metre))
}

// Is the ground where the leg is now? Then it stands there.
@(private = "file")
touch_down :: proc(f: ^Feet, w: ^physics.World, d: ^Design, c: ^Chassis, p: ^Plan, stops: bool, metre: f32) {
	e := &d.feet
	leg := &f.legs[f.next]
	hip := hip_of(d, c, f.next)
	s, cosine := math.sincos(leg.angle)
	beside := clamp(linalg.dot(c.centre - hip, p.left) + p.beside + side_of(f.next) * e.wide, -0.45, 0.45)
	along := (c.axes[0] * s - c.axes[2] * cosine) * p.long + p.left * beside
	along = linalg.normalize(along)
	reach := p.long + ankle_high(d) / max(-along.z, 0.3)
	hit, found := physics.ray(w, vec(hip, metre), vec(along * reach, metre), c.body)
	if !found || hit.normal.z < 0.5 do return
	ankle := meters(hit.at, metre) - along * (ankle_high(d) / max(-along.z, 0.3))
	leg.state, leg.time, leg.hooked = .Stands, 0, false
	leg.turned = linalg.dot(ankle - hip, p.ahead)
	leg.from, leg.till = leg.turned, p.till
	leg.long = linalg.length(ankle - hip)
	stand_on(w, leg, hit.body, ankle, metre)
	// The leg doesn't have the ground's speed quite: a small knock, and what it had is heat.
	moves, _ := physics.speed_at(w, hit.body, hit.at)
	past := speed_of(c, hip) - meters(moves, metre)
	right := -(linalg.dot(past, c.axes[0]) * cosine - linalg.dot(past, c.axes[2]) * -s) / leg.long
	mass := swinging_mass(d, leg.long)
	off := leg.speed - right
	blow := (c.axes[0] * cosine + c.axes[2] * s) * (mass * off / leg.long)
	_ = physics.push(w, c.body, vec(blow, metre), vec(ankle, metre))
	f.power.book.lost[.Stops] += mass * off * off / 2
	if stops do f.runs = false
	other := &f.legs[1 - f.next]
	other.time = max(other.time, 0)
}

// What a leg can do of the wanted force on the chassis at its ankle, and doing it. `ankle_turn` is the foot's own torque around the left axis.
@(private = "file")
press :: proc(f: ^Feet, w: ^physics.World, d: ^Design, c: ^Chassis, i: int, ankle, moves, wanted: [3]f64, ankle_turn, turn, peak, power, dt: f64, metre: f32) -> physics.Error {
	leg := &f.legs[i]
	x := c.axes[0]
	pivot := hip_of(d, c, i) + c.axes[2] * d.hip
	to := ankle - pivot
	z := -linalg.normalize(to - x * linalg.dot(to, x))
	y := linalg.cross(z, x)
	hip := pivot - z * d.hip
	r := ankle - hip
	rx, rz := linalg.dot(r, x), linalg.dot(r, z)
	long := math.sqrt(rx * rx + rz * rz)
	leg.long = long
	b := bent(d, long)
	leg.bend = b.bend
	line := (x * rx + z * rz) / long          // from hip to ankle
	across := (x * rz - z * rx) / long        // a force along it turns the chassis around y

	slides := speed_of(c, ankle) - moves      // the chassis over the foot
	stretch := -linalg.dot(slides, line)
	swings := linalg.dot(slides, across) / long
	bending := -stretch / max(b.lever, 0.02)
	speeds: [Feet_Joint]f64
	arm := -linalg.dot(to, z)
	speeds[.Sideways] = linalg.dot(slides, y) / arm
	speeds[.Forward] = swings + b.gets * bending
	speeds[.Bend] = -bending                  // stretching is above 0
	speeds[.Turn] = c.spin.z
	speeds[.Ankle] = swings

	bow := d.feet.bow * max(b.bend - leg.hook, 0) if leg.hooked else 0
	limit :: proc(f: ^Feet, d: ^Design, i: int, joint: Feet_Joint, torque, speed, dt: f64) -> f64 {
		most := most_of(motor_for(d, joint), torque, speed)
		if abs(torque) > most * 1.001 do f.short[i][joint] += dt
		return clamp(torque, -most, most)
	}
	side := limit(f, d, i, .Sideways, linalg.dot(wanted, y) * arm, speeds[.Sideways], dt)
	at_hip := limit(f, d, i, .Forward, linalg.dot(wanted, across) * long + ankle_turn, speeds[.Forward], dt)
	along := max(-linalg.dot(wanted, line), 0)
	stretches := along * b.lever + at_hip * b.gets
	motor := limit(f, d, i, .Bend, stretches - bow, speeds[.Bend], dt)

	turns: [Feet_Joint]Turns
	set :: proc(turns: ^[Feet_Joint]Turns, speeds: [Feet_Joint]f64, side, at_hip, motor, turn, ankle: f64) {
		turns^ = {.Sideways = {side, speeds[.Sideways]}, .Forward = {at_hip, speeds[.Forward]}, .Bend = {motor, speeds[.Bend]}, .Turn = {turn, speeds[.Turn]}, .Ankle = {-ankle, speeds[.Ankle]}}
	}
	turn := limit(f, d, i, .Turn, turn, speeds[.Turn], dt)
	set(&turns, speeds, side, at_hip, motor, turn, ankle_turn)
	heat, work := watts_of(d, turns)
	share := f64(1)
	if heat + work > max(power, 0) {
		f.left_out += dt
		// heat s² + work s = power
		share = clamp((-work + math.sqrt(max(work * work + 4 * heat * max(power, 0), 0))) / (2 * max(heat, 1e-6)), 0, 1)
	}
	at_hip, motor = at_hip * share, motor * share
	along = max((motor + bow - at_hip * b.gets) / max(b.lever, 0.02), 0)
	push := line * -along + across * ((at_hip - ankle_turn) / long) + y * (side / arm)

	// The ground holds only so much.
	level := [3]f64{push.x, push.y, 0}
	holds := 0.95 * math.sqrt(d.grip * f.grip) * max(push.z, 0)
	if size := linalg.length(level); size > holds do push = level * (holds / size) + {0, 0, push.z}

	// What it became, for the book.
	side = linalg.dot(push, y) * arm
	at_hip = linalg.dot(push, across) * long + ankle_turn
	along = -linalg.dot(push, line)
	motor = along * b.lever + at_hip * b.gets - bow
	before := in_bow(d, leg)

	blow := push * dt
	was := speed_of(c, ankle) - moves
	physics.push(w, c.body, vec(blow, metre), vec(ankle, metre)) or_return
	twist(w, c, (c.axes[1] * ankle_turn + [3]f64{0, 0, turn}) * dt, metre)
	now := chassis_of(f, w, metre)
	half := (was + speed_of(&now, ankle) - moves) / 2
	c.speed, c.spin = now.speed, now.spin
	if kicked, _, there := physics.mass_of(w, leg.on); there && kicked > 0 do _ = physics.push(w, leg.on, vec(-blow, metre), vec(ankle, metre))

	// The same work, joint by joint, with the mean speed of the step.
	stretch, swings = -linalg.dot(half, line), linalg.dot(half, across) / long
	bending = -stretch / max(b.lever, 0.02)
	speeds = {.Sideways = linalg.dot(half, y) / arm, .Forward = swings + b.gets * bending, .Bend = -bending, .Turn = now.spin.z, .Ankle = linalg.dot(now.spin, c.axes[1])}
	set(&turns, speeds, side, at_hip, motor, turn, 0)
	turns[.Ankle] = {ankle_turn, 0}      // holds; the hip has its work
	pay(f, d, i, turns, dt)
	gives := bow * speeds[.Bend] * dt
	// The bow after this step, as the leg will be then.
	leg.bend = b.bend + bending * dt
	f.power.book.rounding += before - in_bow(d, leg) - gives
	f.power.book.legs += gives
	f.push[i] = push
	return .None
}

// The lean it should have, as a torque on the chassis: level, or into the bend and the gaining.
@(private = "file")
upright :: proc(f: ^Feet, c: ^Chassis, p: ^Plan, stiff, damps: f64) -> [3]f64 {
	up := linalg.normalize([3]f64{0, 0, GRAVITY} + p.left * p.leans.y + p.ahead * p.leans.x * 0.3)
	off := linalg.cross(c.axes[2], up)
	wants := off * stiff - (c.spin - {0, 0, c.spin.z}) * damps
	return c.axes[0] * linalg.dot(wants, c.axes[0]) * f.inertia.x + c.axes[1] * linalg.dot(wants, c.axes[1]) * f.inertia.y
}

@(private = "file")
push_off :: proc(f: ^Feet, w: ^physics.World, d: ^Design, c: ^Chassis, p: ^Plan, power, dt: f64, metre: f32) -> physics.Error {
	e := &d.feet
	i := 0 if f.legs[0].state == .Stands else 1
	leg := &f.legs[i]
	ankle, moves, there := ankle_of(w, leg, metre)
	hip := hip_of(d, c, i)
	leg.time += dt
	leg.turned = linalg.dot(ankle - hip, p.ahead)
	left := left_of(leg, p)
	if !there || left < dt / 2 || linalg.length(ankle - hip) > d.ankle - 0.005 && linalg.dot(c.speed, hip - ankle) > 0 {
		leaves(f, w, d, c, i, metre)
		f.next = 1 - i
		return .None
	}

	// Up: two waves over the time that is left, so that the centre has its height and speed when the foot leaves.
	T := p.stays
	phase := clamp(1 - left / T, 0, 0.98)
	q := 1 - phase
	s1, c1 := math.sincos(math.PI * q)
	s2, c2 := math.sincos(2 * math.PI * q)
	gives := [2]f64{T * (1 - c1) / math.PI, -T * (1 - c2) / (2 * math.PI)}
	lifts := [2]f64{T * T * (s1 / (math.PI * math.PI) - q * c1 / math.PI), T * T * (q * c2 / (2 * math.PI) - s2 / (4 * math.PI * math.PI))}
	over := c.centre.z - c.at.z
	leaves_at := ankle.z + p.hip + over
	lands_at := f.floor + p.high + over
	rises := clamp((lands_at - leaves_at) / p.flies + GRAVITY * p.flies / 2, -1.5, 3)
	speed := rises - c.speed.z + GRAVITY * left
	way := leaves_at - c.centre.z - c.speed.z * left + GRAVITY * left * left / 2
	A, B: f64
	if q > 0.35 {
		under := gives[0] * lifts[1] - gives[1] * lifts[0]
		A = (speed * lifts[1] - way * gives[1]) / under
		B = (gives[0] * way - lifts[0] * speed) / under
	} else do A = speed / max(gives[0], 1e-3)
	peak := max(A, GRAVITY)
	lifting := f.mass * clamp(A * s1 - B * s2, 0, 8 * GRAVITY)

	// Hook the bow in where it will carry about all of the hardest push.
	b := bent(d, linalg.length(ankle - hip))
	if !leg.hooked && e.bow > 0 && leg.turned > 0 || !leg.hooked && e.bow > 0 && abs(p.going) < 1 {
		lowest := clamp(hip.z + c.speed.z * left / 4 - ankle.z, d.reach[0] + 0.05, e.lands)
		deep := bent(d, lowest)
		if hook := deep.bend - f.mass * peak * deep.lever / e.bow; b.bend >= hook do leg.hooked, leg.hook = true, b.bend
	}

	wants := upright(f, c, p, 70, 12)
	r, h := ankle - c.centre, ankle - hip
	// The way there and back evens out through the hip, which costs its motor nothing. What gains speed goes through the centre.
	gains := clamp((leg.from + leg.till) / 2, -e.sweep, e.sweep)
	ahead := lifting * ((linalg.dot(h, p.ahead) - gains) / h.z + gains / r.z) + linalg.dot(wants, c.axes[1]) / r.z
	aside := (linalg.dot(r, p.left) * lifting - linalg.dot(wants, c.axes[0])) / r.z
	turn := clamp(f.inertia.z * 12 * (p.turning - c.spin.z), -0.12 * f.grip * lifting, 0.12 * f.grip * lifting)
	return press(f, w, d, c, i, ankle, moves, p.ahead * ahead + p.left * aside + {0, 0, lifting}, 0, turn, peak, power, dt, metre)
}

@(private = "file")
stand_still :: proc(f: ^Feet, w: ^physics.World, d: ^Design, c: ^Chassis, p: ^Plan, power, dt: f64, metre: f32) -> physics.Error {
	ankles, moves: [LEGS][3]f64
	count := 0
	middle: [3]f64
	for &leg, i in f.legs {
		leg.hooked = false
		if leg.state != .Stands do continue
		there: bool
		ankles[i], moves[i], there = ankle_of(w, &leg, metre)
		if !there { leaves(f, w, d, c, i, metre); continue }
		middle += ankles[i]
		count += 1
	}
	if count == 0 do return .None
	middle /= f64(count)
	f.floor = middle.z - ankle_high(d)
	// The second foot comes beside the first one.
	if count == 1 {
		i := 0 if f.legs[0].state != .Stands else 1
		leg := &f.legs[i]
		hip := hip_of(d, c, i)
		if leg.time > 0.15 && abs(leg.angle) < 0.35 {
			hit, found := physics.ray(w, vec(hip, metre), vec([3]f64{0, 0, -d.ankle - 0.1}, metre), c.body)
			if found {
				leg.state, leg.time = .Stands, 0
				stand_on(w, leg, hit.body, meters(hit.at, metre) + {0, 0, ankle_high(d)}, metre)
			}
		}
	}
	to := middle - c.centre
	x, y := linalg.dot(to, p.ahead), linalg.dot(to, p.left)
	high := middle.z + d.stands + (c.centre.z - c.at.z)
	up := f.mass * max(GRAVITY + 60 * (high - c.centre.z) - 12 * c.speed.z, 1)
	ahead := f.mass * (12 * x - 6 * p.going)
	aside := f.mass * (12 * y - 6 * p.sideways)
	wants := upright(f, c, p, 60, 12)
	about_x, about_y := linalg.dot(wants, c.axes[0]), linalg.dot(wants, c.axes[1])
	shares := [LEGS]f64{0.5, 0.5}
	if count == 1 do shares = {1 if f.legs[0].state == .Stands else 0, 1 if f.legs[0].state != .Stands else 0}
	else if apart := linalg.dot(ankles[0] - ankles[1], p.left); abs(apart) > 0.05 {
		// Around the way ahead: sum of share * y * up - z * aside.
		needs := (about_x + to.z * aside) / up
		shares[0] = clamp((needs - linalg.dot(ankles[1] - c.centre, p.left)) / apart, 0, 1)
		shares[1] = 1 - shares[0]
	}
	for i in 0 ..< LEGS do if shares[i] > 0 && f.legs[i].state == .Stands {
		r := ankles[i] - c.centre
		mine := shares[i] * up
		turns := shares[i] * about_y - (r.z * ahead * shares[i] - linalg.dot(r, p.ahead) * mine)
		most := min(d.joints[.Ankle].motor.torque, 0.17 * mine)
		turn := clamp(shares[i] * f.inertia.z * -8 * c.spin.z, -0.1 * mine, 0.1 * mine)
		press(f, w, d, c, i, ankles[i], moves[i], p.ahead * ahead * shares[i] + p.left * aside * shares[i] + {0, 0, mine}, clamp(turns, -most, most), turn, 0, power * shares[i], dt, metre) or_return
	}
	return .None
}

// The Finch for this trial. Its measures and parts are the same. Stronger motors with 14 g for each newton metre more, in the hip's
// part for hip and side, and a bow in each leg: 4.5 kg, for 1.1 kJ.
finch_feet :: proc() -> Design {
	d := FINCH
	grow :: proc(d: ^Design, joint: Joint, part: Part, torque, fastest: f64) {
		m := &d.joints[joint].motor
		d.parts[part].mass += max(torque - m.torque, 0) * 0.014
		m.heat *= torque / m.torque
		m.torque, m.fastest = torque, fastest
	}
	grow(&d, .Sideways, .Hip, 1500, 14)
	grow(&d, .Forward, .Yoke, 1600, 32)
	grow(&d, .Knee, .Upper, 1000, 32)
	grow(&d, .Hock, .Upper, 1200, 32)
	d.parts[.Upper].mass += 4.5
	d.power.motors_peak = 60e3
	d.feet = {
		fastest = 13.5, gains = 3.5, brakes = 4.5, beat = 0.17, stays = 0.14, sweep = 0.5, lands = 1.02, folds = 0.62,
		bow = 3900, wide = 0.08,
	}
	return d
}
