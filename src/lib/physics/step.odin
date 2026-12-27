// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

import "base:intrinsics"
import "core:math"

// One step: find who touches, solve the contacts in short sub-steps, move, and let what has been still for a while sleep.
//
// The result doesn't depend on the order of anything but this:
//   - bodies go by number, and so do the contacts: owner, other, their shapes, triangle;
//   - contacts are solved in batches. No two of a batch share a body that can move, so within one the order is free.

// Metres, seconds and radians.
SLOP :: 0.005            // the overlap that contacts keep
PUSH_OUT :: 3.0          // bodies inside each other come apart no faster than this
STILL :: 0.05            // clearly slower than this on average for STILL_TIME, and a body may sleep
STILL_TIME :: 0.5
BOUNCES_FROM :: 1.0      // slower than this, nothing bounces
FASTEST :: 500.0
SPIN_MOST :: 0.5         // in one sub-step
STIFF :: 30.0            // contacts give like a spring of this many swings a second, at most a quarter of the sub-steps
DAMPED :: 10.0           // and this many times more damped than it needs to stop swinging

// What a contact remembers for the next step.
Kept :: struct {
	owner, other: u32,          // slots. The owner is .Free; of two such, it has the lower number
	piece, on:    i32,          // the owner's, the other's
	triangle:     i32,
	n:            i32,
	at:           [4]V3,        // from the owner's centre
	push:         [4]f32,
	rub:          [4]V3,
	taken:        [4]bool,      // only within a step
}

Pair :: struct {
	owner, other: u32,
	piece, on:    i32,
}

Point :: struct {
	ra, rb:                  V3,      // from the centres of mass
	gap:                     f32,
	push, most:              f32,
	rub:                     [2]f32,
	give_n, give_1, give_2:  f32,     // 1 / (change of speed for a push of 1)
	closing:                 f32,     // the speed along the normal before the step
}

Contact :: struct {
	owner, other:       u32,
	piece, on:          i32,
	triangle, n:        i32,
	a, b:               i32,          // movers
	normal, t1, t2:     V3,           // from the owner to the other
	friction, bounce:   f32,
	points:             [4]Point,
}

// A body while a step is solved. The first is for everything that stands still.
Mover :: struct {
	speed, spin: V3,
	moved, turned: V3,                // since the step began
	reading:     Reading,
	lightness:   f32,                 // 1 / mass, 0 when nothing can move it
	loosening:   M3,                  // in the world
	turn:        Turn,
}

BATCHES :: 64                             // the first half for two bodies that can move, the rest for one. The last of each
                                          // takes what fits nowhere else and is solved in order

ahead :: proc(s: ^State, b: ^Body, dt: f32) -> f32 {
	if b.kind == .Fixed || b.asleep do return 0
	return (length(b.speed) + length(b.spin) * b.reach + length(s.def.gravity) * abs(b.factor) * dt) * dt
}

// Brings what is worked out from a body's place up to date, and tells the tree when it left its box.
refresh :: proc(s: ^State, b: ^Body, force := false) {
	more := s.def.metre * (SHORT if b.kind == .Fixed else NEAR) + ahead(s, b, s.dt)
	for &p in b.pieces {
		p.world = compose(b.place, p.place)
		p.lo, p.hi = box_around(s, p.solid, p.world)
		p.lo, p.hi = p.lo - more, p.hi + more
		tree := &s.fixed if b.kind == .Fixed else &s.loose
		n := &tree.nodes[p.leaf]
		inside := p.lo.x >= n.lo.x && p.lo.y >= n.lo.y && p.lo.z >= n.lo.z && p.hi.x <= n.hi.x && p.hi.y <= n.hi.y && p.hi.z <= n.hi.z
		if inside && !force do continue
		padding := s.def.metre * (0 if b.kind == .Fixed else PADDING)
		tree_move(tree, p.leaf, p.lo - padding, p.hi + padding)
	}
}

