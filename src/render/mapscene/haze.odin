// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strconv"
import "core:strings"

Atmosphere :: struct {
	enabled: bool,
	dusk: f32,
}

// Only an explicit worldspawn setting opts into the valley lighting model.
atmosphere :: proc(text: string) -> Atmosphere {
	src := text
	if token(&src).kind != .Open do return {}
	for {
		key := token(&src)
		if key.kind != .Word do return {}
		value := token(&src)
		if value.kind != .Word do return {}
		if strings.equal_fold(key.text, "boxerDusk") {
			t, ok := strconv.parse_f32(value.text)
			if ok && t >= 0 && t <= 1 do return {true, t}
			return {}
		}
	}
}

// Distances in map units. A zero limit leaves the original shaders in use.
Mist :: struct {
	clear, limit, height, strength: f32,
}

mist_settings :: proc(text:string) -> Mist {
	src:=text
	if token(&src).kind!=.Open do return {}
	for {
		key:=token(&src)
		if key.kind!=.Word do return {}
		value:=token(&src)
		if value.kind!=.Word do return {}
		if !strings.equal_fold(key.text,"boxerMist") do continue
		p,ok:=point_key(value.text)
		if !ok || p.x<0 || p.y<=p.x || p.z<1 do return {}
		return {p.x,p.y,p.z,1}
	}
}

// Keep one of these per independently moving camera. Call once per picture
// before submitting that view. A new camera starts at its requested strength.
Mist_Fade :: struct {
	start, target, elapsed: f32,
	ready: bool,
}

@(private)
mist_at :: proc(f:^Mist_Fade) -> f32 {
	t:=f.elapsed
	return f.start+(f.target-f.start)*t*t*(3-2*t)
}

set_mist :: proc(s:^Scene,f:^Mist_Fade,strength,seconds:f32) {
	if s.mist.limit==0 do return
	target:=clamp(strength,0,1)
	if !f.ready {
		f^={target,target,1,true}
	} else if f.target!=target {
		f.start=mist_at(f)
		f.target=target
		f.elapsed=0
	}
	f.elapsed=min(1,f.elapsed+3*max(seconds,0))
	s.mist.strength=mist_at(f)
}

// Some maps paint the sky onto an ordinary mesh. Match the named texture
// once at load time. Keep its normal geometry, UVs and depth test.
mist_dome :: proc(text:string,sources:[]Source) -> int {
	src:=text
	if token(&src).kind!=.Open do return -1
	for {
		key:=token(&src)
		if key.kind!=.Word do return -1
		value:=token(&src)
		if value.kind!=.Word do return -1
		if !strings.equal_fold(key.text,"boxerDome") do continue
		for pic,i in sources {
			if strings.equal_fold(pic.name,value.text) do return i
		}
		return -1
	}
}
