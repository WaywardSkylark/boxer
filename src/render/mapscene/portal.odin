// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_main.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import world "../../world"
import "../api"

Portal :: struct {
	camera:Camera,
	pvs:Vec,
}

prepare_portals :: proc(g:^Game) {
	s:=&g.scene
	if s.w==nil {return}
	for &group in s.groups {
		if group.program.sort==1 {g.portals=true;break}
	}
	if !g.portals {return}
	s.max_vertices*=2
	s.max_indices*=2
	update_mirrors(g)
}

update_mirrors :: proc(g:^Game) {
	s:=&g.scene
	for g.reversed<len(s.modes) && g.reversed<len(g.reverse) {
		i:=g.reversed
		g.reversed+=1
		m:=s.modes[i]
		flipped:=m
		if m.cull==.Front {flipped.cull=.Back} else if m.cull==.Back {flipped.cull=.Front}
		g.reverse[i]=mode(s,flipped)
	}
}

through :: proc(frame:api.Axes,target:api.Axes,v:Vec) -> Vec {
	p:=local(frame,v)
	return target[0]*p.x+target[1]*p.y+target[2]*p.z
}

portal_view :: proc(r:^api.Refdef,e:^api.Entity,n:Vec,dist:f32,near:=f32(4),reverse:=false) -> Portal {
	side:=perpendicular(n)
	src:=api.Axes{n,side,cross(n,side)}
	mirror:=e.origin==e.old_origin
	from:=e.origin-n*(world.dot(n,e.origin)-dist)
	to:=e.old_origin
	dst:=api.Axes{-e.axis[0],-e.axis[1],e.axis[2]}
	if mirror {
		from=n*dist
		to=from
		dst={-n,src[1],src[2]}
	} else {
		angle:=f32(e.skin_num)
		if e.old_frame!=0 {
			if e.frame!=0 {angle=f32(r.time)*0.001*f32(e.frame)}
			else {angle+=math.sin(f32(r.time)*0.003)*4}
		}
		if angle!=0 {
			angle*=math.PI/180
			dst[1]=dst[1]*math.cos(angle)+cross(dst[0],dst[1])*math.sin(angle)
			dst[2]=cross(dst[0],dst[1])
		}
	}
	view:=r^
	view.view_origin=to+through(src,dst,r.view_origin-from)
	for &a in view.view_axis do a=through(src,dst,a)
	c:=view_camera(&view,near,reverse)
	c.mirror=mirror
	// Use the exit plane as the near plane. Scale its clip Z to keep
	// the most distant frustum corner inside Vulkan's [0,w] depth range.
	clip:= -dst[0]
	scale:=world.dot(c.forward,clip)+abs(world.dot(c.right,clip))*math.tan(r.fov_x*(math.PI/360))+
	       abs(world.dot(c.up,clip))*math.tan(r.fov_y*(math.PI/360))
	if scale>0 {
		for x,i in clip do c.transform[2,i]=x/scale
		c.transform[2,3]= -world.dot(to,clip)/scale
		if reverse do for i in 0..<4 do c.transform[2,i]=c.transform[3,i]-c.transform[2,i]
	}
	return {c,e.old_origin}
}

find_portal :: proc(g:^Game,c:^Camera,r:^api.Refdef) -> (Portal,bool) {
	s:=&g.scene
	s.area_mask=r.area_mask
	mark(s,c)
	for id in s.order {
		p:=&s.groups[id].program
		if p.sort!=1 {continue}
		for i:=s.heads[id];i>=0;i=s.faces[i].next {
			f:=&s.faces[i]
			surf:=&s.w.surfaces[i]
			verts:=s.vertices[f.start:f.start+f.count]
			if len(verts)<3 {continue}
			n:=surf.axes[2]
			if surf.kind==3 && surf.indices>=3 {
				tri:=s.w.indices[surf.first_index:surf.first_index+3]
				a:=verts[tri[0]].pos
				n=unit(cross(verts[tri[2]].pos-a,verts[tri[1]].pos-a))
			}
			d:=world.dot(n,verts[0].pos)
			if world.dot(n,c.eye)<=d {continue}
			shortest:=f32(1e30)
			mask:=31
			for &v in verts {
				delta:=v.pos-c.eye
				shortest=min(shortest,world.dot(delta,delta))
				for plane,k in c.planes {
					if world.dot(plane,delta)>0 do mask&~=1<<uint(k)
				}
			}
			if mask!=0 {continue}
			for &e in g.entities {
				if e.kind!=.Portal_Surface || abs(world.dot(e.origin,n)-d)>64 {continue}
				if e.origin!=e.old_origin && shortest>p.portal_range*p.portal_range {continue}
				return portal_view(r,&e,n,d,s.settings.near,s.reverse_depth),true
			}
		}
	}
	return {},false
}
