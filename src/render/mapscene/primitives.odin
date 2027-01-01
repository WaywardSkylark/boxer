// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_surface.c and tr_backend.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package mapscene

import "core:math"
import "core:slice"
import engine "../../core"
import world "../../world"
import "../api"

quad :: proc(s:^Scene,points:[4]Vec,normal:Vec,uv:[4]UV,color:[4]byte) {
	if len(s.indices)+6>cap(s.indices) || len(s.scratch)+4>cap(s.scratch) {overflow(s);return}
	k:=u32(len(s.scratch))
	for pos,i in points do append(&s.scratch,Vertex{pos=pos,normal=normal,uv=uv[i],color=color})
	append(&s.indices,k,k+1,k+2,k,k+2,k+3)
}

draw_stretch_pic :: proc(data:rawptr,x,y,w,h,s1,t1,s2,t2:f32,id:api.Handle) -> engine.Kind {
	g:=game(data)
	s:=&g.scene
	m:=material(g,id)
	if (!g.ready && !g.loading) || m==nil || g.config.width<=0 || g.config.height<=0 {return .None}
	if len(s.spans)==0 || s.spans[len(s.spans)-1].clear_depth {
		// 2D effects use the frame clock even when the last refdef is paused.
		s.time=g.frame_time
		if len(s.spans)>=cap(s.spans) {return bad(g,"View limit")}
		c:Camera
		c.transform={2/f32(g.config.width),0,0,-1,0,2/f32(g.config.height),0,-1,0,0,1,0,0,0,0,1}
		// Put 2D on the near plane even for scripts which depth-test their text.
		if s.reverse_depth do c.transform[2,3]=1
		append(&s.spans,Span{len(s.batches),c,0,0,g.config.width,g.config.height,false,false,0})
	}
	// Ordinary UI pictures have a single vertex colour and unmodified UVs.
	// Build the final vertices directly and keep adjacent quads in draw order.
	p:=&m.group.program
	stage:=&p.stages[0]
	if p.count==1 && p.deform_count==0 && stage.tc==.Texture && stage.mod_count==0 &&
	   stage.rgb==.Vertex && stage.alpha==.Vertex && stage.animation<=1 && !stage.video {
		color:=g.color
		for i in 0..<3 do color[i]>>=s.settings.overbright
		picture_quad(s,&m.group,color,x,y,w,h,s1,t1,s2,t2)
		return .None
	}
	clear(&s.scratch)
	first:=len(s.indices)
	quad(s,{{x,y,0},{x+w,y,0},{x+w,y+h,0},{x,y+h,0}},{0,0,1},
	     {{s1,t1},{s2,t1},{s2,t2},{s1,t2}},g.color)
	submit(g,&s.spans[len(s.spans)-1].camera,m,nil,first)
	return .None
}

picture_quad :: proc(s:^Scene,group:^Group,color:[4]byte,x,y,w,h,s1,t1,s2,t2:f32) {
	base,first:=len(s.output),len(s.indices)
	if base+4>cap(s.output) || first+6>cap(s.indices) {overflow(s);return}
	pass:=&group.passes[0]
	image:=pass.pictures[0]
	b:^Batch
	if len(s.batches)>s.spans[len(s.spans)-1].first {
		last:=&s.batches[len(s.batches)-1]
		if last.picture==image && last.mode==pass.mode && last.sort==group.program.sort &&
		   last.first+last.count==u32(first) {b=last}
	}
	if b==nil {
		if len(s.batches)==cap(s.batches) {overflow(s);return}
		append(&s.batches,Batch{picture=image,first=u32(first),mode=pass.mode,base=i32(base),
		       sort=group.program.sort,shader_order=group.shader_order,finish=pass.finish})
		b=&s.batches[len(s.batches)-1]
	}
	k:=u32(base-int(b.base))
	append(&s.indices,k,k+1,k+2,k,k+2,k+3)
	b.count+=6
	append(&s.output,Draw_Vertex{{x,y,0},{s1,t1},color},Draw_Vertex{{x+w,y,0},{s2,t1},color},
	       Draw_Vertex{{x+w,y+h,0},{s2,t2},color},Draw_Vertex{{x,y+h,0},{s1,t2},color})
}

polygons :: proc(g:^Game,c:^Camera) {
	s:=&g.scene
	for p in g.polys {
		m:=material(g,p.shader)
		first:=len(s.indices)
		if m==nil {continue}
		indices:=p.count if p.triangles else (p.count-2)*3
		if indices>cap(s.indices)-first {overflow(s);continue}
		clear(&s.scratch)
		for v in g.verts[p.first:p.first+p.count] do append(&s.scratch,Vertex{pos=v.xyz,uv=v.st,color=v.modulate})
		if p.triangles {
			for i in 0..<p.count do append(&s.indices,u32(i))
		} else {
			for i in 2..<p.count do append(&s.indices,0,u32(i-1),u32(i))
		}
		box:=api.Bounds{s.scratch[0].pos,s.scratch[0].pos}
		for &v in s.scratch {
			for x,i in v.pos {
				box[0][i]=min(box[0][i],x)
				box[1][i]=max(box[1][i],x)
			}
		}
		submit(g,c,m,nil,first,false,fog_at(s,box))
	}
}

