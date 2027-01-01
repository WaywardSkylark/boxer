// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:math"
import la "core:math/linalg"
import engine "../../core"
import world "../../world"
import "../api"
import md3 "../md3"
import sh "../script"

Span :: struct {
	first:int,
	camera:Camera,
	x,y,width,height:i32,
	clear_depth:bool,
	world_view:bool,
	flash:int, // zero means no colour clear, 1..256 encode grey 0..255
}

clear_scene :: proc(data:rawptr) -> engine.Kind {
	g:=game(data)
	clear(&g.entities);clear(&g.polys);clear(&g.verts);clear(&g.lights)
	clear(&g.scene.toys.queue)
	g.scene.copies.places=nil;g.scene.copies.groups=nil
	return .None
}

begin_frame :: proc(g:^Game,time_ms:i32) {
	g.frame+=1
	g.view_number=0
	s:=&g.scene
	s.tally={}
	clear(&s.spans);clear(&s.output);clear(&s.indices);clear(&s.batches)
	clear(&s.copies.poses);clear(&s.copies.draws)
	clear(&s.toys.draws);s.toys.cast_done=false
	s.daylight.pulse_count=0
	s.daylight.mode=0;clear(&s.daylight.casters);clear(&s.daylight.draws)
	s.light_left=LIGHT_VERTICES
	g.frame_time=f32(time_ms)*0.001
	s.time=g.frame_time
	g.color=255
	_=clear_scene(g)
}

add_entity :: proc(data:rawptr,e:^api.Entity) -> engine.Kind {
	g:=game(data)
	if int(e.kind)<0 || int(e.kind)>int(api.Entity_Type.Portal_Surface) {return bad(g,"Invalid entity type")}
	if len(g.entities)>=cap(g.entities) {overflow(&g.scene)} else if md3.valid_vec(e.origin) {append(&g.entities,e^)}
	return .None
}
add_light :: proc(data:rawptr,origin:Vec,intensity:f32,color:Vec,additive:bool) -> engine.Kind {
	g:=game(data)
	if g.scene.settings.no_lights {return .None}
	if len(g.lights)>=cap(g.lights) {overflow(&g.scene)} else if intensity>0 {append(&g.lights,Light{origin,intensity,color,additive})}
	return .None
}
add_triangles :: proc(data:rawptr,id:api.Handle,vertices:[]api.Poly_Vertex) -> engine.Kind {
	g:=game(data)
	if len(vertices)%3!=0 {return bad(g,"Invalid triangle list")}
	if len(vertices)==0 || id<=0 || int(id)>len(g.materials) {return .None}
	if len(g.polys)>=cap(g.polys) || len(vertices)>cap(g.verts)-len(g.verts) {overflow(&g.scene);return .None}
	append(&g.polys,Polygon{id,len(g.verts),len(vertices),true})
	append(&g.verts,..vertices)
	return .None
}

add_polys :: proc(data:rawptr,id:api.Handle,n:int,vertices:[]api.Poly_Vertex) -> engine.Kind {
	g:=game(data)
	if n<3 || len(vertices)%n!=0 {return bad(g,"Invalid polygon size")}
	if id<=0 || int(id)>len(g.materials) {return .None}
	for i:=0;i<len(vertices);i+=n {
		if len(g.polys)>=cap(g.polys) || n>cap(g.verts)-len(g.verts) {overflow(&g.scene);break}
		append(&g.polys,Polygon{id,len(g.verts),n,false})
		append(&g.verts,..vertices[i:i+n])
	}
	return .None
}
set_color :: proc(data:rawptr,color:^api.Color) -> engine.Kind {
	g:=game(data)
	g.color=255
	if color!=nil do for x,i in color {g.color[i]=channel(x)}
	return .None
}

material :: proc(g:^Game,id:api.Handle) -> ^Material {
	if id<=0 || int(id)>len(g.materials) {return nil}
	m:=g.materials[id-1]
	if m.remap>0 do m=g.materials[m.remap-1]
	return m
}