// ---- Sleep. A group is a ring of slots.

wake :: proc(s: ^State, slot: u32) {
	if !s.slots[slot].asleep do return
	at := slot
	for {
		b := &s.slots[at]
		b.asleep, b.still = false, 0
		append(&s.awake, at)              // there is always room for all bodies
		at, b.ring = b.ring, at
		if at == slot do break
	}
	s.unsorted = true
}

// Wakes what rests on something that isn't free itself.
wake_on :: proc(s: ^State, slot: u32) {
	for k in s.resting do if k.other == slot do wake(s, k.owner)
	for l in s.links do if l.a == slot || l.b == slot {
		wake(s, l.a)
		wake(s, l.b)
	}
}

by_number :: proc(s: ^State) {
	if !s.unsorted do return
	s.unsorted = false
	sort_by(s.awake[:], s, proc(s: ^State, a, b: ^u32) -> bool {return s.slots[a^].number < s.slots[b^].number})
	// Their contacts come along.
	old := len(s.kept)
	kept := 0
	for k in s.resting {
		if s.slots[k.owner].asleep {
			s.resting[kept] = k
			kept += 1
		} else do append(&s.kept, k)
	}
	if kept == len(s.resting) do return
	resize(&s.resting, kept)
	// The old ones are in order. So sort the new ones, and put both together from the end. next_kept has room for all.
	news := &s.next_kept
	clear(news)
	append(news, ..s.kept[old:])
	sort_kept(s, news[:])
	for at := len(s.kept) - 1; len(news) > 0; at -= 1 {
		b := &news[len(news) - 1]
		if old > 0 {
			if a := &s.kept[old - 1]; before(s, b.owner, b.other, b.piece, b.on, b.triangle, a.owner, a.other, a.piece, a.on, a.triangle) {
				s.kept[at] = a^
				old -= 1
				continue
			}
		}
		s.kept[at] = pop(news)
	}
}

sort_kept :: proc(s: ^State, list: []Kept) {
	sort_by(list, s, proc(s: ^State, a, b: ^Kept) -> bool {
		return before(s, a.owner, a.other, a.piece, a.on, a.triangle, b.owner, b.other, b.piece, b.on, b.triangle)
	})
}

before :: proc(s: ^State, o1, x1: u32, p1, q1, t1: i32, o2, x2: u32, p2, q2, t2: i32) -> bool {
	if o1 != o2 do return s.slots[o1].number < s.slots[o2].number
	if x1 != x2 do return s.slots[x1].number < s.slots[x2].number
	if p1 != p2 do return p1 < p2
	if q1 != q2 do return q1 < q2
	return t1 < t2
}

// Takes the bodies that leave off all lists of a step.
forget_leaving :: proc(s: ^State) {
	untie(s)
	joints := 0
	for l in s.links do if !s.slots[l.a].leaving && !s.slots[l.b].leaving {
		s.links[joints] = l
		joints += 1
	}
	resize(&s.links, joints)
	tie(s)
	for list in ([2]^[dynamic]Kept{&s.kept, &s.resting}) {
		n := 0
		for k in list do if !s.slots[k.owner].leaving && !s.slots[k.other].leaving {
			list[n] = k
			n += 1
		}
		resize(list, n)
	}
	for list in ([2]^[dynamic]u32{&s.awake, &s.driven}) {
		n := 0
		for slot in list do if !s.slots[slot].leaving {
			list[n] = slot
			n += 1
		}
		resize(list, n)
	}
}

// ---- Who touches whom

boxes_meet :: #force_inline proc "contextless" (p, q: ^Piece) -> bool {
	return p.lo.x <= q.hi.x && q.lo.x <= p.hi.x && p.lo.y <= q.hi.y && q.lo.y <= p.hi.y && p.lo.z <= q.hi.z && q.lo.z <= p.hi.z
}

