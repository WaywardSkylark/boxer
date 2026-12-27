// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

import "core:math"

// How joints are solved: like contacts, one after another in short sub-steps, by number. But
//   - in several rounds, together with the contacts of joined bodies: a heavy body stands on light legs;
//   - a spring pushes at the start of a sub-step by where it is then. Solved like a contact it would lose most of its energy
//     within a few swings;
//   - what holds the points together is as soft as a contact, or a hard landing would throw them about. What holds the
//     directions gives less, `firm`, or light bodies bend under a load that lasts. It needs some: about a third of this, and an
//     arm of light links with ten times their weight at its end swings up by itself. It needs less in shorter sub-steps;
//   - nothing remembers a push in order to hold better. A memory of T seconds pushes late, and that feeds every swing slower
//     than sqrt(rate / T) radians a second: anything that balances is slower than that;
//   - the places and directions follow the bodies within the step, because joined bodies turn fast.

ROUNDS :: 6
CATCH_UP :: 0.2          // of the way to the wished position, in each sub-step

Link :: struct {
	number:      u64,
	kind:        Joint_Kind,
	touch:       bool,
	a, b:        u32,            // slots
	next:        [2]i32,         // the next joint of a and of b, from 1
	on_a, on_b:  V3,
	axis:        V3,             // of length 1
	drive:       Drive,
	// What it pushed in the last sub-step.
	pull, twist: V3,             // on b, in the world: what holds the points together, and the directions
	along:       Along,
	state:       Joint_State,    // only what isn't worked out when asked
}

// Along the free motion. The limits push up from below and down from above, both above 0.
Along :: struct {motor, damper, low, high: f32}

// A joint while a step is solved.
Row :: struct {
	link:            ^Link,
	x, y:            ^Mover,
	from:            V3,             // from the centre of a to that of b when the step began
	first:           Reaction,
	arm_a, arm_b:    V3,             // where they push on each other, from the centres
	axis:            V3,
	off:             V3,             // from the point of a to that of b
	tilt:            V3,             // how far b is turned out of the joint
	pull, twist:     M3,             // the push for a change of speed, 0 along what is free
	// What a push of 1 along the free motion does, with what the joint itself pushes back then: without that an arm's weight
	// would be the one it has without its hinge.
	line:            V3,             // the push on b, and against a
	turn_a, turn_b:  V3,             // the change of spin
	light:           f32,            // and of the speed along it
	position, speed: f32,
	push:            Efforts,        // of the spring and the steady force, in this sub-step
}

// ---- The list, by number

find_link :: proc(s: ^State, number: u64) -> int {
	low, high := 0, len(s.links)
	for low < high {
		m := (low + high) / 2
		if s.links[m].number < number do low = m + 1
		else do high = m
	}
	return low
}
link_of :: proc(s: ^State, number: u64) -> (l: ^Link, err: Error) {
	if s == nil do return nil, .Not_Ready
	i := find_link(s, number)
	if i == len(s.links) || s.links[i].number != number do return nil, .Gone
	return &s.links[i], .None
}

// Everything but the slots is checked here, for join and for load.
enter_link :: proc(s: ^State, l: Link) -> Error {
	if l.a == l.b || !fine_v(l.on_a) || !fine_v(l.on_b) || !fine_drive(l.kind, l.drive) do return .Bad_Value
	if s.slots[l.a].kind != .Free && s.slots[l.b].kind != .Free do return .Wrong_Kind
	i := find_link(s, l.number)
	if i < len(s.links) && s.links[i].number == l.number do return .Number_Taken
	if len(s.links) >= 1 << 30 do return .Too_Many
	if room(&s.links, len(s.links) + 1) != nil do return .Out_Of_Memory
	untie(s)
	inject_at(&s.links, i, l)
	tie(s)
	return .None
}

fine_drive :: proc(kind: Joint_Kind, d: Drive) -> bool {
	if !fine(d.low, d.high, d.stiffness, d.rest, d.damping, d.force, d.motor.wish, d.motor.fastest, d.motor.most, d.motor.rate) do return false
	if min(d.stiffness, d.damping, d.motor.fastest, d.motor.most, d.motor.rate) < 0 || d.low > d.high || d.motor.mode > max(type_of(d.motor.mode)) do return false
	return kind == .Slider || (d.low >= -3 && d.high <= 3)
}