view_camera :: proc(r:^api.Refdef,near:=f32(4),reverse:=false) -> Camera {
	f,right,up:=r.view_axis[0],-r.view_axis[1],r.view_axis[2]
	x:=1/math.tan(r.fov_x*(math.PI/360))
	y:=1/math.tan(r.fov_y*(math.PI/360))
	c:=Camera{eye=r.view_origin,forward=f,right=right,up=up,
	          planes={f+right*x,f-right*x,f+up*y,f-up*y,f}}
	n:=near>0 ? near : 4
	z:=262144/(262144-n)
	c.sky={right.x*x,right.y*x,right.z*x,0,-up.x*y,-up.y*y,-up.z*y,0,
	       f.x*z,f.y*z,f.z*z,-n*z,f.x,f.y,f.z,0}
	c.transform=c.sky*la.matrix4_translate_f32(-c.eye)
	// Infinite reversed Z. Set the numerator directly, since subtracting
	// the old Z from W after projection already lost distant detail.
	if reverse {
		for i in 0..<3 do c.transform[2,i]=0
		c.transform[2,3]=n
	}
	return c
}

local :: proc(axis:api.Axes,v:Vec) -> Vec {
	return {world.dot(axis[0],v),world.dot(axis[1],v),world.dot(axis[2],v)}
}
global_point :: proc(e:^api.Entity,p:Vec) -> Vec {
	return e.origin+e.axis[0]*p.x+e.axis[1]*p.y+e.axis[2]*p.z
}

// Each draw consumes indices already appended by its caller. Roll them
// back if the fixed per-frame buffers cannot fit every pass.
submit :: proc(g:^Game,c:^Camera,m:^Material,input:^Inputs,first:int,transform:=false,fog:=-1,inline_lights:=false) {
	s:=&g.scene
	p:=&m.group.program
	for d in p.deforms[:p.deform_count] {
		if d.kind>=.Text0 do text_quads(s,c,first,int(d.kind)-int(sh.Deform_Type.Text0))
	}
	count:=len(s.indices)-first
	if count==0 {return}
	extra:=fog>=0 && m.group.fog_mode>=0
	passes:=p.count+int(extra)
	weapon:=input!=nil && input.entity.renderfx&api.RF_DEPTHHACK!=0
	if passes>cap(s.batches)-len(s.batches) || passes*len(s.scratch)>cap(s.output)-len(s.output) {
		overflow(s)
		resize(&s.indices,first)
		return
	}
	t:=s.time-m.offset
	if input!=nil do t-=input.entity.shader_time
	if p.clamp_time>0 do t=min(t,p.clamp_time)
	for &d in p.deforms[:p.deform_count] do deform(s.scratch[:],&d,c,t,input)
	for &stage,i in p.stages[:p.count] {
		pass:=&m.group.passes[i]
		if s.settings.lightmap && i>0 && p.stages[i-1].lightmap {break}
		image:=pass.pictures[animation(&stage,t)]
		base:=len(s.output)
		non_zero_resize(&s.output,base+len(s.scratch))
		finish:=pass.finish
		model:=transform && !inline_lights && stage.state&FINISH!=0
		axes:api.Axes
		tint:[3]u32
		if model {
			finish|=1<<26
			a:=input.entity.axis
			axes={cross(a[1],a[2]),cross(a[2],a[0]),cross(a[0],a[1])}
		}
		for &v,j in s.scratch {
			pos:=transform ? global_point(input.entity,v.pos) : v.pos
			color:=shade(p,&stage,&v,c,t,input,s.settings.overbright)
			if fog>=0 && stage.adjust!=.None {
				adjust_fog(&color,stage.adjust,fog_factor(fog_uv(&s.fogs[fog],g.view,pos)))
			}
			// Animated models have a smooth normal but no baked vertex light.
			// Reuse RGB for its direction and A for the sampled light level.
			if model {
				for k in 0..<3 do tint[k]+=u32(color[k])
				n:=unit(axes[0]*v.normal.x+axes[1]*v.normal.y+axes[2]*v.normal.z)
				color=finish_direction(n,max(color.r,color.g,color.b))
			}
			uv:=coordinates(&stage,&v,c,t,input)
			if image==ATLAS do uv=atlas_uv(uv,v.tile,s.tile_count)
			s.output[base+j]={pos,uv,color}
		}
		if model do finish|=finish_tint(tint)
		append(&s.batches,Batch{image,u32(first),u32(count),false,pass.mode,i32(base),p.sort,weapon,m.group.shader_order,false,false,finish})
	}
	if g.view!=nil && (s.settings.tris || s.settings.normals) {
		mesh_lines(s,first,count,transform ? input.entity : nil)
	}
	if inline_lights do project_lights(s,&m.group,first,count,input.entity)
	if extra {
		f:=&s.fogs[fog]
		base:=len(s.output)
		non_zero_resize(&s.output,base+len(s.scratch))
		for &v,j in s.scratch {
			pos:=transform ? global_point(input.entity,v.pos) : v.pos
			s.output[base+j]={pos,fog_uv(f,g.view,pos),f.color}
		}
		append(&s.batches,Batch{FOG,u32(first),u32(count),false,m.group.fog_mode,i32(base),p.sort,weapon,m.group.shader_order,false,false,0})
	}
}

