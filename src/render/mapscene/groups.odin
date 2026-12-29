// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strings"
import world "../../world"
import sh "../script"

Mode :: struct { state:u32, cull:sh.Cull, offset:bool }
Pass :: struct { mode:int, pictures:[8]int, fixed:int, finish:u64 }
Group :: struct {
	remap:^Group,
	time_offset:f32,
	fixed_count:int,
	page,curved,normals:int,
	shader_order:u16,
	light_modes:[2]int,
	shader,fog,fog_mode:int,
	program: sh.Shader,
	passes:[8]Pass,
}
WHITE :: -1
ATLAS :: -2

mode :: proc(s:^Scene,m:Mode) -> int {
	for item,i in s.modes {
		if item==m {return i}
	}
	append(&s.modes,m)
	return len(s.modes)-1
}

register :: proc(s:^Scene,program:^sh.Shader,g:^Group,lightmap:bool) {
	// SortNewShader inserts after equal classes. Number transparent
	// groups once, including late registration. The level caps are
	// 4096 world groups and 16384 materials. Leave opaque ties alone.
	if program.sort>3 && g.shader_order==0 {
		s.last_shader_order+=1
		g.shader_order=s.last_shader_order
	}
	set_sun(s,program)
	for &p,i in program.stages[:program.count] {
		pass:=&g.passes[i]
		pass.mode=mode(s,{p.state,program.cull,program.offset})
		for name,k in p.images {
			if name=="" || name=="$whiteimage" || strings.equal_fold(name,"*white") {
				pass.pictures[k]=WHITE
			} else if name=="$lightmap" {
				pass.pictures[k]=lightmap ? ATLAS : WHITE
			} else {
				pass.pictures[k]=source(s,name,p.video ? sh.CLAMP : p.flags[k],p.video)
			}
		}
	}
}

shader_stem :: proc(name:string)->string {
	if dot:=strings.last_index_byte(name,'.');dot>strings.last_index_byte(name,'/') do return name[:dot]
	return name
}

brush_lights :: proc(s:^Scene,g:^Group) {
	if g.program.sort<=3 {
		for &id,k in g.light_modes do id=mode(s,{sh.EQUAL|u32(0x23-k),g.program.cull,g.program.offset})
	}
}

group :: proc(s:^Scene,shader,lightmap,fog:int) -> int {
	lm:=s.settings.fullbright ? -2 : lightmap
	// Even with an atlas, keep the GL1 shader and lightmap pair intact.
	// Otherwise coincident faces multiply both textures into the last lightmap.
	key:=[3]int{shader,lm,fog}
	if index,found:=s.lookup[key];found {return index}
	flags:u32
	g:=Group{shader=shader,fog=fog,fog_mode= -1}
	name:=shader_stem(world.name(s.w.shaders[shader].name[:]))
	if s.settings.single_shader {
		g.program=sh.implicit("*default",-2)
	} else if body,found:=sh.lookup(&s.library,name);found && sh.parse(body,&g.program) {
		log_shader(s,name)
		if s.shine!="" do flags=shine_flags(body)
		sh.finish(&g.program,s.settings.no_detail)
		prepare_finish(s,&g,body)
	} else {
		g.program=sh.implicit(name,lm)
		if s.settings.fullbright {
			g.program.count=1
			g.program.stages[0]=g.program.stages[1]
			g.program.stages[0].state=sh.DEPTH_WRITE
			g.program.stages[0].rgb=.Identity_Lighting
		}
	}
	if s.settings.vertex_light do vertex_lighting(&g.program,lm)
	register(s,&g.program,&g,lm>=0)
	if flags!=0 && g.program.count>0 && g.program.stages[0].state==sh.DEPTH_WRITE {
		g.passes[0].mode=mode(s,{sh.DEPTH_WRITE|flags,g.program.cull,g.program.offset})
	}
	brush_lights(s,&g)
	if fog>=0 && (g.program.sort<=3 || g.program.contents&64!=0) {
		state:u32=0x65
		if g.program.sort<=3 do state|=sh.EQUAL
		g.fog_mode=mode(s,{state,g.program.cull,g.program.offset})
	}
	index:=len(s.groups)
	s.lookup[key]=index
	append(&s.groups,g)
	// Stable shader sort, performed only while loading the world.
	append(&s.order,index)
	for j:=len(s.order)-1;j>0;j-=1 {
		if s.groups[s.order[j-1]].program.sort<=g.program.sort {break}
		s.order[j-1],s.order[j]=s.order[j],s.order[j-1]
	}
	return index
}

animation :: proc(p:^sh.Stage,t:f32) -> int {
	if p.animation<=1 {return 0}
	return max(0,int(t*p.speed*1024)>>10)%p.animation
}

atlas_uv :: #force_inline proc(uv:UV,tile,columns:int) -> UV {
	// Keep coordinates past the last texel centre (q3dm18 shaft walls).
	// Limit unusual tcMods to the duplicated border of this tile.
	scale:=1/f32(columns*TILE_SIZE)
	x,y:=f32((tile%columns)*TILE_SIZE+1),f32((tile/columns)*TILE_SIZE+1)
	return {(x+clamp(uv.x*128,-0.5,128.5))*scale,(y+clamp(uv.y*128,-0.5,128.5))*scale}
}

