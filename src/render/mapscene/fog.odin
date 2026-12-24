// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_bsp.c, tr_image.c and tr_shade_calc.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import world "../../world"
import sh "../script"

FOG :: -3
Fog :: struct {
	color:[4]byte,
	scale:f32,
	normal:Vec,
	dist:f32,
}

read_fogs :: proc(s:^Scene) {
	w:=s.w
	s.fogs=make([]Fog,len(w.fogs))
	for &f,i in w.fogs {
		out:=&s.fogs[i]
		p:sh.Shader
		if body,ok:=sh.lookup(&s.library,world.name(f.name[:]));ok do _=sh.parse(body,&p)
		out.color={channel(p.fog.x),channel(p.fog.y),channel(p.fog.z),255}
		out.scale=1/(8*max(f32(1),p.depth))
		if f.visible>=0 {
			plane:=w.planes[w.brushes[f.brush].sides[f.visible].plane]
			out.normal,out.dist= -plane.normal,-plane.dist
		}
	}
}

fog_uv :: proc(f:^Fog,c:^Camera,pos:Vec) -> UV {
	d:=world.dot(pos-c.eye,c.forward)*f.scale+1.0/512
	eye:=world.dot(c.eye,f.normal)-f.dist
	v:=world.dot(pos,f.normal)-f.dist
	t:f32=1.0/32
	if eye<0 {
		if v>=1 do t+=30.0/32*v/(v-eye)
	} else if v>=0 {
		t=31.0/32
	}
	return {d,t}
}

fog_factor :: proc(uv:UV) -> f32 {
	d:=clamp(8*(uv.x-1.0/512)*clamp((uv.y-1.0/32)*(32.0/30),0,1),0,1)
	return math.sqrt(f32(int(d*255))/255)
}

fog_pixels :: proc() -> []byte {
	buf:=make([]byte,256*32*4)
	for i in 0..<256*32 {
		a:=channel(fog_factor({(f32(i%256)+0.5)/256,(f32(i/256)+0.5)/32}))
		buf[4*i],buf[4*i+1],buf[4*i+2],buf[4*i+3]=255,255,255,a
	}
	return buf
}

adjust_fog :: proc(color:^[4]byte,mode:sh.Fog_Adjust,factor:f32) {
	for &x,i in color^ {
		if (i<3 && mode==.Alpha) || (i==3 && mode==.RGB) {continue}
		x=byte(f32(x)*(1-factor))
	}
}