// Test the union of both animation frames against the four side planes.
// The most positive corner in local space suffices for each plane, even
// for scaled axes. Leave near clipping to the GPU, as in R_CullLocalBox.
mesh_visible :: proc(c:^Camera,e:^api.Entity,a,b:^md3.Frame) -> bool {
	if c.all {return true}
	bounds:api.Bounds
	for i in 0..<3 {
		bounds[0][i]=min(a.bounds[0][i],b.bounds[0][i])
		bounds[1][i]=max(a.bounds[1][i],b.bounds[1][i])
	}
	for n in c.planes[:4] {
		d:=world.dot(n,e.origin-c.eye)
		for axis,i in e.axis {
			k:=world.dot(n,axis)
			d+=k*bounds[k>0 ? 1 : 0][i]
		}
		if d<0 {return false}
	}
	return true
}

model_material :: proc(g:^Game,surface:^md3.Surface,e:^api.Entity,skin:^md3.Skin) -> ^Material {
	if m:=material(g,md3.select_shader(surface,e,skin));m!=nil {return m}
	return &g.default_model_material
}

draw_mesh :: proc(g:^Game,c:^Camera,e:^api.Entity,no_world,hidden:bool) {
	if e.model<=0 || int(e.model)>len(g.models) {return}
	mesh:=g.models[e.model-1]
	s:=&g.scene
	inputs:Inputs
	obj:=Camera{mirror=c.mirror,eye=local(e.axis,c.eye-e.origin),forward=local(e.axis,c.forward),
	            right=local(e.axis,c.right),up=local(e.axis,c.up)}
	if mesh.inline_id!=0 {
		if hidden {return}
		model:=g.bsp.models[mesh.inline_id]
		if s.index_ranges!=nil && outside_model(c,e,model.bounds) {
			// Deformed vertices may extend beyond the original brush.
			moving:=false
			for i in model.first_surface..<model.first_surface+model.surfaces {
				group:=s.faces[i].picture
				if group>=0 && brush_shader(&s.groups[group]).program.deform_count!=0 {moving=true;break}
			}
			if !moving {return}
		}
		inputs=entity_inputs(s,e,g.lights[:],no_world)
		for i in model.first_surface..<model.first_surface+model.surfaces {
			f:=&s.faces[i]
			if f.picture<0 || (f.grid!=nil && s.settings.no_curves) {continue}
			if int(f.count)>cap(s.scratch) {overflow(s);continue}
			surf:=&g.bsp.surfaces[i]
			first:=len(s.indices)
			if f.grid!=nil {
				if 6*(f.grid.width-1)*(f.grid.height-1)>cap(s.indices)-first {overflow(s);continue}
				patch_indices(f.grid,0,obj.eye,obj.forward,&s.indices,s.settings.curve_error)
			} else {
				if int(surf.indices)>cap(s.indices)-first {overflow(s);continue}
				for n in g.bsp.indices[surf.first_index:surf.first_index+surf.indices] do append(&s.indices,u32(n))
			}
			clear(&s.scratch)
			append(&s.scratch,..s.vertices[f.start:f.start+f.count])
			group:=brush_shader(&s.groups[f.picture])
			tmp:=Material{group=group^,offset=group.time_offset}
			submit(g,&obj,&tmp,&inputs,first,true,int(surf.fog),true)
		}
		return
	}
	l:=&mesh.levels
	base:=&l.models[0]
	frame,_,_:=md3.frames(base,e)
	dist:=world.dot(c.forward,e.origin)-world.dot(c.forward,c.eye)
	level:=md3.lod(base.frames[frame].bounds,l.count,dist,math.sqrt(world.dot(c.planes[2]-c.forward,c.planes[2]-c.forward)),s.settings.lod_scale,s.settings.lod_bias)
	model:=&l.models[level]
	a,b,t:=md3.frames(model,e)
	if !mesh_visible(c,e,&model.frames[a],&model.frames[b]) {return}
	inputs=entity_inputs(s,e,g.lights[:],no_world)
	fog:=-1
	if !no_world {
		f:=model.frames[a]
		pos:=e.origin+f.origin
		fog=fog_at(s,{pos-f.radius,pos+f.radius},true)
	}
	custom:^md3.Skin
	if e.custom_skin>0 && int(e.custom_skin)<=len(g.skins) do custom=&g.skins[e.custom_skin-1].skin
	for &surface in model.surfaces {
		m:=model_material(g,&surface,e,custom)
		caster:=!no_world && fog<0 && m.group.program.sort==3
		projection:^Material
		if caster && g.shadows==3 && e.renderfx&api.RF_SHADOW_PLANE!=0 {
			projection=material(g,g.projection)
		}
		// Deforms can change both vertices and indices. Start each draw from
		// the original mesh, including shadows of hidden first-person models.
		for pass,i in ([2]^Material{m,projection}) {
			if pass==nil || (i==0 && hidden) {continue}
			first:=len(s.indices)
			submit_surface(g,&obj,&surface,pass,&inputs,a,b,t,fog)
			if caster && g.shadows==2 && i==0 && len(s.indices)>first do stencil_shadow(g,&inputs,first)
		}
	}
}

