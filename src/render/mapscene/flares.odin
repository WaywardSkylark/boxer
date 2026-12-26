// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_flares.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import engine "../../core"
import world "../../world"
import "../api"
import sh "../script"

FLARE_FACE :: -2
Flare :: struct {
	visible,portal:bool,
	change:i32,
	frame:u64,
	surface,view:int,
}

// A portal and the main view can disagree about a surface's visibility.
// Retain fades for consecutive frames only. The pool bounds CPU work
// independently of the number of surfaces in the BSP.
flare_for :: proc(g:^Game,surface:int,portal:bool,time:i32) -> ^Flare {
	free_slot:^Flare
	for &f in g.fade {
		if f.frame==0 || f.frame+1<g.frame {
			if free_slot==nil do free_slot=&f
		} else if f.surface==surface && f.view==g.view_number && f.portal==portal {
			f.frame=g.frame
			return &f
		}
	}
	if free_slot!=nil do free_slot^={change=time-2000,frame=g.frame,surface=surface,view=g.view_number,portal=portal}
	return free_slot
}

prepare_flares :: proc(g:^Game) -> (kind:engine.Kind) {
	if !g.flares {return .None}
	g.flare_shader=register_material(g,"flareShader",-1,true) or_return
	if m:=material(g,g.flare_shader);m!=nil {
		p:=&m.group.program
		for &stage in p.stages[:p.count] do stage.state|=sh.DEPTH_OFF
		register(&g.scene,p,&m.group,false)
	}
	g.fade=make([]Flare,256)
	return .None
}

// Test the submitted depth-writing triangles without a framebuffer readback.
occluded :: proc(s:^Scene,first:int,eye,ray:Vec,limit:f32) -> bool {
	for batch in s.batches[first:] {
		if batch.sky || s.modes[batch.mode].state&sh.DEPTH_WRITE==0 {continue}
		v:=s.output[batch.base:]
		idx:=s.indices[batch.first:batch.first+batch.count]
		for i:=0;i+2<len(idx);i+=3 {
			a:=v[idx[i]].pos
			u,w:=v[idx[i+1]].pos-a,v[idx[i+2]].pos-a
			h:=cross(ray,w)
			det:=world.dot(u,h)
			if abs(det)<0.00001 {continue}
			p:=eye-a
			x:=world.dot(p,h)/det
			if x<0 || x>1 {continue}
			q:=cross(p,u)
			y:=world.dot(ray,q)/det
			if y<0 || x+y>1 {continue}
			d:=world.dot(w,q)/det
			if d>0 && d<limit {return true}
		}
	}
	return false
}

draw_flares :: proc(g:^Game,c:^Camera,r:^api.Refdef,first:int,portal:bool) {
	m:=material(g,g.flare_shader)
	if m==nil {return}
	s:=&g.scene
	for i:=s.flare_head;i>=0;i=s.faces[i].next {
		v:=&s.w.surfaces[i]
		pos,rgb:=v.origin,v.axes[0]
		if v.axes[2]!=(Vec{}) do rgb*=max(f32(0),world.dot(unit(c.eye-pos),v.axes[2]))
		if rgb==(Vec{}) {continue}
		delta:=pos-c.eye
		dist:=world.dot(delta,c.forward)
		if dist<4 || !in_view(c,{pos,pos}) {continue}
		f:=flare_for(g,i,portal,r.time)
		if f==nil {continue}
		vis:=!occluded(s,first,c.eye,delta,1-24/dist)
		if f.visible!=vis {f.change=r.time-1;f.visible=vis}
		fade:=clamp(f32(r.time-f.change)*(s.settings.flare_fade/1000),0,1)
		if !vis do fade=1-fade
		if fade<=0 {continue}
		size:=f32(r.width)*(s.settings.flare_size/640+8/dist)
		factor:=dist+size*math.sqrt(f32(150))
		rgb*=fade*150*size*size/(factor*factor)
		color:=[4]byte{channel(rgb.x),channel(rgb.y),channel(rgb.z),255}
		clear(&s.scratch)
		start:=len(s.indices)
		x:=size*2*dist*math.tan(r.fov_x*(math.PI/360))/f32(r.width)
		y:=size*2*dist*math.tan(r.fov_y*(math.PI/360))/f32(r.height)
		stamp(s,pos,c.right*x,c.up*y,-c.forward,color)
		submit(g,c,m,nil,start)
	}
}