// Each body knows its joints, and each free one the next of the free bodies it is joined to, in a ring.
untie :: proc(s: ^State) {
	for l in s.links do for slot in ([2]u32{l.a, l.b}) do s.slots[slot].link, s.slots[slot].mate = 0, slot
}
tie :: proc(s: ^State) {
	for &l, i in s.links {
		a, b := &s.slots[l.a], &s.slots[l.b]
		l.next = {a.link, b.link}
		a.link, b.link = i32(i + 1), i32(i + 1)
		if a.kind != .Free || b.kind != .Free do continue
		at := a.mate
		for at != l.a && at != l.b do at = s.slots[at].mate
		if at != l.b do a.mate, b.mate = b.mate, a.mate
	}
}

wake_link :: proc(s: ^State, a, b: u32) {
	for slot in ([2]u32{a, b}) {
		wake(s, slot)
		s.slots[slot].still = 0
	}
	by_number(s)
}

// Joined directly, by a joint that keeps them from colliding.
kept_apart :: proc(s: ^State, a, b: u32) -> bool {
	for i := s.slots[a].link; i != 0; {
		l := &s.links[i - 1]
		if (l.a == b || l.b == b) && !l.touch do return true
		i = l.next[0 if l.a == a else 1]
	}
	return false
}

// ---- Solving

// Where it is, from where the bodies are now.
aim :: proc(r: ^Row, a, b: ^Body) {
	l, x, y := r.link, r.x, r.y
	r.axis = rotate(x.turn, l.axis)
	r.arm_a, r.arm_b = rotate(x.turn, l.on_a - a.middle), rotate(y.turn, l.on_b - b.middle)
	r.off = (b.centre - a.centre) + (y.moved - x.moved) + r.arm_b - r.arm_a
	q := conj(x.turn) * y.turn
	if q.w < 0 do q = -q
	switch l.kind {
	case .Hinge:
		r.position = 2 * angle(q.x * l.axis.x + q.y * l.axis.y + q.z * l.axis.z, q.w)
		r.tilt = cross(r.axis, rotate(y.turn, l.axis))
	case .Slider:
		r.position = dot(r.off, r.axis)
		r.tilt = rotate(x.turn, 2 * V3{q.x, q.y, q.z})
		r.arm_a += r.off
	}
}

// How its bodies answer to pushes there.
weigh :: proc(r: ^Row) {
	x, y := r.x, r.y
	pull, twist: M3
	for i in 0 ..< 3 {
		e: V3
		e[i] = 1
		pull[i] = e * (x.lightness + y.lightness) + cross(times(x.loosening, cross(r.arm_a, e)), r.arm_a) + cross(times(y.loosening, cross(r.arm_b, e)), r.arm_b)
		twist[i] = x.loosening[i] + y.loosening[i]
	}
	// The inverse for the two directions square to the axis only.
	square :: proc(m: M3, axis: V3) -> (out: M3) {
		u := square_to(axis)
		v := cross(axis, u)
		mu, mv := times(m, u), times(m, v)
		a, b, c := dot(u, mu), dot(u, mv), dot(v, mv)
		d := 1 / (a * c - b * b)
		for i in 0 ..< 3 do out[i] = (u * (c * u[i] - b * v[i]) + v * (a * v[i] - b * u[i])) * d
		return
	}
	switch r.link.kind {
	case .Hinge:
		r.pull, r.twist = inverse(pull), square(twist, r.axis)
		r.turn_a, r.turn_b = times(x.loosening, r.axis), times(y.loosening, r.axis)
		r.line = -times(r.pull, cross(r.turn_a, r.arm_a) + cross(r.turn_b, r.arm_b))
		r.turn_a += times(x.loosening, cross(r.arm_a, r.line))
		r.turn_b += times(y.loosening, cross(r.arm_b, r.line))
		r.light = dot(r.axis, r.turn_a + r.turn_b)
	case .Slider:
		r.pull, r.twist = square(pull, r.axis), inverse(twist)
		r.line = r.axis
		u, v := cross(r.arm_a, r.axis), cross(r.arm_b, r.axis)
		r.turn_a, r.turn_b = times(x.loosening, u), times(y.loosening, v)
		back := -times(r.twist, r.turn_a + r.turn_b)
		r.turn_a += times(x.loosening, back)
		r.turn_b += times(y.loosening, back)
		r.light = x.lightness + y.lightness + dot(u, r.turn_a) + dot(v, r.turn_b)
	}
}

