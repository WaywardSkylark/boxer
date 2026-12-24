// SPDX-License-Identifier: GPL-2.0-or-later
package main

import la "core:math/linalg"
import render "../../src/render"
import fs "../../src/files"
import engine "../../src/core"

// Standalone test art, also used when there is no game installation.
tile :: proc(style: int) -> render.Pixels {
	p := render.Pixels{256, 256, make([]byte, 256*256*4)}
	for y in 0..<256 {
		for x in 0..<256 {
			c := [4]byte{22, 33, 58, 255}
			switch style {
			case 0:
				u, v := abs(x-128), abs(y-128)
				if (x/16+y/16)%2 == 0 { c = {28, 50, 82, 255} }
				if u+v < 103 { c = {239, 94, 52, 255} }
				if u+v < 79 { c = {39, 37, 75, 255} }
				if u+v < 54 { c = {255, 183, 68, 255} }
				if u+v < 26 { c = {255, 246, 189, 255} }
				if max(u,v) > 115 || (u > 91 && v > 91) { c = {248, 155, 65, 255} }
			case 1:
				c = {byte(60+y/2), byte(28+y/4), 106, 255}
				if (x-144)*(x-144)+(y-116)*(y-116) < 68*68 && (y < 113 || y%11 > 2) {
					c = {255, byte(247-y/2), 96, 255}
				}
				if y > 137 + abs(x-59)/2 || y > 125 + abs(x-216)/2 { c = {35, 30, 75, 255} }
				if y > 181 + abs(x-120)/3 { c = {14, 21, 50, 255} }
			case 2:
				c = {18, byte(113+y/3), 175, 255}
				if (x-77)*(x-77)+(y-74)*(y-74) < 35*35 { c = {238, 252, 218, 255} }
				if y > 58+abs(155-x) {
					c = {39, 66, 113, 255}
					if x > 155 { c = {54, 107, 149, 255} }
					if y < 95 + (x/15%2)*12 { c = {185, 244, 232, 255} }
				}
				if y > 119+abs(x-50)/2 { c = {18, 45, 77, 255} }
				if y > 199 { c = {21, byte(131+(y%13)*3), 156, 255} }
			}
			if style != 0 && (x < 5 || x > 250 || y < 5 || y > 250) { c = {236, 230, 191, 255} }
			copy(p.rgba[(256*y+x)*4:], c[:])
		}
	}
	return p
}

prepare :: proc(e: ^engine.Engine, root: string, pics: ^[4]render.Pixels) -> engine.Kind {
	pics[0] = tile(0)
	pics[3] = render.grid()
	if root == "" {
		pics[1], pics[2] = tile(1), tile(2)
		return .None
	}
	files: fs.System
	fs.init(&files, &e.errors, "")
	defer fs.destroy(&files)
	fs.add_game(&files, root, "baseq3") or_return
	for name, i in ([2]string{"menu/art/menuback", "gfx/2d/bigchars"}) {
		found: bool
		pics[i+1], found = render.load_picture(&files, name) or_return
	}
	return .None
}

scene :: proc(w, h: u32, angle: f32) -> [4]render.Draw {
	// Right-handed camera, Vulkan depth 0..1 and downward framebuffer Y.
	aspect := f32(w)/f32(h)
	focal: f32 = 2.3
	near, far := f32(0.1), f32(80)
	projection := la.Matrix4f32{
		focal/aspect, 0, 0, 0,
		0, -focal, 0, 0,
		0, 0, far/(near-far), far*near/(near-far),
		0, 0, -1, 0,
	}
	camera := la.matrix4_look_at_f32({0, 0, max(6.9, 11.5/aspect)}, {0,0,0}, {0,1,0})
	vp := projection * camera
	rotation := la.matrix4_rotate_f32(0.42, {1,0,0}) * la.matrix4_rotate_f32(angle, {0,1,0})
	draws: [4]render.Draw
	draws[0] = {0, true, vp * la.matrix4_translate_f32({0,0.65,0}) * rotation}
	for i in 1..=3 {
		x := 1.85*f32(i-2)
		draws[i] = {i, false, vp * la.matrix4_translate_f32({x,-1.72,-0.1}) *
		            la.matrix4_rotate_f32(-0.075*x, {0,1,0}) * la.matrix4_scale_f32({0.79,0.79,1})}
	}
	return draws
}
