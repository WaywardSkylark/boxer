// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "../../src/lib/models/md3"

// The player from outside, in boxes: legs, body and head as three models, each on a tag of the one before, looking along
// x. The origin of the legs is 24 above the ground. The clips lie where src/own/figure.odin plays them.
FRAMES :: 139
SHIN :: f32(12)

Box :: struct {
	lo, hi: [3]f32,
	colour: int, // in COLOURS
	joints: []Joint, // from the box outwards
}
Joint :: struct {
	at:    [3]f32,
	angle: f32, // about y, in radians: positive swings what hangs below forward
}
COLOURS := [?]Color{{52, 62, 92}, {34, 40, 60}, {214, 96, 52}, {190, 80, 44}, {226, 186, 150}, {36, 40, 52}}

// The hip's and the knee's angle of one leg in a frame of the clips.
leg :: proc(frame: int, left: bool) -> (hip, knee: f32) {
	clips := [?]struct {first, count: int, swing, bend, crouch: f32}{
		{45, 10, 20, 25, 50}, {55, 10, 26, 35, 0}, {65, 6, 42, 70, 0}, {71, 6, -34, 50, 0}, {77, 10, 22, 25, 8},
		{87, 6, 30, 45, 0}, {98, 6, -24, 45, 0}, {129, 10, 0, 0, 50},
	}
	for c in clips do if frame >= c.first && frame < c.first + c.count {
		turn := math.TAU * f32(frame - c.first) / f32(c.count) + (0 if left else math.PI)
		// A jump is one pose, not a cycle.
		if c.first == 87 || c.first == 98 do turn = math.PI / 2 if left else -math.PI / 2
		s, co := math.sincos(turn)
		hip = c.crouch + c.swing * s
		knee = 2 * c.crouch + c.bend * max(0, co if c.count > 6 || c.first < 87 else 1)
		if c.crouch > 0 do knee = c.crouch + hip
	}
	return math.to_radians(hip), math.to_radians(knee)
}

// How high the hips are: the lower foot stands on the ground, except in a jump.
hips :: proc(frame: int) -> (z: f32) {
	for left in ([2]bool{false, true}) {
		hip, knee := leg(frame, left)
		z = max(z, SHIN * math.cos(hip) + SHIN * math.cos(hip - knee))
	}
	return z - 2 * SHIN
}

model :: proc(base, name: string, tag: string, tag_at: proc(frame: int) -> [3]f32, boxes: proc(frame: int) -> []Box) {
	points: [dynamic]md3.Point
	uv: [dynamic]md3.UV
	indices: [dynamic]i32
	frames := make([]md3.Frame, FRAMES)
	tags := make([]md3.Tag, FRAMES if tag != "" else 0)
	for &f, frame in frames {
		f.bounds = {1e9, -1e9}
		for b in boxes(frame) {
			half, middle := (b.hi - b.lo) / 2, (b.hi + b.lo) / 2
			for axis in 0 ..< 3 do for side in ([2]f32{-1, 1}) {
				u, v := (axis + 1) % 3, (axis + 2) % 3
				n: [3]f32
				n[axis] = side
				first := i32(len(uv))
				corners := [4][2]f32{{-1, -1}, {-1, 1}, {1, 1}, {1, -1}} // clockwise from outside for side 1
				normal := n
				for j in b.joints do normal = swing(normal, j.angle)
				for corner in corners {
					at := middle
					at[axis] += side * half[axis]
					at[u] += corner[0] * side * half[u]
					at[v] += corner[1] * half[v]
					for j in b.joints do at = j.at + swing(at - j.at, j.angle)
					p, why := md3.pack_point(at, normal)
					if why != "" do fail("figure:", why)
					append(&points, p)
					for k in 0 ..< 3 do f.bounds[0][k], f.bounds[1][k] = min(f.bounds[0][k], at[k]), max(f.bounds[1][k], at[k])
					f.radius = max(f.radius, math.sqrt(at.x * at.x + at.y * at.y + at.z * at.z))
					if frame == 0 do append(&uv, md3.UV{(f32(b.colour) * 8 + 4) / 64, 0.5})
				}
				if frame == 0 do append(&indices, first, first + 1, first + 2, first, first + 2, first + 3)
			}
		}
		if tag != "" {
			copy(tags[frame].name[:], tag)
			tags[frame].pose = {tag_at(frame), {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}}
		}
	}
	shader: md3.Shader
	copy(shader.name[:], "models/players/figure/figure")
	m := md3.Model {
		frames    = frames,
		tags      = tags,
		tag_count = 1 if tag != "" else 0,
		surfaces  = {{name = "figure", shaders = {shader}, points = points[:], uv = uv[:], indices = indices[:]}},
	}
	bytes, why := md3.write(&m)
	if why != "" do fail("figure:", why)
	write(base, fmt.tprintf("models/players/figure/%s.md3", name), bytes)
}