// Glass on a rigid copy uses the same vertices, material and sort as a
// regular entity, without expanding its opaque neighbours on the CPU.
submit_surface :: proc(g:^Game,obj:^Camera,surface:^md3.Surface,pass:^Material,inputs:^Inputs,a,b:int,t:f32,fog:int) {
	s:=&g.scene
	first:=len(s.indices)
	if len(surface.indices)>cap(s.indices)-first {overflow(s);return}
	non_zero_resize(&s.scratch,len(surface.uv))
	normals:[]Vec
	if pass.group.program.stages[0].state&FINISH!=0 do normals=finish_normals(s,surface)
	for &v,j in s.scratch {
		v=Vertex{uv=surface.uv[j],color=255}
		v.pos,v.normal=md3.vertex(&s.sines,surface,j,a,b,t)
		if normals!=nil {
			v.normal=normals[a*len(surface.uv)+j]
			if t!=0 do v.normal=unit(v.normal*(1-t)+normals[b*len(surface.uv)+j]*t)
		}
	}
	non_zero_resize(&s.indices,first+len(surface.indices))
	for index,j in surface.indices do s.indices[first+j]=u32(index)
	submit(g,obj,pass,inputs,first,true,fog)
}

// Only stretch pictures are accepted during an update from registration.
LOADING_VERTICES :: 16384
LOADING_INDICES :: 24576

begin_loading :: proc(g:^Game,time_ms:i32) {
	g.loading=true
	s:=&g.scene
	reserve(&s.spans,1)
	reserve(&s.output,LOADING_VERTICES)
	reserve(&s.indices,LOADING_INDICES)
	reserve(&s.scratch,128)
	reserve(&s.batches,4096)
	begin_frame(g,time_ms)
}

// Test the support point of the transformed box against each side plane.
// The near clip is configurable, so only reject behind the eye.
outside_model :: proc(c:^Camera,e:^api.Entity,b:world.Bounds)->bool {
	if c.all {return false}
	for n in c.planes {
		d:=world.dot(e.origin-c.eye,n)
		for axis,i in e.axis {
			p:=world.dot(n,axis)
			d+=p*b[p>0 ? 1 : 0][i]
		}
		if d< -1 {return true}
	}
	return false
}
