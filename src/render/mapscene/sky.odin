// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_sky.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import "core:strings"
import sh "../script"

sky_direction :: proc(i:int,uv:UV) -> (pos:Vec) {
	axes:=[6][3]int{{3,-1,2},{-3,1,2},{1,3,2},{-1,-3,2},{-2,-1,3},{2,-1,-3}}
	b:=Vec{2*uv.x-1,1-2*uv.y,1}
	for axis,k in axes[i] do pos[k]=b[abs(axis)-1]*(axis<0 ? -512 : 512)
	return
}

// Intersect the sky ray with a sphere centred 4096 units below the eye.
cloud_uv :: proc(dir:Vec,height:f32) -> UV {
	radius :: 4096
	r:=unit(dir)
	b:=radius*r.z
	d:=math.sqrt(max(f32(0),b*b+height*(2*radius+height)))-b
	v:=unit(r*d+Vec{0,0,radius})
	return {math.acos(clamp(v.x,-1,1)),math.acos(clamp(v.y,-1,1))}
}

OUTER_VERTICES :: 6*9*9

add_sky :: proc(s:^Scene,program:^sh.Shader) {
	s.has_sky=program.outer!=""
	if s.has_sky {
		light:=byte(255>>s.settings.overbright)
		for side,i in ([6]string{"rt","lf","bk","ft","up","dn"}) {
			name:=strings.concatenate({program.outer,"_",side,".tga"})
			defer delete(name)
			s.sky[i]=source(s,name,sh.MIP|sh.PICMIP|sh.CLAMP)
			for y in 0..=8 {
				for x in 0..=8 {
					uv:=UV{f32(x)/8,f32(y)/8}
					append(&s.vertices,Vertex{pos=sky_direction(i,uv),uv=uv,color={light,light,light,255}})
				}
			}
		}
		s.max_indices=6*8*8*6
		s.max_vertices=OUTER_VERTICES
	}
	if program.height<=0 || program.count==0 {return}
	program.cull=.Both
	sh.finish(program,s.settings.no_detail)
	s.cloud.program=program^
	register(s,&s.cloud.program,&s.cloud,false)
	for i in 0..<5 {
		for y in 0..=8 {
			for x in 0..=8 {
				pos:=sky_direction(i,{f32(x)/8,f32(y)/8})
				append(&s.clouds,Vertex{pos=pos,uv=cloud_uv(pos,program.height),color={255,255,255,255}})
			}
		}
	}
	s.max_vertices+=len(s.clouds)*program.count
	s.max_indices+=5*8*8*6
}

sky_indices :: proc(s:^Scene,r:Sky_Cells,start:u32) {
	stride:=u32(r.right-r.left+1)
	k:=start
	for y in r.top..<r.bottom {
		for x in r.left..<r.right {
			append(&s.indices,k,k+stride,k+stride+1,k,k+stride+1,k+1)
			k+=1
		}
		k+=1
	}
}

draw_outer :: proc(s:^Scene) {
	// With haze, let opaque terrain cover the sky before shading it.
	// Keep the sky together with any cloud layers and ahead of water.
	order:=f32(2)
	if s.air.enabled && len(s.clouds)==0 do order=3.5
	for pic,i in s.sky {
		r:=sky_cells(s.sky_bounds[i])
		if r.left>=r.right || r.top>=r.bottom {continue}
		base:=i32(len(s.output))
		first:=len(s.indices)
		sky_indices(s,r,0)
		for y in r.top..=r.bottom {
			for x in r.left..=r.right {
				v:=&s.vertices[i*81+y*9+x]
				append(&s.output,Draw_Vertex{v.pos,v.uv,v.color})
			}
		}
		append(&s.batches,Batch{pic,u32(first),u32(len(s.indices)-first),true,0,base,order,false,0,false,false,0})
	}
}

draw_clouds :: proc(s:^Scene,c:^Camera) {
	if len(s.clouds)==0 {return}
	first:=len(s.indices)
	// All stages share the same compact grid. Never draw bottom clouds.
	points:[5*81]int
	count:=0
	for i in 0..<5 {
		r:=sky_cells(s.sky_bounds[i])
		if r.left>=r.right || r.top>=r.bottom {continue}
		sky_indices(s,r,u32(count))
		for y in r.top..=r.bottom {
			for x in r.left..=r.right {
				points[count]=i*81+y*9+x
				count+=1
			}
		}
	}
	if count==0 {return}
	program:=&s.cloud.program
	for &p,i in program.stages[:program.count] {
		pass:=&s.cloud.passes[i]
		base:=len(s.output)
		for k in points[:count] {
			v:=&s.clouds[k]
			append(&s.output,Draw_Vertex{v.pos,coordinates(&p,v,c,s.time),shade(program,&p,v,c,s.time,nil,s.settings.overbright)})
		}
		append(&s.batches,Batch{pass.pictures[animation(&p,s.time)],u32(first),u32(len(s.indices)-first),true,pass.mode,i32(base),2,false,0,false,false,pass.finish})
	}
}
