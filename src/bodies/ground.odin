// SPDX-License-Identifier: GPL-2.0-or-later
// The ground as the body knows it: a height for each foot, where it stands or is going to, and for the trunk a plane through those. The
// trunk follows the plane no faster than legs can carry it, so an edge under one foot doesn't throw it.
package bodies

import "core:math"
import "core:math/linalg"
import "../lib/physics"

// The plane under the trunk, a step further.
@(private)
feel_ground :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, c: ^Course, dt: f64, metre: f32) {
	// Least squares for the height under the trunk and the slope both ways. Few feet close together say little of a slope, so it is
	// drawn to level.
	sum: [3][3]f64
	heights: [3]f64
	low, near := f64(1e9), 0.0        // a leg going down to lower ground must reach it, so the trunk sinks before
	for &foot, i in m.feet {
		l := &m.legs[i]
		at, counts := foot.aim, 0.0
		if foot.stands {
			held, _, there := held_at(w, &foot, metre)
			if !there do continue
			at, counts = held - {0, 0, drop_of(l)}, 1
			foot.ground, foot.left = at.z, at.z
		} else {
			on := clamp(m.time[l.set] / max(c.step + c.flies, 0.1), 0, 1)
			counts = 0.5 * on * on
			at.z = foot.ground
			if foot.most < low do low, near = foot.most, on
		}
		row := [3]f64{1, at.x - t.at.x, at.y - t.at.y}
		for a in 0 ..< 3 {
			heights[a] += counts * row[a] * at.z
			for b in 0 ..< 3 do sum[a][b] += counts * row[a] * row[b]
		}
	}
	if sum[0][0] < 0.01 {        // in the air: as it was
		m.floor += linalg.dot(m.slope, t.speed.xy) * dt
		return
	}
	// The height is taken from the plane as it was, else drawing the slope to level would move it.
	for k in 1 ..< 3 do sum[k][k] += 0.06 * m.tall * m.tall
	plane := solve(sum, heights, 3)
	quick := 4 / c.step
	if !m.broad do plane[0] += near * min(low - plane[0], 0)
	most := math.tan(math.to_radians(f64(35)))
	for k in 0 ..< 2 do m.slope[k] += (clamp(plane[1 + k], -most, most) - m.slope[k]) * min(quick / 2 * dt, 1)
	along := linalg.dot(m.slope, t.speed.xy)
	m.climbs += clamp((plane[0] - m.floor) * quick * quick - 2 * quick * (m.climbs - along), -0.4 * GRAVITY, 0.4 * GRAVITY) * dt
	m.floor += m.climbs * dt
}

// Where a foot sent to this place finds ground: there, or as near as there is any that it can use. The place is seen from the trunk as
// it will be when the foot comes down.
@(private)
find_ground :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, c: ^Course, i: int, place: V3, until: f64, metre: f32) -> V3 {
	l, foot := &m.legs[i], &m.feet[i]
	then := (c.ahead * c.going + c.left * c.sideways) * until
	height :: proc(m: ^Mover, w: ^physics.World, t: ^Trunk, place: V3, metre: f32) -> (z: f64, ok: bool) {
		above := t.at + place + {0, 0, 0.3}
		hit := physics.ray(w, units(above, metre), units({0, 0, -2 * m.tall - 0.5}, metre), t.body) or_return
		z = metres(hit.at, metre).z
		return z, hit.normal.z > 0.5 && abs(z - m.floor - linalg.dot(m.slope, place.xy)) < 0.4 * m.tall
	}
	at := place + then
	z, ok := height(m, w, t, at, metre)
	if !ok {
		apart := 0.08 * m.tall
		search: for k in 1 ..= 8 do for way in ([2]f64{1, -1}) {
			by := c.ahead * (way * f64(k) * apart)
			if z, ok = height(m, w, t, place + then + by, metre); ok {
				at = place + then + by
				// Not on the very edge.
				if inner, good := height(m, w, t, at + c.ahead * (way * apart), metre); good do at, z = at + c.ahead * (way * apart), inner
				break search
			}
		}
	}
	if ok do foot.ground = z
	foot.aim = t.at + at
	at -= then
	d := V3{linalg.dot(at, c.ahead), linalg.dot(at, c.left), 0} - l.root
	foot.most = foot.ground + math.sqrt(max(0.97 * l.reach * l.reach - d.x * d.x - d.y * d.y, 0.01)) - l.root.z + drop_of(l) - c.high
	foot.most -= linalg.dot(m.slope, then.xy)
	return at
}
