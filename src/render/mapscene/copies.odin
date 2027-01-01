// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:fmt"
import "core:math"
import la "core:math/linalg"
import con "../../console"
import "../../lib/physics"
import "../../world"
import "../api"
import "../md3"

// World-space rigid transforms. Use turn=1 for the identity rotation.
Instance :: physics.Place
Copies :: struct {model:api.Handle, first,count:int}

INSTANCED :: 0x1000000
MAX_COPIES :: 65536
Copy_Vertex :: struct { v:Draw_Vertex, normal:[4]f32 }
Pose :: struct { origin:Vec, axis:api.Axes, light:api.Lighting }
Part :: struct { mode,picture:int, first,count:u32, finish:u64 }
Pane :: struct { mesh:^md3.Surface, material:^Material }
Detail :: struct { first,count:int, lit:bool, glass,end_glass:int }
Copy_Model :: struct { details:[3]Detail }
Copy_Draw :: struct { part:Part, first,count:u32, span:int }

Copy_Warning :: struct {model:api.Handle, reason:string}
Copy_State :: struct {
	models:map[api.Handle]Copy_Model,
	vertices:[dynamic]Copy_Vertex,
	indices:[dynamic]u32,
	parts:[dynamic]Part,
	panes:[dynamic]Pane,
	warned:map[Copy_Warning]bool,
	places:[]Instance,
	groups:[]Copies,
	buckets:[3][dynamic]Pose,
	poses:[dynamic]Pose,
	draws:[dynamic]Copy_Draw,
}
free_copies :: proc(s:^Copy_State) {
	delete(s.vertices);delete(s.indices);delete(s.parts);delete(s.panes)
	delete(s.models);delete(s.warned)
	for &b in s.buckets do delete(b)
	delete(s.poses);delete(s.draws)
}

reject_copies :: proc(g:^Game,id:api.Handle,why:string)->bool {
	s:=&g.scene
	key:=id
	name:="unknown"
	if id>0 && int(id)<=len(g.models) {name=g.models[id-1].name} else {key=0}
	warning:=Copy_Warning{key,why}
	if !s.copies.warned[warning] {
		s.copies.warned[warning]=true
		if s.log!=nil {con.say(s.log,"Copies of %s (%d): %s\n",name,id,why)}
		else {fmt.eprintln("Copies of",name,id,why)}
	}
	return false
}

// A surface comes from either a static MD3 or a triangle-only inline brush.
Source_Part :: struct { group:^Group, mesh:^md3.Surface, face:int }

copy_surface :: proc(g:^Game,src:Source_Part,lit:^bool)->bool {
	s:=&g.scene
	store:=&s.copies
	group:=src.group
	stage:=&group.program.stages[0]
	image:=group.passes[0].pictures[0]
	is_lit:=stage.rgb==.Diffuse
	// Diffuse colour is computed by the instance shader in local space.
	check:=stage^
	if is_lit do check.rgb=.Identity
	if group.program.offset || group.program.count!=1 || group.program.sort!=3 ||
	   group.program.deform_count!=0 || !fixed_stage(&check) || image<WHITE {return false}
	indices:[]i32
	vertices:[]Vertex
	if m:=src.mesh; m!=nil {
		indices=m.indices
		non_zero_resize(&s.scratch,len(m.uv))
		normals:[]Vec
		if stage.state&FINISH!=0 do normals=finish_normals(s,m)
		for &v,j in s.scratch {
			v={uv=m.uv[j],color=255}
			v.pos,v.normal=md3.vertex(&s.sines,m,j,0,0,0)
			if normals!=nil do v.normal=normals[j]
		}
		vertices=s.scratch[:]
	} else {
		f:=s.faces[src.face]
		surf:=g.bsp.surfaces[src.face]
		indices=g.bsp.indices[surf.first_index:surf.first_index+surf.indices]
		vertices=s.vertices[f.start:f.start+f.count]
	}
	if len(indices)==0 || len(indices)%3!=0 {return false}
	base:=u32(len(store.vertices))
	for &v in vertices {
		point:=Draw_Vertex{v.pos,coordinates(stage,&v,nil,0),shade(&group.program,stage,&v,nil,0,nil,s.settings.overbright)}
		append(&store.vertices,Copy_Vertex{point,{v.normal.x,v.normal.y,v.normal.z,f32(int(is_lit))}})
	}
	for index in indices do append(&store.indices,base+u32(index))
	if is_lit do lit^=true
	return true
}