// Calls for each touching pair of convex solids.
Meeting :: struct {
	s:        ^State,
	pair:     Pair,
	margin:   f32,
	flip:     bool,            // the owner's shape goes second
	mesh:     ^Mesh_Data,
	walk:     Walk,
	done:     bool,
}

meeting :: proc(m: ^Meeting, s: ^State, pair: Pair, margin: f32) {
	m.s, m.pair, m.margin, m.flip, m.mesh, m.done = s, pair, margin, false, nil, false
	q := &s.slots[pair.other].pieces[pair.on]
	if ground, is := q.solid.(Mesh); is {
		p := &s.slots[pair.owner].pieces[pair.piece]
		m.flip, m.mesh = true, s.meshes[ground.number]
		lo, hi := box_around(s, p.solid, relative(q.world, p.world))
		m.walk = walk(&m.mesh.tree, lo - margin, hi + margin)
	}
}

meeting_next :: proc(m: ^Meeting) -> (found: Manifold, triangle: i32, ok: bool) {
	p := &m.s.slots[m.pair.owner].pieces[m.pair.piece]
	q := &m.s.slots[m.pair.other].pieces[m.pair.on]
	if m.mesh == nil {
		if m.done do return
		m.done = true
		found, ok = collide(m.s, p, p.world, q, q.world, -1, m.margin)
		return found, -1, ok
	}
	for leaf in next(&m.walk) {
		if hit, touched := collide(m.s, q, q.world, p, p.world, int(leaf.a), m.margin); touched {
			hit.normal = -hit.normal
			return hit, leaf.a, true
		}
	}
	return
}

// Whether the two press on each other, not only pass near.
press :: proc(s: ^State, pair: Pair, margin: f32) -> bool {
	m: Meeting = ---
	meeting(&m, s, pair, margin)
	for found in meeting_next(&m) do for i in 0 ..< found.n do if found.touches[i].gap <= 0 do return true
	return false
}

// Everybody awake looks around. Whoever sleeps and is pressed on wakes, and looks around too.
find_pairs :: proc(s: ^State, dt: f32) -> bool {
	for again := true; again; {
		again = false
		by_number(s)
		clear(&s.pairs)
		near := s.def.metre * NEAR
		for i := 0; i < len(s.awake); i += 1 {        // it may grow
			slot := s.awake[i]
			b := &s.slots[slot]
			for &p, k in b.pieces do for tree in ([2]^Tree{&s.fixed, &s.loose}) {
				w := walk(tree, p.lo, p.hi)
				for leaf in next(&w) {
					if u32(leaf.a) == slot do continue
					o := &s.slots[leaf.a]
					q := &o.pieces[leaf.b]
					if (o.kind == .Free && !o.asleep && o.number < b.number) || !boxes_meet(&p, q) do continue
					if b.link != 0 && kept_apart(s, slot, u32(leaf.a)) do continue
					pair := Pair{slot, u32(leaf.a), i32(k), leaf.b}
					if o.asleep && press(s, pair, near) {
						wake(s, u32(leaf.a))
						again = true
					}
					if again do continue
					if _, e := append(&s.pairs, pair); e != nil do return false
				}
			}
		}
		for slot in s.driven {
			b := &s.slots[slot]
			if b.speed == 0 && b.spin == 0 do continue
			for &p, k in b.pieces {
				w := walk(&s.loose, p.lo, p.hi)
				for leaf in next(&w) {
					o := &s.slots[leaf.a]
					if !o.asleep || !boxes_meet(&p, &o.pieces[leaf.b]) do continue
					if o.link != 0 && kept_apart(s, u32(leaf.a), slot) do continue
					if press(s, {u32(leaf.a), slot, leaf.b, i32(k)}, near) {
						wake(s, u32(leaf.a))
						again = true
					}
				}
			}
		}
	}
	return true
}