// The two passes of an implicit world shader just copy UVs and use
// opaque white. Decide once per pass, before walking its vertices.
plain_stage :: proc(dst:[]Draw_Vertex,src:[]Vertex,p:^sh.Stage,image,columns:int) -> bool {
	if p.mod_count!=0 || p.adjust!=.None || p.rgb!=.Identity ||
	   (p.alpha!=.Identity && p.alpha!=.Skip) {return false}
	if image==ATLAS && p.tc==.Lightmap {
		for &v,j in src do dst[j]={v.pos,atlas_uv(v.lm,v.tile,columns),{255,255,255,255}}
	} else if image!=ATLAS && p.tc==.Texture {
		for &v,j in src do dst[j]={v.pos,v.uv,{255,255,255,255}}
	} else {return false}
	return true
}

// The indices are shared by all stages in this group. Only the vertex
// base, pipeline and bound image change between passes.
// RB_BeginSurface follows a single remap. The surface keeps its own fog.
brush_shader :: proc(src:^Group)->^Group {
	return src.remap!=nil ? src.remap : src
}

write_stage :: proc(s:^Scene,src,g:^Group,p:^sh.Stage,image:int,dst:[]Draw_Vertex,vertices:[]Vertex,c:^Camera,t:f32) {
	program:=&g.program
	if !plain_stage(dst,vertices,p,image,s.tile_count) {
		for &v,j in vertices {
			uv:=coordinates(p,&v,c,t)
			if image==ATLAS do uv=atlas_uv(uv,v.tile,s.tile_count)
			color:=shade(program,p,&v,c,t,nil,s.settings.overbright)
			if src.fog>=0 && p.adjust!=.None {
				adjust_fog(&color,p.adjust,fog_factor(fog_uv(&s.fogs[src.fog],c,v.pos)))
			}
			dst[j]={v.pos,uv,color}
		}
	}
}

emit :: proc(s:^Scene,c:^Camera,src:^Group,head:int) {
	g:=brush_shader(src)
	if s.index_ranges!=nil && g==src && resident_group(s,g,head) {return}
	program:=&g.program
	t:=s.time-g.time_offset
	if program.clamp_time>0 do t=min(t,program.clamp_time)
	first:=len(s.indices)
	clear(&s.scratch)
	lit:=len(s.lights)>0
	fixed:=g==src && g.fixed_count>0 && !s.read_depth
	compact:=!fixed || g.fixed_count<program.count || g.fog_mode>=0
	track:=(lit || (fixed && compact)) && len(s.light_bounds)>0 && program.deform_count==0
	for i:=head;i>=0;i=s.faces[i].next {
		f:=&s.faces[i]
		start:=f.slot
		if compact {
			start=u32(len(s.scratch))
			non_zero_resize(&s.scratch,int(start+f.count))
			copy(s.scratch[start:],s.vertices[f.start:f.start+f.count])
		}
		if f.grid!=nil {
			patch_indices(f.grid,start,c.eye,c.forward,&s.indices,s.settings.curve_error)
		} else {
			surf:=&s.w.surfaces[i]
			offset:=len(s.indices)
			non_zero_resize(&s.indices,offset+int(surf.indices))
			for n,j in s.w.indices[surf.first_index:surf.first_index+surf.indices] do s.indices[offset+j]=start+u32(n)
		}
		if track do s.light_bounds[i].end_index=len(s.indices)
		for &d in program.deforms[:program.deform_count] do deform(s.scratch[start:],&d,c,t)
	}
	for d in program.deforms[:program.deform_count] {
		if d.kind>=.Text0 do text_quads(s,c,first,int(d.kind)-int(sh.Deform_Type.Text0))
	}
	count:=len(s.indices)-first
	if count==0 {return}
	// The buffers were sized for the shaders in the map. A remap can bring
	// in one with more stages.
	passes:=program.count+int(src.fog>=0 && g.fog_mode>=0)
	dynamic_passes:=passes
	if fixed do dynamic_passes-=g.fixed_count
	if passes>cap(s.batches)-len(s.batches) || dynamic_passes*len(s.scratch)>cap(s.output)-len(s.output) {
		overflow(s)
		resize(&s.indices,first)
		return
	}
	packed_first:=first
	if fixed && compact do packed_first=fixed_indices(s,head,first,count)
	stage_count:=program.count
	if fixed && g.page!=0 && show_page(s) {
		append(&s.batches,page_batch(s,g,head,u32(packed_first),u32(count),false))
		stage_count=0
	}
	for &p,i in program.stages[:stage_count] {
		pass:=&g.passes[i]
		if s.settings.lightmap && i>0 && program.stages[i-1].lightmap {break}
		image:=pass.pictures[animation(&p,t)]
		if fixed && pass.fixed!=0 {
			look,finish:=fixed_look(g,i)
			append(&s.batches,Batch{image,u32(packed_first),u32(count),false,look,i32(pass.fixed-1),program.sort,false,g.shader_order,true,false,finish})
			continue
		}
		base:=len(s.output)
		non_zero_resize(&s.output,base+len(s.scratch))
		dst:=s.output[base:]
		write_stage(s,src,g,&p,image,dst,s.scratch[:],c,t)
		append(&s.batches,Batch{image,u32(first),u32(count),false,pass.mode,i32(base),program.sort,false,g.shader_order,false,false,pass.finish})
	}
	if s.settings.tris || s.settings.normals do mesh_lines(s,first,count,nil)
	if lit do project_lights(s,g,first,count,nil,head,!compact)
	if src.fog>=0 && g.fog_mode>=0 {
		fog:=&s.fogs[src.fog]
		base:=len(s.output)
		for &v in s.scratch do append(&s.output,Draw_Vertex{v.pos,fog_uv(fog,c,v.pos),fog.color})
		append(&s.batches,Batch{FOG,u32(first),u32(count),false,g.fog_mode,i32(base),program.sort,false,g.shader_order,false,false,0})
	}
}
