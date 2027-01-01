// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:math"
import "core:strconv"
import la "core:math/linalg"
import world "../../world"

View :: struct { eye: Vec, pitch, yaw: f32 }
Camera :: struct {
	mist_strength: f32,
	eye, forward, right, up: Vec,
	mirror:bool,
	all:bool, // nothing is left out for lying outside the view
	planes: [5]Vec,
	transform, sky: la.Matrix4f32,
}

// Quake uses +X forward, +Z up, positive pitch down and a 90 degree
// horizontal field of view. Vulkan's depth range is zero to one.
camera :: proc(v: View, aspect: f32) -> Camera {
	p,y := v.pitch*(math.PI/180), v.yaw*(math.PI/180)
	cp,sp,cy,sy := math.cos(p),math.sin(p),math.cos(y),math.sin(y)
	f := Vec{cp*cy,cp*sy,-sp}
	r := Vec{sy,-cy,0}
	u := Vec{sp*cy,sp*sy,cp}
	c := Camera{eye=v.eye,forward=f,right=r,up=u,planes={f+r,f-r,f+u*aspect,f-u*aspect,f}}
	near,far := f32(4),f32(262144)
	z := far/(far-near)
	c.sky = {
		r.x,r.y,r.z,0,
		-u.x*aspect,-u.y*aspect,-u.z*aspect,0,
		f.x*z,f.y*z,f.z*z,-near*z,
		f.x,f.y,f.z,0,
	}
	c.transform = c.sky * la.matrix4_translate_f32(-v.eye)
	return c
}

in_view :: proc(c: ^Camera, bounds: world.Bounds) -> bool {
	if c.all {return true}
	for n,i in c.planes {
		v: Vec
		for a,k in n do v[k] = bounds[a>0 ? 1 : 0][k]
		if world.dot(v-c.eye,n) < (i==4 ? 4 : 0) { return false }
	}
	return true
}

// R_PointInLeaf uses the back child on an exact split, unlike CM_PointLeafnum.
leaf_at :: proc(w: ^world.World, eye: Vec) -> int {
	n: i32
	for n >= 0 {
		node := &w.nodes[n]
		p := w.planes[node.plane]
		n = node.children[world.dot(p.normal,eye) > p.dist ? 0 : 1]
	}
	return -1-int(n)
}

triple :: proc(value: string) -> (v: Vec) {
	s := value
	for &f in v do f,_ = strconv.parse_f32(token(&s).text)
	return
}

// Match the game's first intermission camera and its optional look target.
// A map without one uses the first start at standing eye height.
spawn :: proc(entities: string) -> View {
	view: View
	wanted: string
	for pass in 0..<2 {
		src := entities
		have_start := false
		for token(&src).kind == .Open {
			class, name, target: string
			point: View
			for {
				key := token(&src)
				if key.kind != .Word { break }
				field := token(&src)
				if field.kind != .Word { break }
				value := field.text
				switch key.text {
				case "classname": class = value
				case "origin": point.eye = triple(value)
				case "angle": point.yaw,_ = strconv.parse_f32(value)
				case "angles":
					angles := triple(value)
					point.pitch, point.yaw = angles.x,angles.y
				case "target": target = value
				case "targetname": name = value
				}
			}
			if pass == 1 {
				if name == wanted {
					v := point.eye-view.eye
					view.yaw = math.atan2(v.y,v.x)*(180/math.PI)
					view.pitch = -math.atan2(v.z,math.sqrt(v.x*v.x+v.y*v.y))*(180/math.PI)
					return view
				}
				continue
			}
			if class == "info_player_intermission" {
				view, wanted = point,target
				break
			}
			if !have_start && (class == "info_player_deathmatch" || class == "info_player_start") {
				view = point
				view.eye.z += 26
				have_start = true
			}
		}
		if wanted == "" { break }
	}
	return view
}