find_contacts :: proc(s: ^State, dt: f32) -> bool {
	clear(&s.contacts)
	near := s.def.metre * NEAR
	kept := 0
	// The owners come by number already. With each one's pairs in order the contacts are too.
	for begun := 0; begun < len(s.pairs); {
		end := begun + 1
		for end < len(s.pairs) && s.pairs[end].owner == s.pairs[begun].owner do end += 1
		mine := s.pairs[begun:end]
		begun = end
		for x in 1 ..< len(mine) {
			c := mine[x]
			y := x
			for y > 0 && before(s, c.owner, c.other, c.piece, c.on, 0, mine[y - 1].owner, mine[y - 1].other, mine[y - 1].piece, mine[y - 1].on, 0) {
				mine[y] = mine[y - 1]
				y -= 1
			}
			mine[y] = c
		}
	}
	for pair in s.pairs {
		a, b := &s.slots[pair.owner], &s.slots[pair.other]
		margin := near + ahead(s, a, dt) + ahead(s, b, dt)
		p, q := &a.pieces[pair.piece], &b.pieces[pair.on]
		if _, mesh := q.solid.(Mesh); mesh {
			if !mesh_contacts(s, pair, margin) do return false
		} else if found, ok := collide(s, p, p.world, q, q.world, -1, margin); ok {
			c := Contact{owner = pair.owner, other = pair.other, piece = pair.piece, on = pair.on, triangle = -1, n = i32(found.n), normal = found.normal}
			c.friction, c.bounce = root(p.friction * q.friction), max(p.bounce, q.bounce)
			for t, k in found.touches[:found.n] do c.points[k] = {ra = t.at - a.centre, rb = t.at - b.centre, gap = t.gap}
			if _, e := append(&s.contacts, c); e != nil do return false
		}
	}
	// What the same points pushed in the last step.
	for i := 0; i < len(s.contacts); {
		c := &s.contacts[i]
		mine := 1
		for i + mine < len(s.contacts) && same_pair(c, &s.contacts[i + mine]) do mine += 1
		defer i += mine
		for kept < len(s.kept) {
			k := &s.kept[kept]
			if !before(s, k.owner, k.other, k.piece, k.on, -1, c.owner, c.other, c.piece, c.on, -1) do break
			kept += 1
		}
		old := 0
		for kept + old < len(s.kept) && same_pair(c, &s.kept[kept + old]) {
			s.kept[kept + old].taken = false
			old += 1
		}
		if old == 0 do continue
		for &c in s.contacts[i:][:mine] {
			c.t1 = square_to(c.normal)
			c.t2 = cross(c.normal, c.t1)
			// The nearest of the old points, each once, if it is near enough. One on each side always belong together: a ball rolls.
			for &p in c.points[:c.n] {
				best: ^Kept
				at, nearest := 0, 4 * near * near
				for &k in s.kept[kept:][:old] {
					if !goes_on(s, &k, &c) do continue
					alone := c.n == 1 && k.n == 1 && k.triangle == c.triangle
					for j in 0 ..< int(k.n) {
						d := p.ra - k.at[j]
						if !k.taken[j] && (dot(d, d) < nearest || (alone && best == nil)) do best, at, nearest = &k, j, dot(d, d)
					}
				}
				if best == nil do continue
				best.taken[at] = true
				p.push, p.rub = best.push[at], {dot(best.rub[at], c.t1), dot(best.rub[at], c.t2)}
			}
		}
	}
	return true
}

same_pair :: #force_inline proc "contextless" (a: ^$A, b: ^$B) -> bool {
	return a.owner == b.owner && a.other == b.other && a.piece == b.piece && a.on == b.on
}

// The highest speed and spin in a sub-step of h.
@(private = "file")
limits :: proc(s: ^State, h: f32) -> (speed, spin: f32) {return s.def.metre * FASTEST, SPIN_MOST / h}
at_most :: proc(v: V3, most: f32) -> V3 {
	l := length(v)
	if l <= most do return v
	return v * (most / l) if l < max(f32) else 0      // also for what isn't a number
}

