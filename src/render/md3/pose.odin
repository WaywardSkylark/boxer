// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_surface.c, tr_mesh.c and tr_model.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package render_md3

import "core:math"
import "../api"
import models "../../lib/models/md3"
import world "../../world"

Sines :: [1024]f32
init_sines :: proc(table:^Sines) {
	for &v,i in table do v=f32(math.sin(f64(f32(i)*360/1023)*math.PI/180))
}

normal :: proc(table:^Sines,n:u16) -> Vec {
	a,b:=int(n>>8)*4,int(n&255)*4
	return {table[(a+256)&1023]*table[b],table[a]*table[b],table[(b+256)&1023]}
}

squared :: proc(v:Vec) -> f32 {return v.x*v.x+v.y*v.y+v.z*v.z}

// The mesh path uses a single Newton step, even at backlerp=1.
fast_unit :: proc(v:Vec) -> Vec {
	d:=squared(v)
	bits:=u32(0x5f3759df)-(transmute(u32)d>>1)
	y:=transmute(f32)bits
	return v*(y*(1.5-d*0.5*y*y))
}

vertex :: proc(table:^Sines,s:^Surface,i,frame,old:int,back:f32) -> (Vec,Vec) {
	p:=s.points[frame*len(s.uv)+i]
	x:=Vec(p.xyz)*((1-back)/64)
	n:=normal(table,p.normal)
	if back==0 {return x,n}
	q:=s.points[old*len(s.uv)+i]
	return Vec(q.xyz)*(back/64)+x,fast_unit(normal(table,q.normal)*back+n*(1-back))
}

frames :: proc(m:^Model,e:^api.Entity) -> (int,int,f32) {
	n:=len(m.frames)
	a,b:=int(e.frame),int(e.old_frame)
	if e.renderfx&api.RF_WRAP_FRAMES!=0 {a%=n;b%=n}
	if a<0 || b<0 || a>=n || b>=n {return 0,0,0}
	return a,b,a==b ? 0 : e.backlerp
}

find_tag :: proc(m:^Model,frame:int,name:string) -> ^models.Orientation {
	if frame<0 || len(m.frames)==0 {return nil}
	first:=min(frame,len(m.frames)-1)*m.tag_count
	for &t in m.tags[first:first+m.tag_count] {
		if world.name(t.name[:])==name {return &t.pose}
	}
	return nil
}

lerp_tag :: proc(m:^Model,start,end:int,t:f32,name:string) -> (api.Orientation,bool) {
	a,b:=find_tag(m,start,name),find_tag(m,end,name)
	if a==nil || b==nil {return {axis={{1,0,0},{0,1,0},{0,0,1}}},false}
	out:=api.Orientation{origin=a.origin*(1-t)+b.origin*t}
	for &v,i in out.axis {
		v=a.axis[i]*(1-t)+b.axis[i]*t
		if length:=math.sqrt(squared(v));length!=0 do v*=1/length
	}
	return out,true
}

lod :: proc(bounds:api.Bounds,count:int,distance,projection_y,scale:f32,bias:int) -> int {
	if count<2 {return 0}
	v:Vec
	for &x,i in v do x=max(abs(bounds[0][i]),abs(bounds[1][i]))
	p:=distance<=0 ? f32(0) : min(f32(1),math.sqrt(squared(v))*projection_y/distance)
	f:=p==0 ? f32(0) : 1-p*min(scale,20)
	return clamp(clamp(int(f*f32(count)),0,count-1)+bias,0,count-1)
}