// Only single-pass static alpha blends may accompany an instanced mesh.
// Preserve the exclusions for animated textures, waves and deformations.
copy_pane :: proc(m:^Material)->bool {
	p:=&m.group.program
	stage:=p.stages[0]
	if p.sort<=3 || p.offset || p.count!=1 || p.deform_count!=0 ||
	   stage.state&255!=0x65 || m.group.passes[0].pictures[0]<WHITE {return false}
	if stage.rgb==.Diffuse do stage.rgb=.Identity
	return fixed_stage(&stage,true)
}

// Register after register_model and before end_level. Opaque surfaces
// sharing a material use one index range. Keep the panes in mesh order.
prepare_copies :: proc(g:^Game,id:api.Handle)->bool {
	s:=&g.scene
	store:=&s.copies
	if _,ok:=store.models[id];ok {return true}
	if id<=0 || int(id)>len(g.models) {return reject_copies(g,id,"invalid model handle")}
	if g.ready {return reject_copies(g,id,"level already finished")}
	mesh:=g.models[id-1]
	old_v,old_i,old_p,old_m:=len(store.vertices),len(store.indices),len(store.parts),len(s.modes)
	old_glass:=len(store.panes)
	complete:=false
	defer if !complete {
		resize(&store.panes,old_glass)
		resize(&store.vertices,old_v);resize(&store.indices,old_i)
		resize(&store.parts,old_p);resize(&s.modes,old_m)
	}
	model:Copy_Model
	parts:[dynamic]Source_Part
	defer delete(parts)
	for level in 0..<max(1,mesh.levels.count) {
		clear(&parts)
		d:=&model.details[level]
		d.glass=len(store.panes)
		if mesh.inline_id!=0 {
			b:=g.bsp.models[mesh.inline_id]
			for i in b.first_surface..<b.first_surface+b.surfaces {
				f:=s.faces[i]
				if f.picture<0 {continue}
				if f.grid!=nil || g.bsp.surfaces[i].fog>=0 {return reject_copies(g,id,"patch or fog on brush")}
				append(&parts,Source_Part{group=&s.groups[f.picture],face=int(i)})
			}
		} else {
			m:=&mesh.levels.models[level]
			if len(m.frames)!=1 {return reject_copies(g,id,"requires a single frame per detail")}
			for &surface in m.surfaces {
				mat:=model_material(g,&surface,&api.Entity{},nil)
				if copy_pane(mat) {
					append(&store.panes,Pane{&surface,mat})
					d.lit=true
					continue
				}
				append(&parts,Source_Part{group=&mat.group,mesh=&surface})
			}
		}
		if len(parts)==0 {return reject_copies(g,id,"no drawable surfaces")}
		d.end_glass=len(store.panes)
		first:=len(store.parts)
		for src,i in parts {
			group:=src.group
			if group==nil {continue}
			start:=len(store.indices)
			for &item in parts[i:] {
				if item.group!=group {continue}
				if !copy_surface(g,item,&d.lit) {return reject_copies(g,id,"requires opaque single-pass static material")}
				item.group=nil
			}
			pass:=group.passes[0]
			state:=s.modes[pass.mode]
			state.state|=INSTANCED
			pipeline:=mode(s,state)
			if pipeline>=512 {return reject_copies(g,id,"pipeline limit")}
			append(&store.parts,Part{pipeline,pass.pictures[0],u32(start),u32(len(store.indices)-start),pass.finish})
		}
		d.first,d.count=first,len(store.parts)-first
	}
	store.models[id]=model
	complete=true
	return true
}

// Once per main view after clear_scene. Both slices are borrowed through
// render_scene. Empty groups keep their handle and current first index.
// Copies omit portal and mirror views. Only moving kinds cast into the sun map.
// No per-copy fog or projected lights. Quake III uses ordinary entities.
draw_copies :: proc(g:^Game,places:[]Instance,groups:[]Copies)->bool {
	s:=&g.scene.copies
	if len(s.groups)>0 {return reject_copies(g,0,"copies already supplied for this view")}
	at:=0
	last:api.Handle
	for group in groups {
		id:=group.model
		if _,ok:=s.models[id];!ok {return reject_copies(g,id,"model was not prepared")}
		if id<=last || group.first!=at || group.count<0 || group.count>len(places)-at {
			return reject_copies(g,id,"expected sorted models and contiguous slices")
		}
		for p in places[at:at+group.count] {
			q:=p.turn
			if !md3.valid_vec(p.at) || !(abs(q.x*q.x+q.y*q.y+q.z*q.z+q.w*q.w-1)<0.001) {
				return reject_copies(g,id,"invalid position or non-unit rotation")
			}
		}
		at+=group.count
		last=id
	}
	if at!=len(places) {return reject_copies(g,last,"ungrouped places")}
	if at>MAX_COPIES-len(s.poses) {return reject_copies(g,last,"too many instances in one picture")}
	s.places,s.groups=places,groups
	return true
}

