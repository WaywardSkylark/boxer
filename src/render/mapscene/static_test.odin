// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import "../api"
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

@(test)
resident_ranges :: proc(t:^testing.T) {
	w:=world.World{models=[]world.Model{{surfaces=3}},indices=[]i32{0,1,2},
		surfaces=[]world.Surface{{kind=3,indices=3},{kind=3,indices=3},{kind=3,indices=3}},
		leaf_surfaces=[]i32{2,0,2,1},leaves=[]world.Leaf{{surfaces=4}}}
	s:=Scene{w=&w}
	defer destroy(&s)
	s.faces=make([]Face,3)
	for &f,i in s.faces {f.slot=u32(3*i);f.next= -1}
	append(&s.leaf_order,0)
	append(&s.groups,Group{fixed_count=1,fog_mode= -1})
	g:=&s.groups[0]
	g.program.count=1
	g.program.sort=3
	g.passes[0].fixed=1
	data:=pack_indices(&s)
	defer delete(data)
	testing.expect(t,len(data)==9)
	for x,j in ([9]u32{6,7,8,0,1,2,3,4,5}) do testing.expect(t,data[j]==x)
	reserve(&s.batches,3)
	s.faces[2].next=0
	testing.expect(t,resident_group(&s,g,2))
	testing.expect(t,len(s.batches)==1 && s.batches[0].resident && s.batches[0].count==6)
	clear(&s.batches)
	s.faces[2].next=1
	testing.expect(t,resident_group(&s,g,2))
	testing.expect(t,len(s.batches)==2 && s.batches[1].first==6)
	// A second camera sees different leaves. Keep the original buffer and
	// fall back for the group if a hole would cost another draw.
	w.visibility=[]byte{1}
	visible:=pack_indices(&s)
	defer delete(visible)
	testing.expect(t,len(visible)==len(data))
	for x,j in visible do testing.expect(t,data[j]==x)
	clear(&s.batches)
	testing.expect(t,!resident_group(&s,g,2) && len(s.batches)==0)
	s.faces[2].next= -1
	testing.expect(t,resident_group(&s,g,2))
	testing.expect(t,resident_group(&s,g,1))
	testing.expect(t,len(s.batches)==2 && s.batches[0].first==0 && s.batches[1].first==6)
	s.read_depth=true
	testing.expect(t,!resident_group(&s,g,2))
}

@(test)
distant_depth :: proc(t:^testing.T) {
	r:=api.Refdef{fov_x=90,fov_y=65,view_axis={{1,0,0},{0,1,0},{0,0,1}}}
	for step in 0..<256 {
		r.view_origin.x=f32(step)*0.125
		c:=view_camera(&r,4,true)
		z:=c.transform[2,3]
		testing.expect(t,z==4 && c.transform[2,0]==0 && c.transform[3,0]==1)
		d:=f32(65000)+c.transform[3,3]
		testing.expect(t,z/d>z/(d+0.125) && z/d>0)
	}
}

@(test)
inline_visibility :: proc(t:^testing.T) {
	e:=api.Entity{origin={10,20,0},axis={{1,0,0},{0,1,0},{0,0,1}}}
	c:=camera(View{},1)
	b:=world.Bounds{{-15,-1,-1},{1,1,1}}
	testing.expect(t,outside_model(&c,&e,b))
	e.axis={{0,1,0},{-1,0,0},{0,0,1}}
	testing.expect(t,!outside_model(&c,&e,b))
}

@(test)
reverse_exit_plane :: proc(t:^testing.T) {
	r:=api.Refdef{view_origin={-10,2,5},view_axis={{1,0,0},{0,1,0},{0,0,1}},fov_x=90,fov_y=75}
	e:=api.Entity{kind=.Portal_Surface,axis=r.view_axis}
	for mirror in ([2]bool{true,false}) {
		if !mirror do e.old_origin={100,0,0}
		f:=portal_view(&r,&e,{-1,0,0},0).camera
		b:=portal_view(&r,&e,{-1,0,0},0,4,true).camera
		testing.expect(t,f.mirror==mirror && b.mirror==mirror)
		for i in 0..<4 {
			testing.expect(t,b.transform[3,i]==f.transform[3,i])
			testing.expect(t,b.transform[2,i]==f.transform[3,i]-f.transform[2,i])
		}
	}
}

@(test)
unfogged_water :: proc(t:^testing.T) {
	w:=world.World{models=[]world.Model{{surfaces=1}},surfaces=[]world.Surface{{}}}
	s:=Scene{w=&w}
	defer destroy(&s)
	s.faces=make([]Face,1)
	s.faces[0]={picture=0,count=1}
	append(&s.vertices,Vertex{uv={0.25,0.75}})
	append(&s.groups,Group{fog= -1,fog_mode= -1})
	g:=&s.groups[0]
	g.program.count=1
	g.program.sort=9
	p:=&g.program.stages[0]
	p^={tc=.Texture,rgb=.Identity,alpha=.Const,color={255,255,255,127},adjust=.Alpha}
	g.passes[0].pictures[0]=WHITE
	check :: proc(t:^testing.T,s:^Scene,want:int) {
		out:=pack_world(s)
		defer delete(out)
		testing.expect(t,len(out)==want)
		if len(out)>0 {
			testing.expect(t,out[0].uv==s.vertices[0].uv && out[0].color[3]==127)
		}
	}
	check(t,&s,0)
	s.pack_unfogged=true
	check(t,&s,1)
	g.fog=0
	check(t,&s,0)
	g.fog= -1
	p.alpha=.Wave
	check(t,&s,0)
}
