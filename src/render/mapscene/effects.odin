// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shade_calc.c and tr_shade.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import md3 "../md3"
import sh "../script"
import world "../../world"

UV :: [2]f32
Draw_Vertex :: struct { pos: Vec, uv: UV, color: [4]byte }
#assert(size_of(Draw_Vertex)==24)

unit :: proc(v:Vec) -> Vec {
	length:=math.sqrt(world.dot(v,v))
	return length>0 ? v/length : Vec{}
}
cross :: proc(a,b:Vec) -> Vec {
	return {a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x}
}

sine :: proc(index:int) -> f32 {
	return f32(math.sin(f64(f32(index&1023)*360/1023)*math.PI/180))
}

// Interpolated four-dimensional value noise. Use the same lattice size
// everywhere, with a deterministic seed independent of the C runtime.
noise :: proc(p:Vec,t:f32) -> f32 {
	v:=[4]f32{p.x,p.y,p.z,t}
	f:[4]f32
	cell:[4]u32
	for x,i in v {
		base:=math.floor(x)
		cell[i]=u32(int(base))
		f[i]=x-base
	}
	sum:f32
	for i:u32=0;i<16;i+=1 {
		h:u32=2166136261
		weight:f32=1
		for j:u32=0;j<4;j+=1 {
			bit:=(i>>j)&1
			h=(h~((cell[j]+bit)&255))*16777619
			weight*=bit==0 ? 1-f[j] : f[j]
		}
		h=(h~(h>>16))*0x85ebca6b
		sum+=weight*(f32(h>>16)/32767.5-1)
	}
	return sum
}

sample_wave :: proc(w:sh.Wave,t:f32,shift:f32=0) -> f32 {
	i:=int((w.phase+shift+w.freq*t)*1024)&1023
	v:f32
	switch w.fn {
	case .None: return w.base
	case .Sin: v=sine(i)
	case .Square: v=i<512 ? 1 : -1
	case .Triangle:
		v=1-abs(f32(i&511)/256-1)
		if i>=512 do v= -v
	case .Saw: v=f32(i)/1024
	case .Inverse: v=1-f32(i)/1024
	case .Noise: v=noise({},(t+w.phase)*w.freq)
	}
	return w.base+w.amp*v
}

deform :: proc(points:[]Vertex,d:^sh.Deform,c:^Camera,t:f32,input:^Inputs=nil) {
	switch d.kind {
	case .Sprite,.Sprite2:
		for i:=0;i+4<=len(points);i+=4 {
			q:=points[i:i+4]
			center:=(q[0].pos+q[1].pos+q[2].pos+q[3].pos)*0.25
			if d.kind==.Sprite {
				a:=q[0].pos-center
				r:=math.sqrt(world.dot(a,a)*0.5)
				right:=c.mirror ? -c.right : c.right
				for &v in q {
					v.pos=center+(right*(2*v.uv.x-1)+c.up*(1-2*v.uv.y))*r
					v.normal= -c.forward
				}
			} else {
				// Preserve the long axis and swing the short edges toward the eye.
				x,y:=q[1].pos-q[0].pos,q[3].pos-q[0].pos
				step:=world.dot(x,x)<world.dot(y,y) ? 1 : 3
				a,b:=(q[0].pos+q[step].pos)*0.5,(q[2].pos+q[4-step].pos)*0.5
				side:=unit(cross(b-a,c.forward))
				for k in 0..<2 {
					j:=2*k
					l:=(j+step)%4
					r:=q[j].pos-q[l].pos
					center_edge:=(q[j].pos+q[l].pos)*0.5
					delta:=side*(math.sqrt(world.dot(r,r))*0.5)
					if world.dot(r,side)<0 do delta= -delta
					q[j].pos,q[l].pos=center_edge+delta,center_edge-delta
				}
			}
		}
	case .Wave:
		for &v in points {
			off:=d.wave.freq==0 ? f32(0) : (v.pos.x+v.pos.y+v.pos.z)*d.spread
			v.pos+=v.normal*sample_wave(d.wave,t,off)
		}
	case .Normals:
		for &v in points {
			for &n,i in v.normal do n+=d.wave.amp*noise(v.pos*0.98+Vec{100*f32(i),0,0},t*d.wave.freq)
			v.normal=unit(v.normal)
		}
	case .Move:
		delta:=d.move*sample_wave(d.wave,t)
		for &v in points do v.pos+=delta
	case .Bulge:
		for &v in points do v.pos+=v.normal*(sine(int((v.uv.x*d.bulge.x+t*d.bulge.z)*(1024/(2*math.PI))))*d.bulge.y)
	case .Shadow:
		// World entity shadow plane and light direction default to zero.
		for &v in points {
			if input!=nil && input.entity!=nil {v.pos=projected(v.pos,input)} else {v.pos.z=0}
		}
	case .None,.Text0,.Text1,.Text2,.Text3,.Text4,.Text5,.Text6,.Text7:
		// Text changes the index count and is expanded by text_quads.
	}
}

