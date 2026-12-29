// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import sh "../script"

// Only world passes with invariant vertex inputs can be baked. A remap
// is checked at draw time, including remaps to another baked material.
fixed_stage :: proc(p:^sh.Stage,unfogged:=false) -> bool {
	if p.video || p.animation>1 || (!unfogged && p.adjust!=.None) {return false}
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
	bent:=make([]bool,len(s.groups))
	defer delete(bent)
	for i in first..<last do if j:=s.faces[i].picture;j>=0 && s.w.surfaces[i].kind!=1 do bent[j]=true
	total:=0
	for &g,j in s.groups {
		program:=&g.program
		g.fixed_count=0
		g.page,g.curved=0,0
		if counts[j]<=0 || program.sort==1 || program.deform_count!=0 {continue}
		for &p,i in program.stages[:program.count] {
			g.passes[i].fixed=0
			// Blending selects a fog adjustment even on clear water.
			// write_stage only applies it to surfaces inside a fog volume.
			if !fixed_stage(&p,s.pack_unfogged && g.fog<0) {continue}
			g.passes[i].fixed=total+1
			total+=counts[j]
			g.fixed_count+=1
		}
		g.page=page_mode(s,&g)
		if bent[j] do g.curved=curved_mode(s,&g)
		if g.curved!=0 {
			g.normals=total-(g.passes[0].fixed-1)
			total+=counts[j]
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
		if g.curved!=0 {
			base:=g.passes[0].fixed-1+g.normals+int(f.slot)
			for &v,k in s.vertices[f.start:f.start+f.count] do out[base+k].pos=v.normal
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

fixed_look :: proc(g:^Group,i:int)->(mode:int,finish:u64) {
	pass:=&g.passes[i]
	if i==0 && g.curved!=0 do return g.curved,curved_finish(pass.finish,g.normals)
	return pass.mode,pass.finish
}

Index_Range :: struct { first,count:u32 }

// Store triangle lists in mark order within each material. Both cameras
// can use the same indices even when their visible leaves differ.
pack_indices :: proc(s:^Scene)->[]u32 {
	delete(s.index_ranges)
	s.index_ranges=nil
	w:=s.w
	if w==nil || len(s.models)>0 || len(w.models)==0 {return nil}
	offsets:=make([]u32,len(s.groups))
	defer delete(offsets)
	ranges:=make([]Index_Range,len(s.faces))
	model:=w.models[0]
	for i in model.first_surface..<model.first_surface+model.surfaces {
		f:=&s.faces[i]
		if f.picture<0 || w.surfaces[i].kind!=3 {continue}
		g:=&s.groups[f.picture]
		if (g.page==0 && (g.fixed_count!=1 || g.program.count!=1)) || g.fog_mode>=0 || g.program.sort!=3 {continue}
		ranges[i].count=u32(w.surfaces[i].indices)
		offsets[f.picture]+=ranges[i].count
	}
	total:=u32(0)
	for &at in offsets {n:=at;at=total;total+=n}
	if total==0 {delete(ranges);return nil}
	s.index_ranges=ranges
	list:=make([]u32,int(total))
	seen:=make([]bool,len(s.faces))
	defer delete(seen)
	for l in s.leaf_order {
		leaf:=&w.leaves[l]
		for i in w.leaf_surfaces[leaf.first_surface:leaf.first_surface+leaf.surfaces] {
			if ranges[i].count==0 || seen[i] {continue}
			seen[i]=true
			f:=&s.faces[i]
			surf:=&w.surfaces[i]
			at:=offsets[f.picture]
			ranges[i].first=at
			for n,j in w.indices[surf.first_index:surf.first_index+surf.indices] do list[int(at)+j]=f.slot+u32(n)
			offsets[f.picture]+=u32(surf.indices)
		}
	}
	return list
}

resident_group :: proc(s:^Scene,g:^Group,head:int)->bool {
	if g.page!=0 && !show_page(s) {return false}
	if s.read_depth || len(s.lights)!=0 || s.index_ranges[head].count==0 {return false}
	pass:=&g.passes[0]
	begin:=len(s.batches)
	for i:=head;i>=0;i=s.faces[i].next {
		span:=s.index_ranges[i]
		if span.count==0 {resize(&s.batches,begin);return false}
		if len(s.batches)>begin {
			b:=&s.batches[len(s.batches)-1]
			if b.first+b.count==span.first {b.count+=span.count;continue}
			// A PVS can scatter one material across many disjoint ranges.
			// Keep the original single draw in that case.
			if s.w.visibility!=nil {resize(&s.batches,begin);return false}
		}
		if len(s.batches)==cap(s.batches) {resize(&s.batches,begin);return false}
		if g.page!=0 {
			append(&s.batches,page_batch(s,g,head,span.first,span.count,true))
			continue
		}
		look,finish:=fixed_look(g,0)
		append(&s.batches,Batch{picture=pass.pictures[0],first=span.first,count=span.count,
			mode=look,base=i32(pass.fixed-1),sort=g.program.sort,shader_order=g.shader_order,fixed=true,resident=true,finish=finish})
	}
	return true
}
