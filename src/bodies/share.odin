// SPDX-License-Identifier: GPL-2.0-or-later
// Which foot pushes how: all points on the ground together give the wanted push and torque with the least strain of the joints. Where a
// joint can't do its part it is held at what it can, and the rest is shared again around it: the push moves under the foot, or to other
// feet. Only what then can't be had is missing.
package bodies

import "core:math/linalg"

@(private = "file")
Load :: struct {
	leg, first, count: int,
	ways:  [4][TURNS]V3,         // of its points with its joints, in the world
	costs: [TURNS]f64,           // of a newton metre, squared
	held:  [TURNS]bool,
	gives: [TURNS]f64,           // newton metres, of a held one
	mixes: [TURNS][TURNS]f64,
}

// `points` of one leg lie side by side. Their pushes are found here; those that would have to pull on the ground are off.
@(private)
share_out :: proc(m: ^Mover, t: ^Trunk, shapes: []Shape, points: []Point, push, torque, soft_push: V3, soft_turn, dt: f64) {
	weight := m.mass * GRAVITY
	bare := 0.02 / (weight * weight)          // the strain of a push that no joint feels
	loads: [32]Load
	legs := 0
	to_body := linalg.transpose(t.turn)
	for &p, i in points {
		if legs == 0 || loads[legs - 1].leg != p.leg {
			loads[legs] = {leg = p.leg, first = i}
			m.feet[p.leg].wants, m.feet[p.leg].lacks = 0, 0
			legs += 1
		}
		load := &loads[legs - 1]
		l := &m.legs[p.leg]
		j := ways(l, &shapes[p.leg], to_body * (p.at - t.at))
		for k in 0 ..< l.count {
			load.ways[load.count][k] = t.turn * j[k]
			if load.count == 0 do load.costs[k] = cost_of(l, k, -load.ways[0][k].z)      // a guess, for a push straight up
		}
		load.count += 1
	}

	for round in 0 ..< 16 {
		sum: [6][6]f64
		wanted := [6]f64{push.x, push.y, push.z, torque.x, torque.y, torque.z}
		for i in 0 ..< 3 do sum[i][i], sum[3 + i][3 + i] = soft_push[i] * soft_push[i], soft_turn * soft_turn
		for &load in loads[:legs] {
			mix(m, &load, points, bare)
			// What it gives for a unit of each of the six, and by itself for what is held.
			for i in 0 ..= 6 {
				unit: [6]f64
				if i < 6 do unit[i] = 1
				adds := gives(m, &load, points, unit, bare, i == 6)
				for f, n in adds[:load.count] {
					turns := linalg.cross(points[load.first + n].from, f)
					for part, at in ([6]f64{f.x, f.y, f.z, turns.x, turns.y, turns.z}) {
						if i < 6 do sum[at][i] += part
						else do wanted[at] -= part
					}
				}
			}
		}
		x := solve(sum, wanted, 6)
		again := false
		for &load in loads[:legs] {
			pushes := gives(m, &load, points, x, bare, true)
			for f, n in pushes[:load.count] do if p := &points[load.first + n]; !p.off {
				p.push = f
				if f.z < 0 do p.off, p.push, again = true, 0, true
			}
		}
		if again do continue
		for &load in loads[:legs] {
			l, foot := &m.legs[load.leg], &m.feet[load.leg]
			asked: [TURNS]f64
			for n in 0 ..< load.count do for k in 0 ..< l.count do asked[k] -= linalg.dot(load.ways[n][k], points[load.first + n].push)
			if round == 0 {
				// Now it shows which way each joint has to turn, and it isn't as strong both ways.
				for k in 0 ..< l.count do if cost := cost_of(l, k, asked[k]); cost != load.costs[k] do load.costs[k], again = cost, true
				if again do continue
			}
			_, _, got := pull(l, asked, springs_of(l, foot), foot.spins, foot.held, dt)
			// Far harder than the wanted push, or the weight would overrun it.
			for k in 0 ..< l.count do if most := max(l.strong[k][0], l.strong[k][1]); abs(asked[k]) > 0.04 * most && got[k] / asked[k] < 0.95 {
				// Only for who asks what is too weak: later rounds want no more of it than it has.
				if !load.held[k] do foot.wants[k], foot.lacks[k] = asked[k], 1 - clamp(got[k] / asked[k], 0, 1)
				load.held[k], load.gives[k], load.costs[k] = true, got[k], 10_000 / (most * most)
				again = true
			}
		}
		if !again do break
	}
	sum: V3
	for p in points do if !p.off do sum += p.push
	m.missed = clamp(1 - linalg.dot(sum, push) / max(linalg.dot(push, push), 1e-9), 0, 1)
}

@(private = "file")
cost_of :: proc(l: ^Leg_Def, k: int, torque: f64) -> f64 {
	strong := max(l.strong[k][1 if torque > 0 else 0], 0.15 * max(l.strong[k][0], l.strong[k][1]))
	return 1 / (strong * strong)
}

// The pushes with the least strain for given pulls u solve (bare + Σ cost way wayᵀ) f = u, all points of the leg at once. By way of the
// joints, of which there are few: this is the inverse for those.
@(private = "file")
mix :: proc(m: ^Mover, load: ^Load, points: []Point, bare: f64) {
	n := m.legs[load.leg].count
	a: [TURNS][TURNS]f64
	for i in 0 ..< n {
		a[i][i] = bare / load.costs[i]
		for j in 0 ..< n do for p in 0 ..< load.count do if !points[load.first + p].off do a[i][j] += linalg.dot(load.ways[p][i], load.ways[p][j])
	}
	for i in 0 ..< n {
		unit: [TURNS]f64
		unit[i] = 1
		load.mixes[i] = solve(a, unit, n)
	}
}

// The pushes of a leg's points for these six of the whole body, and with `held` also those by which its held joints give what they can.
@(private = "file")
gives :: proc(m: ^Mover, load: ^Load, points: []Point, x: [6]f64, bare: f64, held: bool) -> (f: [4]V3) {
	n := m.legs[load.leg].count
	through: [TURNS]f64
	for &u, i in f[:load.count] do if p := &points[load.first + i]; !p.off {
		u = V3{x[0], x[1], x[2]} + linalg.cross(V3{x[3], x[4], x[5]}, p.from)
		if held do for k in 0 ..< n do if load.held[k] do u -= load.ways[i][k] * (load.costs[k] * load.gives[k])
		for k in 0 ..< n do through[k] += linalg.dot(load.ways[i][k], u)
	}
	for &u, i in f[:load.count] do if !points[load.first + i].off {
		for a in 0 ..< n {
			c: f64
			for k in 0 ..< n do c += load.mixes[a][k] * through[k]
			u -= load.ways[i][a] * c
		}
		u /= bare
	} else do u = 0
	return
}