perpendicular :: proc(v:Vec) -> Vec {
	k:=0
	for x,i in v do if abs(x)<abs(v[k]) {k=i}
	a:Vec
	a[k]=1
	return unit(a-v*world.dot(a,v))
}

stamp :: proc(s:^Scene,o,right,up,n:Vec,color:[4]byte) {
	quad(s,{o-right+up,o+right+up,o+right-up,o-right-up},n,{{0,0},{1,0},{1,1},{0,1}},color)
}

effect :: proc(g:^Game,c:^Camera,e:^api.Entity) {
	m:=material(g,e.custom_shader)
	if e.kind==.Beam && m==nil do m=material(g,g.beam)
	if m==nil {return}
	s:=&g.scene
	clear(&s.scratch)
	first:=len(s.indices)
	start,end:=e.old_origin,e.origin
	if e.kind==.Lightning {start,end=end,start}
	dir:=unit(end-start)
	length:=math.sqrt(world.dot(end-start,end-start))
	color:=e.shader_rgba
	switch e.kind {
	case .Sprite:
		a:=e.rotation*(math.PI/180)
		r,u:=math.cos(a)*e.radius,math.sin(a)*e.radius
		// Reflect the horizontal axis after applying the sprite rotation.
		right:=c.right*r+c.up*u
		if c.mirror do right= -right
		stamp(s,e.origin,right,c.up*r-c.right*u,-c.forward,color)
	case .Rail_Core,.Lightning:
		side:=unit(cross(unit(start-c.eye),unit(end-c.eye)))
		reps:=e.kind==.Lightning ? 4 : 1
		width:=e.kind==.Lightning ? f32(8) : s.settings.core_width
		for i in 0..<reps {
			d:=side*width
			k:=len(s.scratch)
			// Rotate the quad so its diagonal joins the two bright corners
			// shared by the triangles in DoRailCore.
			quad(s,{start-d,end-d,end+d,start+d},-c.forward,
			     {{0,1},{length/256,1},{length/256,0},{0,0}},color)
			if k<len(s.scratch) do for j in 0..<3 {s.scratch[k+3].color[j]/=4}
			side=(side+cross(dir,side))*0.70710678
		}
	case .Rail_Rings:
		right:=perpendicular(dir)
		up:=cross(dir,right)
		segment:=max(f32(1),s.settings.segment)
		radius:=2.828427*(s.settings.rail_width/16)
		count:=clamp(int(length/segment)-1,1,2048)
		for i in 0..<count {
			o:=start+dir*(segment*f32(i+int(count>1)))
			stamp(s,o,right*radius,up*radius,-dir,color)
		}
	case .Beam:
		right:=perpendicular(dir)*4
		up:=cross(dir,right)
		for i in 0..<6 {
			x,y:=f32(i)*(math.PI/3),f32(i+1)*(math.PI/3)
			a,b:=right*math.cos(x)+up*math.sin(x),right*math.cos(y)+up*math.sin(y)
			quad(s,{start+a,end+a,end+b,start+b},unit(a+b),{{0,0},{1,0},{1,1},{0,1}},{255,0,0,255})
		}
	case .Model,.Poly,.Portal_Surface:return
	}
	input:=Inputs{entity=e}
	submit(g,c,m,&input,first,false,fog_at(s,{e.origin-e.radius,e.origin+e.radius},true))
}

render_scene :: proc(data:rawptr,r:^api.Refdef) -> engine.Kind {
	g:=game(data)
	s:=&g.scene
	if g.loading {return clear_scene(g)}
	if !g.ready {return bad(g,"Level registration incomplete")}
	if r.width<=0 || r.height<=0 || !(r.fov_x>0 && r.fov_x<180 && r.fov_y>0 && r.fov_y<180) {
		return bad(g,"Invalid refdef")
	}
	// The stock Controls menu starts its player view above the screen and
	// the Player menu makes one taller than it. Drawing cuts them there.
	// A window which just shrank gets views of its old size until the modules reload.
	if r.width>2*g.config.width || r.height>2*g.config.height {return clear_scene(g)}
	if r.x<= -r.width || r.y<= -r.height || r.x>=g.config.width || r.y>=g.config.height {return clear_scene(g)}
	if len(s.spans)>=cap(s.spans) {return bad(g,"View limit")}
	g.view_number+=1
	c:=view_camera(r,s.settings.near,s.reverse_depth)
	if r.flags&api.RDF_HYPERSPACE!=0 {
		append(&s.spans,Span{len(s.batches),c,r.x,r.y,r.width,r.height,true,false,1+int(r.time&255)})
		return clear_scene(g)
	}
	marked:=false
	if r.flags&api.RDF_NOWORLDMODEL==0 && !s.settings.no_world {
		if s.w==nil {return bad(g,"Missing world")}
		if len(s.indices)>524288 || len(s.output)>262144 || len(s.batches)>16384 {return bad(g,"World view budget")}
		if g.portals && !s.settings.no_portals && !s.settings.no_entities {
			if sub,ok:=find_portal(g,&c,r);ok {
				if len(s.spans)+2>cap(s.spans) {return bad(g,"View limit")}
				first:=len(s.batches)
				s.pvs_origin=&sub.pvs
				draw_view(g,r,sub.camera,true,false)
				s.pvs_origin=nil
				if sub.camera.mirror {
					for &b in s.batches[first:] do b.mode=g.reverse[b.mode]
				}
				if len(s.output)>(s.max_vertices-262144)/2+262144 || len(s.indices)>(s.max_indices-524288)/2+524288 ||
				   len(s.batches)>cap(s.batches)-(len(s.groups)*41+16) {return bad(g,"Portal view budget")}
			} else {
				// Only a subview overwrites the main view's marks.
				marked=true
			}
		}
	}
	draw_view(g,r,c,false,marked)
	return clear_scene(g)
}