drive_speed :: #force_inline proc "contextless" (r: ^Row) -> f32 {
	spin := r.y.spin - r.x.spin
	if r.link.kind == .Hinge do return dot(r.axis, spin)
	return dot(r.axis, r.y.speed + cross(r.y.spin, r.arm_b) - r.x.speed - cross(r.x.spin, r.arm_a))
}
push_along :: #force_inline proc "contextless" (r: ^Row, push: f32) {
	r.x.speed -= r.line * (push * r.x.lightness)
	r.y.speed += r.line * (push * r.y.lightness)
	r.x.spin -= r.turn_a * push
	r.y.spin += r.turn_b * push
}
push_pull :: #force_inline proc "contextless" (r: ^Row, push: V3) {
	r.x.speed -= push * r.x.lightness
	r.x.spin -= times(r.x.loosening, cross(r.arm_a, push))
	r.y.speed += push * r.y.lightness
	r.y.spin += times(r.y.loosening, cross(r.arm_b, push))
}
push_twist :: #force_inline proc "contextless" (r: ^Row, push: V3) {
	r.x.spin -= times(r.x.loosening, push)
	r.y.spin += times(r.y.loosening, push)
}

// False when there is no memory.
prepare_links :: proc(s: ^State) -> bool {
	clear(&s.rows)
	clear(&s.again)
	if len(s.links) == 0 do return true
	if room(&s.rows, len(s.links)) != nil || room(&s.again, len(s.contacts)) != nil do return false
	for &l in s.links {
		a, b := &s.slots[l.a], &s.slots[l.b]
		l.state.work = {}                    // a sleeping one still holds with the same force
		if (a.kind != .Free || a.asleep) && (b.kind != .Free || b.asleep) do continue
		r := Row{link = &l, x = &s.movers[0 if a.kind == .Fixed else a.mover], y = &s.movers[0 if b.kind == .Fixed else b.mover]}
		l.state = {}
		aim(&r, a, b)
		r.speed = drive_speed(&r)
		l.state.stiffness = l.drive.stiffness
		append(&s.rows, r)
	}
	for i in s.sorted {
		c := &s.contacts[i]
		if s.slots[c.owner].link != 0 || (c.b != 0 && s.slots[c.other].link != 0) do append(&s.again, i)
	}
	return true
}

// At the start of a sub-step: the springs, and once more what the joint pushed in the last one.
start_links :: proc(s: ^State, h: f32) {
	for &r in s.rows {
		l := r.link
		d := &l.drive
		aim(&r, &s.slots[l.a], &s.slots[l.b])
		weigh(&r)
		stiffness := min(d.stiffness, 1 / (h * h * r.light))        // more would throw it further than it came from
		l.state.stiffness = min(l.state.stiffness, stiffness)
		r.push = {spring = (d.rest - r.position) * stiffness * h, steady = d.force * h}
		p := &l.along
		p.motor = clamp(p.motor, -d.motor.most * h, d.motor.most * h) if d.motor.mode != .Off else 0
		if d.damping == 0 do p.damper = 0
		if !d.limited do p.low, p.high = 0, 0
		if l.kind == .Slider do l.pull -= r.axis * dot(r.axis, l.pull)
		else do l.twist -= r.axis * dot(r.axis, l.twist)
		push_along(&r, r.push.spring + r.push.steady + p.motor + p.damper + p.low - p.high)
		push_twist(&r, l.twist)
		push_pull(&r, l.pull)
	}
}

// After the bodies have moved.
follow_links :: proc(s: ^State) {
	for &r in s.rows {
		aim(&r, &s.slots[r.link.a], &s.slots[r.link.b])
		weigh(&r)
	}
}