coordinates :: proc(p:^sh.Stage,v:^Vertex,c:^Camera,t:f32,input:^Inputs=nil) -> (uv:UV) {
	switch p.tc {
	case .Lightmap: uv=v.lm
	case .Texture,.Bad: uv=v.uv
	case .Vector: uv={world.dot(v.pos,p.vectors[0]),world.dot(v.pos,p.vectors[1])}
	case .Environment:
		eye:=md3.fast_unit(c.eye-v.pos)
		r:=v.normal*(2*world.dot(v.normal,eye))-eye
		uv={0.5+r.y*0.5,0.5-r.z*0.5}
	case .Identity,.Fog:
	}
	for &m in p.mods[:p.mod_count] {
		switch m.kind {
		case .None: return
		case .Entity:
			if input!=nil {
				for &x,i in uv {
					offset:=f64(input.entity.shader_tex_coord[i])*f64(t)
					x=f32(f64(x)+ (offset-math.floor(offset)))
				}
			}
		case .Scale: uv*=m.scale
		case .Scroll:
			for &x,i in uv {
				offset:=f64(m.scroll[i])*f64(t)
				x=f32(f64(x)+(offset-math.floor(offset)))
			}
		case .Rotate:
			i:=int(-m.rotate*t*(1024.0/360))
			sn,cs:=sine(i),sine(i+256)
			a:=uv-UV{0.5,0.5}
			uv={a.x*cs-a.y*sn+0.5,a.x*sn+a.y*cs+0.5}
		case .Transform:
			a:=m.transform
			uv={uv.x*a[0]+uv.y*a[2]+a[4],uv.x*a[1]+uv.y*a[3]+a[5]}
		case .Turb:
			now:=(f64(m.wave.phase)+f64(t)*f64(m.wave.freq))*1024
			uv.x+=sine(int(f64(v.pos.x+v.pos.z)+now))*m.wave.amp
			uv.y+=sine(int(f64(v.pos.y)+now))*m.wave.amp
		case .Stretch:
			z:=sample_wave(m.wave,t)
			center:=UV{0.5,0.5}
			if z!=0 do uv=(uv-center)/z+center
		}
	}
	return
}

channel :: proc(x:f32) -> byte {return byte(clamp(x,0,1)*255)}

shade :: proc(s:^sh.Shader,p:^sh.Stage,v:^Vertex,c:^Camera,t:f32,input:^Inputs=nil,bits:=uint(0)) -> (rgba:[4]byte) {
	rgba={255,255,255,255}
	switch p.rgb {
	case .Identity,.Fog:
	case .Bad,.Identity_Lighting:
		rgba=byte(255>>bits)
	case .Entity:
		if input!=nil do rgba=input.entity.shader_rgba
	case .Diffuse:
		if input!=nil {
			l:=input.light
			k:=max(f32(0),world.dot(v.normal,l.direction))
			for i in 0..<3 do rgba[i]=byte(clamp(l.ambient[i]+k*l.directed[i],0,255))
		}
	case .Exact:rgba=v.color
	case .Vertex:
		rgba=v.color
		for i in 0..<3 do rgba[i]>>=bits
	case .Const:rgba=p.color
	case .Inverse_Vertex:for i in 0..<3 do rgba[i]=(255-v.color[i])>>bits
	case .Inverse_Entity:
		rgba={}
		if input!=nil do for &x,i in rgba {x=255-input.entity.shader_rgba[i]}
	case .Wave:
		value:=sample_wave(p.rgb_wave,t)
		if p.rgb_wave.fn!=.Noise do value*=identity_light(bits)
		x:=channel(value)
		rgba={x,x,x,255}
	}
	switch p.alpha {
	case .Identity:rgba[3]=255
	case .Entity:rgba[3]=input!=nil ? input.entity.shader_rgba[3] : 255
	case .Inverse_Entity:rgba[3]=input!=nil ? 255-input.entity.shader_rgba[3] : 0
	case .Skip:
	case .Vertex:rgba[3]=v.color[3]
	case .Inverse_Vertex:rgba[3]=255-v.color[3]
	case .Const:rgba[3]=p.color[3]
	case .Wave:rgba[3]=channel(sample_wave(p.alpha_wave,t))
	case .Portal:
		a:=v.pos-c.eye
		rgba[3]=channel(math.sqrt(world.dot(a,a))/max(s.portal_range,0.001))
	case .Specular:
		light:=unit(Vec{-960,1980,96}-v.pos)
		r:=v.normal*(2*world.dot(v.normal,light))-light
		x:=max(f32(0),world.dot(unit(c.eye-v.pos),r))
		rgba[3]=channel(x*x*x*x)
	}
	return
}
