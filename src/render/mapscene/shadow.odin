// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shadows.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import world "../../world"
import "../api"
import sh "../script"

STENCIL_ADD :: 0x100000
STENCIL_SUB :: 0x200000
STENCIL_SHADE :: 0x400000

// Mode 1 is a mark submitted by the client game through add_polys.
shadow_modes :: proc(g:^Game) {
	if g.shadows==2 {
		g.shadow_mode[0]=mode(&g.scene,{STENCIL_ADD,.Back,false})
		g.shadow_mode[1]=mode(&g.scene,{STENCIL_SUB,.Front,false})
		g.shadow_mode[2]=mode(&g.scene,{STENCIL_SHADE|sh.DEPTH_OFF|0x13,.Both,false})
	}
	if g.shadows==3 do g.shadow_mode[0]=mode(&g.scene,{0x65,.Both,true})
}

projected :: proc(v:Vec,input:^Inputs) -> Vec {
	e:=input.entity
	ground:=Vec{e.axis[0].z,e.axis[1].z,e.axis[2].z}
	dir:=input.light.direction
	d:=world.dot(dir,ground)
	if d<0.5 {dir+=ground*(0.5-d);d=world.dot(dir,ground)}
	if d==0 {return v}
	return v-dir*((world.dot(v,ground)+e.origin.z-e.shadow_plane)/d)
}

shadow :: proc(g:^Game,input:^Inputs,first:int,hidden:bool) {
	s:=&g.scene
	e:=input.entity
	count:=len(s.indices)-first
	if count<=0 {return}
	if len(s.batches)+3>cap(s.batches) {overflow(s);return}
	if g.shadows==3 && e.renderfx&api.RF_SHADOW_PLANE!=0 {
		if len(s.scratch)>cap(s.output)-len(s.output) {overflow(s);return}
		base:=len(s.output)
		for &v in s.scratch {
			p:=global_point(e,projected(v.pos,input))
			append(&s.output,Draw_Vertex{p,{}, {0,0,0,127}})
		}
		append(&s.batches,Batch{WHITE,u32(first),u32(count),false,g.shadow_mode[0],i32(base),4,false})
		return
	}
	if g.shadows!=2 || hidden || e.renderfx&(api.RF_NOSHADOW|api.RF_DEPTHHACK)!=0 || len(s.scratch)>=1000 {return}
	// Collect directed edges of light-facing triangles. A reverse pair is
	// internal. Emit only the boundary as a 512-unit extrusion.
	edges:[1000][32]u16
	degree:[1000]int
	dir:=input.light.direction
	idx:=s.indices[first:]
	for i:=0;i+2<count;i+=3 {
		tri:=idx[i:i+3]
		a,b,c:=s.scratch[tri[0]].pos,s.scratch[tri[1]].pos,s.scratch[tri[2]].pos
		if world.dot(cross(b-a,c-a),dir)<=0 {continue}
		for j,k in tri {
			if degree[j]<32 {
				edges[j][degree[j]]=u16(tri[(k+1)%3])
				degree[j]+=1
			}
		}
	}
	start,base:=len(s.indices),len(s.output)
	for &v,i in s.scratch {
		edge: for j in edges[i][:degree[i]] {
			for other in edges[j][:degree[j]] do if int(other)==i {continue edge}
			if len(s.output)+4>cap(s.output) || len(s.indices)+6>cap(s.indices) {overflow(s);break}
			k:=u32(len(s.output)-base)
			v2:=s.scratch[j].pos
			for p in ([4]Vec{v.pos,v.pos-dir*512,v2-dir*512,v2}) {
				append(&s.output,Draw_Vertex{pos=global_point(e,p)})
			}
			append(&s.indices,k,k+1,k+2,k,k+2,k+3)
		}
	}
	if len(s.indices)>start {
		g.has_volume=true
		for m in g.shadow_mode[:2] do append(&s.batches,Batch{WHITE,u32(start),u32(len(s.indices)-start),false,m,i32(base),4,false})
	}
}

finish_shadow :: proc(g:^Game,c:^Camera) {
	s:=&g.scene
	if !g.has_volume {return}
	if len(s.batches)>=cap(s.batches) || len(s.indices)+6>cap(s.indices) || len(s.output)+4>cap(s.output) {overflow(s);return}
	base,first:=len(s.output),len(s.indices)
	o:=c.eye+c.forward*8
	a,b:=c.right*2048,c.up*2048
	for p in ([4]Vec{o-a-b,o-a+b,o+a+b,o+a-b}) do append(&s.output,Draw_Vertex{p,{}, {153,153,153,255}})
	append(&s.indices,0,1,2,0,2,3)
	append(&s.batches,Batch{WHITE,u32(first),6,false,g.shadow_mode[2],i32(base),20,false})
}