// ---- Solving

prepare :: proc(s: ^State) -> bool {
	if resize(&s.movers, 1 + len(s.awake) + len(s.driven)) != nil do return false
	if resize(&s.sorted, len(s.contacts)) != nil do return false
	if resize(&s.batch, len(s.contacts)) != nil do return false
	if room(&s.turns, len(s.contacts)) != nil || room(&s.wides, len(s.contacts) / 4) != nil do return false
	if room(&s.resting, len(s.resting) + len(s.contacts)) != nil do return false
	// Everything that rests may wake at once, when no memory can be asked for.
	if room(&s.kept, len(s.resting) + len(s.contacts)) != nil do return false
	if room(&s.next_kept, len(s.resting) + len(s.contacts)) != nil do return false
	if room(&s.moved, len(s.awake) + len(s.driven)) != nil do return false

	s.movers[0] = {turn = 1}
	for slot, i in s.awake {
		b := &s.slots[slot]
		b.mover, b.busy = i32(1 + i), 0
		s.movers[1 + i] = {speed = b.speed, spin = b.spin, lightness = 1 / b.mass, loosening = turned(b.loosening, b.place.turn), turn = b.place.turn}
	}
	fastest, most_spin := limits(s, s.dt / f32(s.def.sub_steps))
	for slot, i in s.driven {
		b := &s.slots[slot]
		b.speed, b.spin = at_most(b.speed, fastest), at_most(b.spin, most_spin)
		b.mover = i32(1 + len(s.awake) + i)
		s.movers[b.mover] = {speed = b.speed, spin = b.spin, turn = b.place.turn}
	}

	counts: [BATCHES + 1]int
	for &c, i in s.contacts {
		a, b := &s.slots[c.owner], &s.slots[c.other]
		both := b.kind == .Free && !b.asleep
		c.a, c.b = a.mover, b.mover if both || b.kind == .Driven else 0
		taken := a.busy | (b.busy if both else 0)
		free := ~taken & (0x7fff_ffff if both else 0x7fff_ffff << 32)
		batch := BATCHES / 2 - 1 if both else BATCHES - 1
		if free != 0 {
			batch = int(intrinsics.count_trailing_zeros(free))
			a.busy |= 1 << uint(batch)
			if both do b.busy |= 1 << uint(batch)
		}
		s.batch[i] = u8(batch)
		counts[batch + 1] += 1

		x, y := &s.movers[c.a], &s.movers[c.b]
		c.t1 = square_to(c.normal)
		c.t2 = cross(c.normal, c.t1)
		light := x.lightness + y.lightness
		for &p in c.points[:c.n] {
			give :: #force_inline proc "contextless" (x, y: ^Mover, p: ^Point, n: V3, light: f32) -> f32 {
				u, v := cross(p.ra, n), cross(p.rb, n)
				return 1 / (light + dot(u, times(x.loosening, u)) + dot(v, times(y.loosening, v)))
			}
			p.give_n, p.give_1, p.give_2 = give(x, y, &p, c.normal, light), give(x, y, &p, c.t1, light), give(x, y, &p, c.t2, light)
			p.closing = dot(c.normal, y.speed + cross(y.spin, p.rb) - x.speed - cross(x.spin, p.ra))
			// No more than stops the fastest body, whatever a saved world says.
			p.push = min(p.push, fastest * p.give_n)
			p.rub = {clamp(p.rub[0], -fastest * p.give_1, fastest * p.give_1), clamp(p.rub[1], -fastest * p.give_2, fastest * p.give_2)}
			p.most = 0
		}
	}
	for i in 1 ..= BATCHES do counts[i] += counts[i - 1]
	for i in 0 ..< len(s.contacts) {
		s.sorted[counts[s.batch[i]]] = u32(i)
		counts[s.batch[i]] += 1
	}
	return prepare_links(s)
}

