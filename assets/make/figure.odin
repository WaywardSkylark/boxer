// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "../../src/lib/models/md3"

// The player from outside: seven boxes, as high as the walk's own box and looking along x. The origin is between the feet.
figure :: proc(base: string) {
	Part :: struct {lo, hi: [3]f32, rgb: Color}
	PARTS := [?]Part {
		{{-5, 1, 0}, {5, 9, 24}, {52, 62, 92}},               // legs
		{{-5, -9, 0}, {5, -1, 24}, {52, 62, 92}},
		{{-6, -10, 24}, {6, 10, 44}, {214, 96, 52}},          // body
		{{-4, 10, 24}, {4, 14, 43}, {190, 80, 44}},           // arms
		{{-4, -14, 24}, {4, -10, 43}, {190, 80, 44}},
		{{-5, -5, 44}, {5, 5, 56}, {226, 186, 150}},          // head
		{{4, -5, 49}, {7, 5, 53}, {36, 40, 52}},              // goggles: this side is the front
	}
	// One pixel's worth of texture for each part.
	SIZE :: 64
	colours := picture(SIZE, SIZE)
	points: [dynamic]md3.Point
	uv: [dynamic]md3.UV
	indices: [dynamic]i32
	for part, k in PARTS {
		for x in k * 8 ..< (k + 1) * 8 do for y in 0 ..< SIZE do put(colours, x, y, part.rgb / 255)
		half, middle := (part.hi - part.lo) / 2, (part.hi + part.lo) / 2
		for axis in 0 ..< 3 do for side in ([2]f32{-1, 1}) {
			u, v := (axis + 1) % 3, (axis + 2) % 3
			n: [3]f32
			n[axis] = side
			first := i32(len(points))
			for corner in ([4][2]f32{{-1, -1}, {-1, 1}, {1, 1}, {1, -1}}) {        // clockwise from outside for side 1
				at := middle
				at[axis] += side * half[axis]
				at[u] += corner[0] * side * half[u]
				at[v] += corner[1] * half[v]
				p, why := md3.pack_point(at, n)
				if why != "" do fail("figure:", why)
				append(&points, p)
				append(&uv, md3.UV{(f32(k) * 8 + 4) / SIZE, 0.5})
			}
			append(&indices, first, first + 1, first + 2, first, first + 2, first + 3)
		}
	}
	save(base, "models/player.tga", colours, false)
	shader: md3.Shader
	copy(shader.name[:], "models/player")
	model := md3.Model {
		frames   = {{bounds = {{-6, -14, 0}, {7, 14, 56}}, radius = 58}},
		surfaces = {{name = "figure", shaders = {shader}, points = points[:], uv = uv[:], indices = indices[:]}},
	}
	bytes, why := md3.write(&model)
	if why != "" do fail("figure:", why)
	write(base, "models/player.md3", bytes)
}
