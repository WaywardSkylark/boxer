// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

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

sun_pose :: proc(a:^Sun,p:Pose) {
	if a.mode!=2 || len(a.casters)>=SUN_POSES do return
	dist:=p.origin-a.centre
	if world.dot(dist,dist)<a.width*a.width do append(&a.casters,p)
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
		if a.covered {pose.light.ambient.x= -1} else {sun_pose(a,pose)}
		if e.renderfx&api.RF_THIRD_PERSON==0 && len(store.poses)<MAX_COPIES+SUN_PARTS do append(&store.poses,pose)
	}
	caster_group(s,d,first)
	if n:=len(store.poses)-start;n>0 {
		for part in store.parts[d.first:d.first+d.count] {
			append(&store.draws,Copy_Draw{part,u32(start),u32(n),len(s.spans)-1})
		}
	}
}
