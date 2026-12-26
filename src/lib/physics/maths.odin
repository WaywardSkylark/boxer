// SPDX-License-Identifier: GPL-2.0-or-later
#+private
package physics

import "core:math"

// Everything a world does with numbers is made of + - * / and sqrt, written out. Those give the same bits on every
// system. sin, cos, pow and exp don't, and Odin's matrix product changes with the processor the program is built for.

V3 :: [3]f32
Turn :: quaternion128

LIMIT :: 1e8   // places, moves and speeds beyond this are refused: their squares would overflow

dot :: #force_inline proc "contextless" (a, b: V3) -> f32 {return a.x * b.x + a.y * b.y + a.z * b.z}
cross :: #force_inline proc "contextless" (a, b: V3) -> V3 {
	return {a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}
}
length :: #force_inline proc "contextless" (a: V3) -> f32 {return math.sqrt(dot(a, a))}

root :: #force_inline proc "contextless" (x: f32) -> f32 {return math.sqrt(x)}

// Nothing for a vector too short to have a direction.
direction :: #force_inline proc "contextless" (a: V3) -> (unit: V3, ok: bool) {
	l := length(a)
	if l < 1e-18 do return {}, false
	return a / l, true
}

// Some direction square to a unit vector.
square_to :: proc "contextless" (n: V3) -> V3 {
	side, _ := direction(cross(n, {1, 0, 0} if abs(n.x) < 0.6 else {0, 1, 0}))
	return side
}

rotate :: #force_inline proc "contextless" (q: Turn, v: V3) -> V3 {
	u := V3{q.x, q.y, q.z}
	t := 2 * cross(u, v)
	return v + q.w * t + cross(u, t)
}
unrotate :: #force_inline proc "contextless" (q: Turn, v: V3) -> V3 {return rotate(conj(q), v)}

to_world :: #force_inline proc "contextless" (p: Place, v: V3) -> V3 {return p.at + rotate(p.turn, v)}
compose :: #force_inline proc "contextless" (p, q: Place) -> Place {return {to_world(p, q.at), p.turn * q.turn}}
// q as seen from p.
relative :: #force_inline proc "contextless" (p, q: Place) -> Place {
	return {unrotate(p.turn, q.at - p.at), conj(p.turn) * q.turn}
}

fine :: proc "contextless" (values: ..f32) -> bool {
	for v in values do if !(abs(v) <= LIMIT) do return false
	return true
}
fine_v :: proc "contextless" (v: V3) -> bool {return fine(v.x, v.y, v.z)}

fine_place :: proc "contextless" (p: Place) -> (Place, bool) {
	q := p.turn
	l := q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w
	if !fine_v(p.at) || !(abs(l - 1) < 1e-2) do return p, false
	s := 1 / math.sqrt(l)
	return {p.at, quaternion(x = q.x * s, y = q.y * s, z = q.z * s, w = q.w * s)}, true
}

// A symmetric matrix by columns.
M3 :: [3]V3
times :: #force_inline proc "contextless" (m: M3, v: V3) -> V3 {return m[0] * v.x + m[1] * v.y + m[2] * v.z}

inverse :: proc "contextless" (m: M3) -> M3 {
	a, b, c := cross(m[1], m[2]), cross(m[2], m[0]), cross(m[0], m[1])
	s := 1 / dot(m[0], a)
	return {a * s, b * s, c * s}   // rows of the inverse, and columns too, since it is symmetric
}

// The matrix of a turned body: R m R^T.
turned :: proc "contextless" (m: M3, q: Turn) -> (out: M3) {
	for axis in 0 ..< 3 {
		e: V3
		e[axis] = 1
		out[axis] = rotate(q, times(m, unrotate(q, e)))
	}
	return
}

// Heap sort. core:slice has a faster one, but compiles thousands of lines anew for each type.
sort_by :: proc(list: []$T, s: ^State, before: proc(s: ^State, a, b: ^T) -> bool) {
	sink :: proc(list: []T, from: int, s: ^State, before: proc(s: ^State, a, b: ^T) -> bool) {
		at := from
		for {
			child := 2 * at + 1
			if child >= len(list) do return
			if child + 1 < len(list) && before(s, &list[child], &list[child + 1]) do child += 1
			if !before(s, &list[at], &list[child]) do return
			list[at], list[child] = list[child], list[at]
			at = child
		}
	}
	for i := len(list) / 2 - 1; i >= 0; i -= 1 do sink(list, i, s, before)
	for n := len(list) - 1; n > 0; n -= 1 {
		list[0], list[n] = list[n], list[0]
		sink(list[:n], 0, s, before)
	}
}