hit :: #force_inline proc "contextless" (x, y: ^Mover, p: ^Point, blow: V3) {
	x.speed -= blow * x.lightness
	x.spin -= times(x.loosening, cross(p.ra, blow))
	y.speed += blow * y.lightness
	y.spin += times(y.loosening, cross(p.rb, blow))
}

solve :: proc(s: ^State, h: f32) {
	// Sub-steps of a spring that is damped far more than needed, solved with its end in mind, so it can't overshoot.
	soft :: proc(swings, h: f32) -> (rate, share, less: f32) {
		w := 2 * math.PI * swings
		a := 2 * DAMPED + h * w
		b := h * w * a
		return w / a, b / (1 + b), 1 / (1 + b)
	}
	swings := min(STIFF, 0.25 / h)
	for &give, i in s.softness {
		rate, share, less := soft(f32(1 + i) * swings, h)     // the ground gives less
		give = {rate, share, less}
	}
	widen(s)
	slop, out := s.def.metre * SLOP, s.def.metre * PUSH_OUT
	fastest, most_spin := limits(s, h)

	for _ in 0 ..< s.def.sub_steps {
		for slot, i in s.awake {
			b, x := &s.slots[slot], &s.movers[1 + i]
			when METER do x.reading = {speed = x.speed, spin = x.spin, turn = x.turn}
			x.speed += s.def.gravity * (b.factor * h)
			gyrate(b, x, h)
			when METER do x.reading.gyro = times(turned(b.inertia, x.turn), x.spin - x.reading.spin)
			x.speed, x.spin = at_most(x.speed, fastest), at_most(x.spin, most_spin)
			if b.link != 0 do x.loosening = turned(b.loosening, x.turn)
		}
		start_links(s, h)
		for turn in s.turns {
			if turn.wide {
				start_wide(s, &s.wides[turn.at])
				continue
			}
			c := &s.contacts[turn.at]
			x, y := &s.movers[c.a], &s.movers[c.b]
			for &p in c.points[:c.n] do if p.push != 0 do hit(x, y, &p, c.normal * p.push + c.t1 * p.rub[0] + c.t2 * p.rub[1])
		}
		for relax in ([2]bool{false, true}) {
			for round in 0 ..< (ROUNDS if len(s.rows) > 0 else 1) {
				solve_links(s, h, relax, s.softness[1][0], s.softness[1][1], s.softness[1][2])
				if round > 0 {
					for i in s.again do solve_one(s, &s.contacts[i], h, relax, slop, out)
					continue
				}
				for turn in s.turns {
					if turn.wide do solve_wide(s, &s.wides[turn.at], h, relax, slop, out)
					else do solve_one(s, &s.contacts[turn.at], h, relax, slop, out)
				}
			}
			if relax do continue
			when METER do for &r in s.rows do r.first = reaction(&r)
			for &x in s.movers[1:] {
				x.speed, x.spin = at_most(x.speed, fastest), at_most(x.spin, most_spin)
				x.moved += x.speed * h
				x.turned += x.spin * h
				q := x.turn
				x.turn = lengthened(q + quaternion(x = x.spin.x * h / 2, y = x.spin.y * h / 2, z = x.spin.z * h / 2, w = 0) * q)
			}
			follow_links(s)
		}
		when METER do measure(s, h)
		count_links(s, h * f32(s.def.sub_steps))
	}
	narrow(s)
	defer for &x in s.movers[1:] do x.speed, x.spin = at_most(x.speed, fastest), at_most(x.spin, most_spin)
	from := s.def.metre * BOUNCES_FROM
	for i in s.sorted {
		c := &s.contacts[i]
		if c.bounce == 0 do continue
		x, y := &s.movers[c.a], &s.movers[c.b]
		for &p in c.points[:c.n] {
			if p.closing > -from || p.most == 0 do continue
			v := dot(c.normal, y.speed + cross(y.spin, p.rb) - x.speed - cross(x.spin, p.ra))
			new := max(p.push - p.give_n * (v + c.bounce * p.closing), 0)
			d := new - p.push
			p.push = new
			hit(x, y, &p, c.normal * d)
			when METER {
				after := dot(c.normal, y.speed + cross(y.spin, p.rb) - x.speed - cross(x.spin, p.ra))
				s.energy.contact += f64(d * (v + after) / 2)
			}
		}
	}
}

