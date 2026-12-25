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

add_sky :: proc(s:^Scene,program:^sh.Shader) {
	s.has_sky=program.outer!=""
	if s.has_sky {
		light:=byte(255>>s.settings.overbright)
		for side,i in ([6]string{"rt","lf","bk","ft","up","dn"}) {
			name:=strings.concatenate({program.outer,"_",side,".tga"})
			defer delete(name)
			s.sky[i]=source(s,name,sh.MIP|sh.PICMIP|sh.CLAMP)
			for uv in ([4]UV{{0,0},{0,1},{1,1},{1,0}}) {
				append(&s.vertices,Vertex{pos=sky_direction(i,uv),uv=uv,color={light,light,light,255}})
			}
		}
		s.max_indices=36
		s.max_vertices=24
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

draw_clouds :: proc(s:^Scene,c:^Camera) {
	if len(s.clouds)==0 {return}
	first:=len(s.indices)
	for i in 0..<5 {
		for y in 0..<8 {
			for x in 0..<8 {
				k:=u32(i*81+y*9+x)
				append(&s.indices,k,k+9,k+10,k,k+10,k+1)
			}
		}
	}
	program:=&s.cloud.program
	for &p,i in program.stages[:program.count] {
		pass:=&s.cloud.passes[i]
		base:=len(s.output)
		for &v in s.clouds {
			append(&s.output,Draw_Vertex{v.pos,coordinates(&p,&v,c,s.time),shade(program,&p,&v,c,s.time,nil,s.settings.overbright)})
		}
		append(&s.batches,Batch{pass.pictures[animation(&p,s.time)],u32(first),u32(len(s.indices)-first),true,pass.mode,i32(base),2,false,0})
	}
}
