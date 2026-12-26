// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import sh "../script"
import world "../../world"

@(test)
fixed_inputs :: proc(t:^testing.T) {
	for p in ([]sh.Stage{{rgb=.Wave},{alpha=.Portal},{tc=.Environment},{alpha=.Specular},
	                    {rgb=.Entity},{alpha=.Wave},{animation=2},{adjust=.RGB},{video=true}}) {
		stage:=p
		testing.expect(t,!fixed_stage(&stage))
	}
	p:=sh.Stage{rgb=.Vertex,tc=.Lightmap,mod_count=1}
	for kind in sh.Mod_Type {
		p.mods[0].kind=kind
		testing.expect(t,fixed_stage(&p)==(kind==.Scale || kind==.Transform))
	}
}

@(test)
fixed_world_order :: proc(t:^testing.T) {
	w:=world.World{models=[]world.Model{{surfaces=3}},indices=[]i32{0,1,2},
	               surfaces=[]world.Surface{{indices=3},{indices=3},{indices=3}}}
	s:=Scene{w=&w,tile_count=2,max_indices=9}
	defer destroy(&s)
	s.faces=make([]Face,3)
	s.light_bounds=make([]Light_Bounds,3)
	reserve(&s.output,128)
	reserve(&s.batches,8)
	reserve(&s.indices,128)
	for &f,i in s.faces {
		f={start=u32(i*3),count=3,next= -1}
		for j in 0..<3 {
			append(&s.vertices,Vertex{pos={f32(i),f32(j),0},lm={0.5,1},tile=i,color={3,4,5,255}})
		}
	}
	// Skip a face in the middle and visit the last one first.
	s.faces[2].next=0
	append(&s.groups,Group{fog= -1,fog_mode= -1})
	g:=&s.groups[0]
	g.program.count=2
	g.program.stages[0]={tc=.Lightmap,rgb=.Identity}
	g.passes[0].pictures[0]=ATLAS
	g.program.stages[1]={tc=.Texture,rgb=.Vertex}
	c:Camera
	s.lights=[]Light{{radius=100,color={1,1,1}}}
	s.light_left=64
	emit(&s,&c,g,2)
	baseline:=s.output
	defer delete(baseline)
	s.output=nil
	reserve(&s.output,128)
	clear(&s.batches)
	clear(&s.indices)
	fixed:=pack_world(&s)
	defer delete(fixed)
	testing.expect(t,len(fixed)==18)
	s.light_left=64
	emit(&s,&c,g,2)
	testing.expect(t,len(s.scratch)==0 && len(s.batches)==3 && len(s.output)==6)
	for b,i in s.batches {
		testing.expect(t,b.fixed==(i<2))
		for index,k in s.indices[b.first:b.first+b.count] {
			v:=int(b.base)+int(index)
			actual:=b.fixed ? fixed[v] : s.output[v]
			testing.expect(t,actual==baseline[6*i+k])
		}
	}
	// A changed shader must never read another group's vertex slots.
	clear(&s.batches)
	clear(&s.indices)
	clear(&s.output)
	other:=g^
	g.remap=&other
	emit(&s,&c,g,2)
	testing.expect(t,!s.batches[0].fixed && !s.batches[1].fixed)
	g.remap=nil
	clear(&s.batches)
	clear(&s.indices)
	clear(&s.output)
	g.program.stages[1].alpha=.Portal
	mixed:=pack_world(&s)
	defer delete(mixed)
	emit(&s,&c,g,2)
	testing.expect(t,len(mixed)==9 && s.batches[0].fixed && !s.batches[1].fixed)
	testing.expect(t,s.indices[s.batches[0].first]==6 && s.indices[s.batches[1].first]==0)
	// Reattaching a level must discard a stale classification.
	w.models[0].surfaces=2
	w.leaf_surfaces=[]i32{2}
	repacked:=pack_world(&s)
	defer delete(repacked)
	testing.expect(t,len(repacked)==0 && g.fixed_count==0 && s.max_indices==9)
}