lengthened :: #force_inline proc "contextless" (q: Turn) -> Turn {
	l := 1 / root(q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w)
	return quaternion(x = q.x * l, y = q.y * l, z = q.z * l, w = q.w * l)
}

// A long body that spins keeps its momentum, not its spin. Solved for the spin at the end of the sub-step, one round of
// Newton: that way it loses a little energy instead of gaining some at every turn.
@(private = "file")
gyrate :: proc "contextless" (b: ^Body, x: ^Mover, h: f32) {
	w := unrotate(x.turn, x.spin)
	m := times(b.inertia, w)
	twist := cross(w, m) * h
	if twist == 0 do return
	j: M3
	for axis in 0 ..< 3 {
		e: V3
		e[axis] = 1
		j[axis] = b.inertia[axis] + (cross(w, b.inertia[axis]) - cross(m, e)) * h
	}
	n := cross(j[1], j[2])
	d := dot(j[0], n)
	if d == 0 do return
	w -= V3{dot(twist, n), dot(j[0], cross(twist, j[2])), dot(j[0], cross(j[1], twist))} / d
	x.spin = rotate(x.turn, w)
}

// ---- After it

settle :: proc(s: ^State, dt: f32) {
	metre := s.def.metre
	clear(&s.moved)
	for list, which in ([2][]u32{s.awake[:], s.driven[:]}) {
		for slot in list {
			b := &s.slots[slot]
			x := &s.movers[b.mover]
			if which == 1 && b.speed == 0 && b.spin == 0 do continue
			move := x.moved
			if which == 0 do move = stopped(s, b, move)
			when METER do if which == 0 do s.energy.height -= f64(b.mass * b.factor) * f64(dot(s.def.gravity, move))
			b.centre += move
			for axis in 0 ..< 3 do if !(abs(b.centre[axis]) <= LIMIT) {      // it fell out of the world
				b.centre[axis] = clamp(b.centre[axis], -LIMIT, LIMIT)
				x.speed[axis] = 0
			}
			b.place.turn = x.turn
			b.place.at = b.centre - rotate(x.turn, b.middle)
			if which == 0 {
				b.speed, b.spin = x.speed, x.spin
				// Speed takes back what rest has gained, so that one twitch in a large heap doesn't keep all of it awake for
				// another STILL_TIME. Not above it: whoever moves right now is never still.
				speed := max(length(x.speed), length(x.spin) * b.reach) / (STILL * metre)
				b.still = clamp(b.still + dt * (1 - speed), 0, STILL_TIME)
			}
			refresh(s, b)
			append(&s.moved, Handle(u64(b.generation) << 32 | u64(slot)))
		}
	}
	if len(s.driven) > 0 {
		sort_by(s.moved[:], s, proc(s: ^State, a, b: ^Handle) -> bool {return s.slots[u32(a^)].number < s.slots[u32(b^)].number})
	}

	clear(&s.next_kept)
	for &c in s.contacts {
		k := Kept{owner = c.owner, other = c.other, piece = c.piece, on = c.on, triangle = c.triangle, n = c.n}
		pressed := false
		for p, i in c.points[:c.n] {
			k.at[i], k.push[i], k.rub[i] = p.ra, min(p.push, LIMIT), c.t1 * p.rub[0] + c.t2 * p.rub[1]
			for &v in k.rub[i] do v = clamp(v, -LIMIT, LIMIT)      // a saved world has to stay one that can be loaded
			pressed |= p.most > 0 || p.gap <= 0       // the second as in press: whoever would wake another shares its sleep
		}
		if pressed do append(&s.next_kept, k)
	}
	s.kept, s.next_kept = s.next_kept, s.kept
	settle_links(s)
	fall_asleep(s)
}