swing :: proc(v: [3]f32, angle: f32) -> [3]f32 {
	s, c := math.sincos(angle)
	return {v.x * c - v.z * s, v.y, v.x * s + v.z * c}
}

figure :: proc(base: string) {
	context.allocator = context.temp_allocator
	colours := picture(64, 64)
	for c, k in COLOURS do for x in k * 8 ..< (k + 1) * 8 do for y in 0 ..< 64 do put(colours, x, y, c / 255)
	save(base, "models/players/figure/figure.tga", colours, false)

	model(base, "lower", "tag_torso", proc(frame: int) -> [3]f32 {return {0, 0, hips(frame)}}, proc(frame: int) -> []Box {
		boxes := make([dynamic]Box)
		z := hips(frame)
		for left in ([2]bool{false, true}) {
			hip, knee := leg(frame, left)
			y: f32 = 5 if left else -5
			at_hip, at_knee := Joint{{0, 0, z}, hip}, Joint{{0, 0, z - SHIN}, -knee}
			append(&boxes,
				Box{{-4, y - 4, z - SHIN}, {4, y + 4, z}, 0, clone({at_hip})},
				Box{{-3.5, y - 3.5, z - 2 * SHIN + 3}, {3.5, y + 3.5, z - SHIN}, 0, clone({at_knee, at_hip})},
				Box{{-4, y - 4, z - 2 * SHIN}, {8, y + 4, z - 2 * SHIN + 3}, 1, clone({at_knee, at_hip})})
		}
		return boxes[:]
	})
	model(base, "upper", "tag_head", proc(frame: int) -> [3]f32 {return {0, 0, 20}}, proc(frame: int) -> []Box {
		boxes := make([dynamic]Box)
		append(&boxes, Box{{-6, -10, 0}, {6, 10, 20}, 2, nil})
		sway := math.sin(math.TAU * f32(frame - 107) / 20)
		for side in ([2]f32{-1, 1}) {
			y := 12.5 * side
			shoulder := Joint{{0, 0, 18}, math.to_radians(8 + 4 * sway * side)}
			append(&boxes,
				Box{{-3, y - 2.5, 9}, {3, y + 2.5, 20}, 3, clone({shoulder})},
				Box{{-2.5, y - 2.2, -1}, {2.5, y + 2.2, 9}, 4, clone({Joint{{0, 0, 9}, math.to_radians(f32(35))}, shoulder})})
		}
		return boxes[:]
	})
	model(base, "head", "", nil, proc(frame: int) -> []Box {
		boxes := make([]Box, 2)
		boxes[0] = {{-5, -5, 0}, {5, 5, 11}, 4, nil}
		boxes[1] = {{4, -5, 5}, {7, 5, 9}, 5, nil} // goggles: this side is the front
		return boxes
	})
}

clone :: proc(joints: []Joint) -> []Joint {
	copied := make([]Joint, len(joints))
	copy(copied, joints)
	return copied
}
