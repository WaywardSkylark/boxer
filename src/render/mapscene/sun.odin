// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:math"
import la "core:math/linalg"
import "../api"
import "../../world"

// The owner supplies world-space lighting for its main view. Copy the
// casters before camera culling, so an off-screen part still casts.
SUN_POSES :: 2048
SUN_PARTS :: 1023 // capacity of Game.entities
Sun :: struct {
	pulses:[2]Pulse,
	pulse_count:int,
	covered:bool,
	count:int,
	feet:[12][3][4]f32,
	enabled:bool,
	mode:int,
	centre,direction,warmth,sky,ground,shade:Vec,
	width:f32,
	part:api.Handle,
	moving:map[api.Handle]bool,
	casters:[dynamic]Pose,
	draws:[dynamic]Copy_Draw,
}

prepare_sun :: proc(s:^Scene) {
	a:=&s.daylight
	if a.enabled do return
	a.enabled=true
	a.casters=make([dynamic]Pose,0,SUN_POSES)
	a.draws=make([dynamic]Copy_Draw,0,2*len(s.copies.parts))
	reserve(&s.copies.poses,MAX_COPIES+SUN_PARTS)
	reserve(&s.copies.draws,2*len(s.copies.parts))
}

// Two across and one towards the sun.
sun_axes :: proc(a:^Sun)->[3]Vec {
	z:=la.normalize(a.direction)
	up:=Vec{0,0,1}
	if abs(z.z)>0.99 do up={0,1,0}
	x:=la.normalize(la.cross(up,z))
	return {x,la.cross(z,x),z}
}

// Whether a ball reaches into the box that the sun's picture covers: half the width to each side, all of it up and down.
// What the eye can't see may still throw its shadow into view, so only this counts for a caster.
in_sun :: proc(a:^Sun,axes:^[3]Vec,centre:Vec,radius:f32)->bool {
	// The picture is moved by up to half a dot against the centre.
	most:=radius+a.width/256
	for axis,i in axes do if abs(world.dot(axis,centre-a.centre))>(i==2 ? a.width : a.width/2)+most do return false
	return true
}

sun_pose :: proc(s:^Scene,axes:^[3]Vec,p:Pose,radius:f32) {
	a:=&s.daylight
	if a.mode!=2 do return
	s.tally[.Casters].tested+=1
	if !s.settings.no_cull && !in_sun(a,axes,p.origin,radius) || len(a.casters)>=SUN_POSES do return
	s.tally[.Casters].drawn+=1
	append(&a.casters,p)
}

caster_group :: proc(s:^Scene,d:Detail,start:int) {
	n:=len(s.daylight.casters)-start
	if n==0 do return
	for part in s.copies.parts[d.first:d.first+d.count] {
		append(&s.daylight.draws,Copy_Draw{part,u32(start),u32(n),0})
	}
}

scaled_parts :: proc(g:^Game) {
	s:=&g.scene
	a:=&s.daylight
	store:=&s.copies
	if a.mode==0 || a.part==0 do return
	d:=store.models[a.part].details[0]
	start,first:=len(store.poses),len(a.casters)
	axes:=sun_axes(a)
	radius:=reach_of(&g.models[a.part-1].levels)
	for &e in g.entities {
		if e.kind!=.Model || e.model!=a.part {continue}
		pose:=Pose{origin=e.origin,axis=e.axis}
		// The ordinary light channels are free in the sun pass.
		// Negative ambient Y selects a solid colour in place of the skin.
		if e.custom_shader!=0 && e.shader_rgba[3]!=0 {
			pose.light.ambient.y= -1
			for &v,i in pose.light.directed do v=f32(e.shader_rgba[i])/255
		}
		// The covered cab gets fill only. Keep the other movers in sunlight.
		if a.covered {pose.light.ambient.x= -1} else {
			grown:f32
			for axis in e.axis do grown=max(grown,world.dot(axis,axis))
			sun_pose(s,&axes,pose,radius*math.sqrt(grown))
		}
		if e.renderfx&api.RF_THIRD_PERSON==0 && len(store.poses)<MAX_COPIES+SUN_PARTS do append(&store.poses,pose)
	}
	caster_group(s,d,first)
	if n:=len(store.poses)-start;n>0 {
		for part in store.parts[d.first:d.first+d.count] {
			append(&store.draws,Copy_Draw{part,u32(start),u32(n),len(s.spans)-1})
		}
	}
}