solve_links :: proc(s: ^State, h: f32, relax: bool, rate, share, less: f32) {
	out := s.def.metre * PUSH_OUT
	share, less := share, less
	firm := rate * h * rate * h if !relax else 0
	if relax do share, less = 1, 0
	for &r in s.rows {
		l := r.link
		d, p := &l.drive, &l.along
		if d.motor.mode != .Off {
			wish := d.motor.wish
			if d.motor.mode == .Position {
				part := f32(CATCH_UP)
				if d.motor.rate > 0 do part = min(part, d.motor.rate*h)
				wish = clamp((wish - r.position) * (part / h), -d.motor.fastest, d.motor.fastest)
			}
			new := clamp(p.motor + (wish - drive_speed(&r)) / r.light, -d.motor.most * h, d.motor.most * h)
			push_along(&r, new - p.motor)
			p.motor = new
		}
		if d.damping > 0 {
			give := 1 / (d.damping * h)
			more := -(drive_speed(&r) + p.damper * give) / (r.light + give)
			push_along(&r, more)
			p.damper += more
		}
		if d.limited {
			most := out if l.kind == .Slider else PUSH_OUT
			for side in ([2]f32{1, -1}) {
				gap := (r.position - d.low) if side == 1 else (d.high - r.position)
				push := &p.low if side == 1 else &p.high
				bias, part, back := f32(0), f32(1), f32(0)
				if gap > 0 do bias = gap / h
				else if !relax do bias, part, back = max(gap * rate, -most), share, less
				new := max(push^ - part * (side * drive_speed(&r) + bias) / r.light - back * push^, 0)
				push_along(&r, side * (new - push^))
				push^ = new
			}
		}
		bias := V3(0) if relax else at_most(r.tilt * rate, PUSH_OUT)
		more := -times(r.twist, r.y.spin - r.x.spin + bias) * (1 - firm) - l.twist * firm
		push_twist(&r, more)
		l.twist += more
		bias = V3(0) if relax else at_most(r.off * rate, out)
		more = -times(r.pull, r.y.speed + cross(r.y.spin, r.arm_b) - r.x.speed - cross(r.x.spin, r.arm_a) + bias) * share - l.pull * less
		push_pull(&r, more)
		l.pull += more
	}
}

// At the end of a sub-step. Every push times the mean of the speeds before and after: summed over all pushes that is
// exactly the change of energy.
count_links :: proc(s: ^State, dt: f32) {
	for &r in s.rows {
		l := r.link
		p := &l.along
		after := drive_speed(&r)
		mean := (r.speed + after) / 2
		r.speed = after
		r.push.motor, r.push.damper, r.push.limit = p.motor, p.damper, p.low - p.high
		add :: proc(to: ^Efforts, e: Efforts, by: f32) {
			to.motor += e.motor * by
			to.spring += e.spring * by
			to.damper += e.damper * by
			to.steady += e.steady * by
			to.limit += e.limit * by
		}
		add(&l.state.force, r.push, 1 / dt)
		add(&l.state.work, r.push, mean)
		if l.drive.limited {
			l.state.low |= p.low > 0 || r.position <= l.drive.low
			l.state.high |= p.high > 0 || r.position >= l.drive.high
		}
	}
}

// A saved world has to stay one that can be loaded.
settle_links :: proc(s: ^State) {
	tame :: proc(v: ^f32) {v^ = clamp(v^, -LIMIT, LIMIT) if v^ == v^ else 0}
	for &r in s.rows {
		l := r.link
		for axis in 0 ..< 3 {
			tame(&l.pull[axis])
			tame(&l.twist[axis])
		}
		for v in ([4]^f32{&l.along.motor, &l.along.damper, &l.along.low, &l.along.high}) do tame(v)
		for e in ([2]^Efforts{&l.state.force, &l.state.work}) do for v in ([5]^f32{&e.motor, &e.spring, &e.damper, &e.steady, &e.limit}) do tame(v)
	}
}

// The angle of the point (x, y), -pi to pi. Written out like everything else in maths.odin: at most 3e-7 off.
angle :: proc "contextless" (y, x: f32) -> f32 {
	u, v := abs(x), abs(y)
	if u == 0 && v == 0 do return 0
	t := min(u, v) / max(u, v)
	base := f32(0)
	if t > 0.41421356 do t, base = (t - 1) / (t + 1), math.PI / 4
	z := t * t
	a := base + (((8.05374449538e-2 * z - 1.38776856032e-1) * z + 1.99777106478e-1) * z - 3.33329491539e-1) * z * t + t
	if v > u do a = math.PI / 2 - a
	if x < 0 do a = math.PI - a
	return -a if y < 0 else a
}