// A small ball in the middle of a body that goes far in one step must not pass through the ground.
@(private = "file")
stopped :: proc(s: ^State, b: ^Body, move: V3) -> V3 {
	if length(move) <= b.thin / 2 do return move
	hit, found := ask_sweep(s, Sphere{b.thin / 2}, {b.centre, 1}, move, 0, only_fixed = true)
	if !found || hit.depth > 0 do return move
	return move * hit.part
}

@(private = "file")
fall_asleep :: proc(s: ^State) {
	// The groups: every body points to another of its group or to itself. `ring` is free to use while awake.
	top :: proc(s: ^State, slot: u32) -> u32 {
		at := slot
		for s.slots[at].ring != at {
			s.slots[at].ring = s.slots[s.slots[at].ring].ring
			at = s.slots[at].ring
		}
		return at
	}
	calm := false
	for slot in s.awake {
		b := &s.slots[slot]
		b.ring = slot
		calm |= b.still >= STILL_TIME
	}
	if !calm do return
	for k in s.kept {
		o := &s.slots[k.other]
		switch {
		case o.kind == .Free && !o.asleep:
			a, b := top(s, k.owner), top(s, k.other)
			if a != b do s.slots[max(a, b)].ring = min(a, b)
		case o.kind == .Driven && (o.speed != 0 || o.spin != 0):
			s.slots[k.owner].still = 0
		}
	}
	for r in s.rows {
		l := r.link
		a, b := &s.slots[l.a], &s.slots[l.b]
		if a.kind == .Free && b.kind == .Free {
			i, j := top(s, l.a), top(s, l.b)
			if i != j do s.slots[max(i, j)].ring = min(i, j)
			continue
		}
		free, o := a, b
		if a.kind != .Free do free, o = b, a
		if o.speed != 0 || o.spin != 0 do free.still = 0
	}
	for slot in s.awake {
		s.slots[top(s, slot)].busy = 1
	}
	for slot in s.awake do if s.slots[slot].still < STILL_TIME do s.slots[top(s, slot)].busy = 0
	// Before the rings are made: who sleeps. Then each group's first body holds the ring open while the others step in.
	for slot in s.awake {
		b := &s.slots[slot]
		b.mover = i32(top(s, slot))
	}
	count := 0
	for slot in s.awake {
		b := &s.slots[slot]
		first := u32(b.mover)
		if s.slots[first].busy == 0 {
			s.awake[count] = slot
			count += 1
			continue
		}
		b.asleep, b.speed, b.spin = true, 0, 0
		if first != slot {
			b.ring = s.slots[first].ring
			s.slots[first].ring = slot
		}
	}
	if count == len(s.awake) do return
	resize(&s.awake, count)
	left := 0
	for k in s.kept {
		if s.slots[k.owner].asleep do append(&s.resting, k)
		else {
			s.kept[left] = k
			left += 1
		}
	}
	resize(&s.kept, left)
}

take_step :: proc(s: ^State, dt: f32) -> Error {
	if s == nil do return .Not_Ready
	if !(dt > 0 && dt <= 1) do return .Bad_Value
	by_number(s)
	if s.dt != dt {
		s.dt = dt
		for slot in s.awake do refresh(s, &s.slots[slot])
		for slot in s.driven do refresh(s, &s.slots[slot])
	}
	if !find_pairs(s, dt) || !find_contacts(s, dt) || !prepare(s) do return .Out_Of_Memory
	when METER {
		s.energy = {}
		for slot in s.awake do s.energy.motion -= kinetic(&s.slots[slot])
	}
	solve(s, dt / f32(s.def.sub_steps))
	settle(s, dt)
	when METER do finish_meter(s)
	return .None
}