draw_view :: proc(g:^Game,r:^api.Refdef,camera_value:Camera,sub,marked:bool) {
	s:=&g.scene
	c:=camera_value
	c.mist_strength=s.mist.strength
	c.all=s.settings.no_cull
	g.view=&c
	clear(&s.lines)
	defer g.view=nil
	append(&s.spans,Span{len(s.batches),c,r.x,r.y,r.width,r.height,true,!sub && r.flags&api.RDF_NOWORLDMODEL==0 && !s.settings.no_world,0})
	s.time=f32(r.time)*0.001
	g.has_volume=false
	s.text=r.text
	no_world:=r.flags&api.RDF_NOWORLDMODEL!=0
	if !no_world {
		s.area_mask=r.area_mask
		s.lights=g.lights[:]
		// Software flare visibility reads depth-writing vertices on the CPU.
		s.read_depth=g.flares || s.settings.tris || s.settings.normals
		if !s.settings.no_world do draw_world(s,&c,marked)
		if !sub && !s.settings.no_entities {
			scaled_parts(g)
			if len(s.copies.groups)>0 do collect_copies(g,&c)
			if len(s.toys.queue)>0 do collect_toys(s,&c)
		}
	}
	if !s.settings.no_entities do for &e in g.entities {
		if sub && e.renderfx&api.RF_FIRST_PERSON!=0 {continue}
		hidden:=!sub && e.renderfx&api.RF_THIRD_PERSON!=0
		if hidden && g.shadows!=3 {continue}
		if !sub && !no_world && s.daylight.mode>0 && s.daylight.part!=0 && e.model==s.daylight.part {continue}
		if e.kind==.Model do draw_mesh(g,&c,&e,no_world,hidden)
	}
	finish_shadow(g,&c)
	polygons(g,&c)
	if !s.settings.no_entities do for &e in g.entities {
		if e.kind!=.Model && e.renderfx&(sub ? api.RF_FIRST_PERSON : api.RF_THIRD_PERSON)==0 do effect(g,&c,&e)
	}
	first:=s.spans[len(s.spans)-1].first
	// Within a transparent class the earlier shader draws first. Its
	// stages, including fog, share one key and keep submission order.
	slice.stable_sort_by(s.batches[first:],proc(a,b:Batch) -> bool {
		if a.sort!=b.sort {return a.sort<b.sort}
		return a.shader_order<b.shader_order
	})
	if !no_world && !s.settings.no_world && s.settings.draw_sun && s.sky_visible do draw_sun(g,&c)
	if !no_world && s.collision!=nil do patch_lines(s,s.collision.debug.hit)
	if g.flares && !no_world && !s.settings.no_world do draw_flares(g,&c,r,first,sub)
	if len(s.lines)>0 do draw_lines(s)
}

// Expand an entity or world text deformation against the 16 by 16 font.
text_quads :: proc(s:^Scene,c:^Camera,first:int,index:int) {
	if len(s.scratch)<4 {return}
	center:Vec
	lo,hi:=s.scratch[0].pos.z,s.scratch[0].pos.z
	for v in s.scratch[:4] {
		center+=v.pos*0.25
		lo=min(lo,v.pos.z);hi=max(hi,v.pos.z)
	}
	up:=Vec{0,0,(hi-lo)*0.5}
	left:=cross(s.scratch[0].normal,Vec{0,0,-1})*(-0.75*up.z)
	text:=s.text[index][:]
	for ch,i in text {
		if ch==0 {text=text[:i];break}
	}
	clear(&s.scratch)
	resize(&s.indices,first)
	for ch,i in text {
		if ch==' ' {continue}
		o:=center+left*f32(len(text)-1-2*i)
		x,y:=f32(ch&15)/16,f32(ch>>4)/16
		d::1.0/16
		quad(s,{o+left+up,o-left+up,o-left-up,o+left-up},-c.forward,
		     {{x,y},{x+d,y},{x+d,y+d},{x,y+d}},255)
	}
}