// How far a model reaches from its origin, in any of its details.
reach_of :: proc(l:^md3.Levels)->(r:f32) {
	for &m in l.models[:max(1,l.count)] do for &f in m.frames do r=max(r,far_corner(f.bounds))
	return
}
far_corner :: proc(b:world.Bounds)->f32 {
	far:Vec
	for i in 0..<3 do far[i]=max(abs(b[0][i]),abs(b[1][i]))
	return math.sqrt(world.dot(far,far))
}

// So many places next to each other in the list are looked at as one first. Things that came together lie together.
RUN :: 32

collect_copies :: proc(g:^Game,c:^Camera) {
	s:=&g.scene
	store:=&s.copies
	scale:=c.planes[2]-c.forward
	projection:=math.sqrt(world.dot(scale,scale))
	for group in store.groups {
		if group.count==0 {continue}
		mesh:=g.models[group.model-1]
		model:=store.models[group.model]
		first:=len(s.daylight.casters)
		casts:=s.daylight.mode==2 && s.daylight.moving[group.model]
		for &b in store.buckets do clear(&b)
		places:=store.places[group.first:group.first+group.count]
		radius:=mesh.inline_id!=0 ? far_corner(g.bsp.models[mesh.inline_id].bounds) : reach_of(&mesh.levels)
		axes:=casts ? sun_axes(&s.daylight) : {}
		seen,shades:bool
		for p,at in places {
			if at%RUN==0 {
				lo,hi:=p.at,p.at
				for q in places[at:min(at+RUN,len(places))] do for x,i in q.at { lo[i]=min(lo[i],x); hi[i]=max(hi[i],x) }
				seen=in_view(c,{lo-radius,hi+radius})
				shades=casts && (c.all || in_sun(&s.daylight,&axes,(lo+hi)/2,radius+math.sqrt(world.dot(hi-lo,hi-lo))/2))
				s.tally[.Groups].tested+=1
				s.tally[.Groups].drawn+=int(seen)
			}
			if !seen && !shades {continue}
			e:=api.Entity{origin=p.at,axis=transmute(api.Axes)la.matrix3_from_quaternion_f32(p.turn)}
			if shades do sun_pose(s,&axes,Pose{origin=p.at,axis=e.axis},radius)
			if !seen {continue}
			s.tally[.Things].tested+=1
			level:=0
			if mesh.inline_id!=0 {
				if outside_model(c,&e,g.bsp.models[mesh.inline_id].bounds) {continue}
			} else {
				l:=&mesh.levels
				dist:=world.dot(c.forward,e.origin)-world.dot(c.forward,c.eye)
				level=md3.lod(l.models[0].frames[0].bounds,l.count,dist,projection,s.settings.lod_scale,s.settings.lod_bias)
				f:=&l.models[level].frames[0]
				if !mesh_visible(c,&e,f,f) {continue}
			}
			pose:=Pose{origin=p.at,axis=e.axis}
			d:=model.details[level]
			if d.lit do pose.light=entity_inputs(s,&e,g.lights[:],false).light
			if d.end_glass>d.glass {
				inputs:=Inputs{entity=&e,light=pose.light}
				for pane in store.panes[d.glass:d.end_glass] {
					submit_surface(g,c,pane.mesh,pane.material,&inputs,0,0,0,-1)
				}
			}
			s.tally[.Things].drawn+=1
			append(&store.buckets[level],pose)
		}
		if casts do caster_group(s,model.details[0],first)
		for &b,level in store.buckets {
			if len(b)==0 {continue}
			d:=model.details[level]
			for part in store.parts[d.first:d.first+d.count] {
				append(&store.draws,Copy_Draw{part,u32(len(store.poses)),u32(len(b)),len(s.spans)-1})
			}
			append(&store.poses,..b[:])
		}
	}
}
