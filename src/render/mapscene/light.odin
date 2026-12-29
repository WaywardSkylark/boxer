// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_bsp.c and tr_light.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import "core:strings"
import world "../../world"
import "../api"
import md3 "../md3"
import sh "../script"

Light :: struct { origin:Vec, radius:f32, color:Vec, additive:bool }
Light_Grid :: struct {
	samples:[][8]byte,
	origin,inverse:Vec,
	dim:[3]int,
}
Inputs :: struct { entity:^api.Entity, light:api.Lighting }

grid_for_world :: proc(w:^world.World) -> Light_Grid {
	if len(w.models)==0 || len(w.lightgrid)==0 {return {}}
	size:=Vec{64,64,128}
	text:=w.entities
	if token(&text).kind==.Open {
		for {
			key:=token(&text)
			if key.kind!=.Word {break}
			value:=token(&text)
			if value.kind!=.Word {break}
			if strings.equal_fold(key.text,"gridsize") do size=triple(value.text)
		}
	}
	g:=Light_Grid{samples=w.lightgrid}
	count:=1
	for step,i in size {
		if !(step>0 && step<1e10) {return {}}
		g.inverse[i]=1/step
		g.origin[i]=step*math.ceil(w.models[0].bounds[0][i]/step)
		hi:=step*math.floor(w.models[0].bounds[1][i]/step)
		n:=(hi-g.origin[i])/step+1
		if !(n>=1 && n<=f32(len(g.samples)/count)) {return {}}
		g.dim[i]=int(n)
		count*=int(n)
	}
	if count!=len(g.samples) {return {}}
	return g
}

sample_light :: proc(g:^Light_Grid,table:^md3.Sines,point:Vec,bits:=uint(0),map_bits:=uint(2),grey:=f32(0),ambient:=f32(0.6),directed:=f32(1)) -> (l:api.Lighting,ok:bool) {
	if len(g.samples)==0 {return}
	cell:[3]int
	frac:Vec
	for x,i in (point-g.origin)*g.inverse {
		if !(abs(x)<1e15) {return}
		frac[i]=x-math.floor(x)
		cell[i]=clamp(int(math.floor(x)),0,g.dim[i]-1)
	}
	total:f32
	corner: for k in 0..<8 {
		at:=cell
		weight:f32=1
		for &index,j in at {
			if k&(1<<uint(j))!=0 {
				index+=1
				if index>=g.dim[j] {continue corner}
				weight*=frac[j]
			} else {weight*=1-frac[j]}
		}
		b:=g.samples[at.x+g.dim.x*(at.y+g.dim.y*at.z)]
		if (b[0]|b[1]|b[2])==0 {continue}
		a,d:=lighting({b[0],b[1],b[2]},bits,map_bits,grey),lighting({b[3],b[4],b[5]},bits,map_bits,grey)
		total+=weight
		for i in 0..<3 {
			l.ambient[i]+=weight*f32(a[i])
			l.directed[i]+=weight*f32(d[i])
		}
		l.direction+=md3.normal(table,u16(b[7])<<8|u16(b[6]))*weight
	}
	if total>0 && total<0.99 {l.ambient*=1/total;l.directed*=1/total}
	l.ambient*=ambient
	l.directed*=directed
	l.direction=unit(l.direction)
	return l,true
}

grid_light :: proc(s:^Scene,point:Vec) -> (api.Lighting,bool) {
	o:=&s.settings
	a,d:=o.ambient,o.directed
	if !o.light_scales {a,d=0.6,1}
	return sample_light(&s.grid,&s.sines,point,o.overbright,uint(o.map_shift+2),o.map_grey,a,d)
}

entity_inputs :: proc(s:^Scene,e:^api.Entity,lights:[]Light,no_world:bool) -> Inputs {
	point:=e.renderfx&api.RF_LIGHTING_ORIGIN!=0 ? e.lighting_origin : e.origin
	l:api.Lighting
	ok:bool
	bits:=s.settings.overbright
	gain:=identity_light(bits)
	if !no_world do l,ok=grid_light(s,point)
	if !ok {
		dir:=s.sun
		if (dir==Vec{}) do dir=unit({0.45,0.3,0.9})
		l={ambient=150*gain,directed=150*gain,direction=dir}
	}
	for &a in l.ambient do a=min(a+32*gain,f32(int(255)>>bits))
	dir:=l.direction*math.sqrt(world.dot(l.directed,l.directed))
	for light in lights {
		v:=light.origin-point
		d:=max(f32(16),math.sqrt(world.dot(v,v)))
		power:=16*(light.radius*light.radius)/(d*d)
		l.directed+=light.color*power
		dir+=unit(v)*power
	}
	if s.settings.debug_light && e.renderfx&api.RF_FIRST_PERSON!=0 do log_light(s,l)
	dir=unit(dir)
	for axis,i in e.axis do l.direction[i]=world.dot(dir,axis)
	return {e,l}
}

