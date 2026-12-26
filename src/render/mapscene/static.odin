// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import sh "../script"

// Only world passes with invariant vertex inputs can be baked. A remap
// is checked at draw time, including remaps to another baked material.
fixed_stage :: proc(p:^sh.Stage) -> bool {
	if p.video || p.animation>1 || p.adjust!=.None {return false}
	if p.tc==.Environment || p.tc==.Fog {return false}
	if p.rgb==.Entity || p.rgb==.Inverse_Entity || p.rgb==.Diffuse || p.rgb==.Wave || p.rgb==.Fog {return false}
	if p.alpha==.Entity || p.alpha==.Inverse_Entity || p.alpha==.Specular || p.alpha==.Portal || p.alpha==.Wave {return false}
	for m in p.mods[:p.mod_count] {
		if m.kind!=.Scale && m.kind!=.Transform {return false}
	}
	return true
}

// Pack each group's faces in the same order for every invariant stage.
// A face's slot is relative to a stage base. Neither visibility order
// nor the curve LOD needs to be known when filling the vertex buffer.
pack_world :: proc(s:^Scene) -> []Draw_Vertex {
	if s.w==nil || len(s.w.models)==0 {return nil}
	model:=s.w.models[0]
	first,last:=int(model.first_surface),int(model.first_surface+model.surfaces)
	counts:=make([]int,len(s.groups))
	defer delete(counts)
	// A leaf can reference a surface outside model zero. Keep that
	// material dynamic since no packed slot exists for the surface.
	for n in s.w.leaf_surfaces {
		if int(n)>=first && int(n)<last {continue}
		if j:=s.faces[n].picture; j>=0 do counts[j]= -1
	}
	for &f,i in s.faces {
		if f.picture<0 {continue}
		if i<first || i>=last {
			// The standalone viewer may link inline instances into world
			// groups. The game submits movers separately through draw_mesh.
			if len(s.models)>0 do counts[f.picture]= -1
			continue
		}
		if counts[f.picture]<0 {continue}
		f.slot=u32(counts[f.picture])
		counts[f.picture]+=int(f.count)
	}
	total:=0
	for &g,j in s.groups {
		program:=&g.program
		g.fixed_count=0
		if counts[j]<=0 || program.sort==1 || program.deform_count!=0 {continue}
		for &p,i in program.stages[:program.count] {
			g.passes[i].fixed=0
			if !fixed_stage(&p) {continue}
			g.passes[i].fixed=total+1
			total+=counts[j]
			g.fixed_count+=1
		}
	}
	out:=make([]Draw_Vertex,total)
	extra:=0
	for &f,j in s.faces[first:last] {
		if f.picture<0 {continue}
		g:=&s.groups[f.picture]
		if g.fixed_count==0 {continue}
		if g.fixed_count<g.program.count || g.fog_mode>=0 {
			if f.grid!=nil {extra+=6*(f.grid.width-1)*(f.grid.height-1)}
			else {extra+=int(s.w.surfaces[first+j].indices)}
		}
		for &p,i in g.program.stages[:g.program.count] {
			pass:=&g.passes[i]
			if pass.fixed==0 {continue}
			base:=pass.fixed-1+int(f.slot)
			write_stage(s,g,g,&p,pass.pictures[0],out[base:base+int(f.count)],s.vertices[f.start:f.start+f.count],nil,0)
		}
	}
	// Mixed groups need a second index range for the packed passes.
	// Allow a portal subview too, without accumulating space on reattach.
	s.max_indices+=2*extra-s.extra_indices
	s.extra_indices=2*extra
	reserve(&s.indices,s.max_indices)
	return out
}

// Convert the compact frame indices of mixed groups to packed slots.
// Reuse the exact triangles selected by patch_indices for this camera.
fixed_indices :: proc(s:^Scene,head,first,count:int) -> int {
	dest:=len(s.indices)
	non_zero_resize(&s.indices,dest+count)
	k,start:=first,u32(0)
	for i:=head;i>=0;i=s.faces[i].next {
		f:=&s.faces[i]
		for k<s.light_bounds[i].end_index {
			s.indices[dest+k-first]=s.indices[k]-start+f.slot
			k+=1
		}
		start+=f.count
	}
	return dest
}