DLIGHT :: -4
LIGHT_VERTICES :: 65536

light_image :: proc() -> (data:[16*16*4]byte) {
	for i in 0..<256 {
		x,y:=7.5-f32(i%16),7.5-f32(i/16)
		b:=min(255,int(4000/(x*x+y*y)))
		if b<75 do b=0
		for j in 0..<3 do data[4*i+j]=byte(b)
		data[4*i+3]=255
	}
	return
}

project_vertex :: proc(v:^Vertex,l:Light,backs:=true) -> (out:Draw_Vertex,clip:int) {
	d:=(l.origin-v.pos)*(1/l.radius)
	out.pos=v.pos
	if !backs && world.dot(l.origin-v.pos,v.normal)<0 do clip=63
	out.uv={0.5+d.x,0.5+d.y}
	if out.uv.x<0 {clip|=1} else if out.uv.x>1 {clip|=2}
	if out.uv.y<0 {clip|=4} else if out.uv.y>1 {clip|=8}
	if d.z>1 {clip|=16} else if d.z< -1 {clip|=32}
	modulate:=clamp(2*(1-abs(d.z)),0,1)
	for x,i in l.color do out.color[i]=byte(clamp(x*255*modulate,0,255))
	out.color[3]=255
	return
}

Light_Bounds :: struct {box:world.Bounds,end_index:int}

// The extreme coordinates have the same monotone projection as every
// vertex. Use its exact comparisons so touching faces stay in the draw.
outside_light :: #force_inline proc(b:^world.Bounds,l:Light) -> bool {
	scale:=1/l.radius
	lo:=(l.origin-b[1])*scale
	hi:=(l.origin-b[0])*scale
	return 0.5+lo.x>1 || 0.5+hi.x<0 || 0.5+lo.y>1 || 0.5+hi.y<0 || lo.z>1 || hi.z< -1
}

// Copy only hit triangles. A separate budget keeps all subsequent
// surface and fog draws within the original buffer reservation.
project_lights :: proc(s:^Scene,g:^Group,first,count:int,e:^api.Entity=nil,head:= -1,packed:=false) {
	if g.program.sort>3 || g.program.surface&(SKY|0x20000)!=0 {return}
	for light in s.lights {
		l:=light
		if e!=nil do l.origin=local(e.axis,l.origin-e.origin)
		if len(s.batches)>=cap(s.batches) {overflow(s);return}
		if l.radius<=0 {continue}
		base,start:=len(s.output),len(s.indices)
		face,end:=head,first
		vertices:=s.scratch[:]
		slot:u32
		// Only undeformed world surfaces retain their load-time bounds.
		if g.program.deform_count!=0 || len(s.light_bounds)==0 do face= -1
		for k:=first;k+2<first+count && s.light_left>=3;k+=3 {
			for face>=0 && k>=end {
				i:=face
				end=s.light_bounds[i].end_index
				if packed {
					f:=&s.faces[i]
					vertices=s.vertices[f.start:f.start+f.count]
					slot=f.slot
				}
				face=s.faces[i].next
				if outside_light(&s.light_bounds[i].box,l) do k=end
			}
			if k+2>=first+count {break}
			tri:[3]Draw_Vertex
			mask:=63
			for &out,j in tri {
				clip:int
				out,clip=project_vertex(&vertices[s.indices[k+j]-slot],l,!s.settings.no_light_backs)
				mask&=clip
			}
			if mask!=0 {continue}
			if len(s.indices)+3>cap(s.indices) || len(s.output)+3>cap(s.output) {overflow(s);break}
			if e!=nil do for &v in tri {v.pos=global_point(e,v.pos)}
			offset:=u32(len(s.output)-base)
			append(&s.output,..tri[:])
			append(&s.indices,offset,offset+1,offset+2)
			s.light_left-=3
		}
		if len(s.indices)>start {
			pass:=g.light_modes[int(l.additive)]
			append(&s.batches,Batch{DLIGHT,u32(start),u32(len(s.indices)-start),false,pass,i32(base),g.program.sort,false,g.shader_order,false,false,0})
		}
	}
}

// R_SetupEntityLighting uses the map sun even for HUD models which
// bypass the light grid. The last explicit sun overrides the default.
set_sun :: proc(s:^Scene,p:^sh.Shader) {
	if !p.has_sun {return}
	a:=f32(f64(p.sun[4]/180)*math.PI)
	b:=f32(f64(p.sun[5]/180)*math.PI)
	s.sun={math.cos(a)*math.cos(b),math.sin(a)*math.cos(b),math.sin(b)}
}
