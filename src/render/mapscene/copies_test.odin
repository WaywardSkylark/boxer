// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import "../api"
import "../md3"
import sh "../script"
import "../../world"

@(test)
static_detail_groups :: proc(t:^testing.T) {
	g:=Game{}
	s:=&g.scene
	defer {destroy(s);delete(g.models);delete(g.materials)}
	s.settings=defaults
	mat:=Material{}
	mat.group.program=sh.implicit("$whiteimage",-1)
	mat.group.passes[0].pictures[0]=WHITE
	append(&s.modes,Mode{state=sh.DEPTH_WRITE})
	append(&g.materials,&mat)
	mesh:=Mesh{name="test"}
	append(&g.models,&mesh)
	surface:=md3.Surface{
		shaders=[]md3.Shader{{index=1}},indices=[]i32{0,1,2},
		uv=[]md3.UV{{},{1,0},{0,1}},points=[]md3.Point{{},{xyz={0,64,0}},{xyz={0,0,64}}},
	}
	mesh.levels.count=2
	frames:=[]md3.Frame{{bounds={{-1,-1,-1},{1,1,1}}}}
	mesh.levels.models[0]={frames=frames,surfaces=[]md3.Surface{surface,surface}}
	mesh.levels.models[1]={frames=frames,surfaces=[]md3.Surface{surface}}
	store:=&s.copies
	// An unsupported second level must not leave a half-prepared model.
	mesh.levels.models[1].frames=nil
	for _ in 0..<2 do testing.expect(t,!prepare_copies(&g,1))
	testing.expect(t,len(store.warned)==1 && len(store.vertices)==0 && len(store.indices)==0 && len(s.modes)==1)
	mesh.levels.models[1].frames=frames
	mat.group.program.stages[0].rgb=.Wave
	testing.expect(t,!prepare_copies(&g,1))
	mat.group.program.stages[0].rgb=.Diffuse
	testing.expect(t,prepare_copies(&g,1) && prepare_copies(&g,1))
	testing.expect(t,len(store.parts)==2 && store.parts[0].count==6 && store.parts[1].count==3)
	testing.expect(t,len(store.vertices)==9 && store.indices[3]==3 && store.vertices[0].normal.w==1)
	poses:=make([]Instance,4)
	defer delete(poses)
	groups:=make([]Copies,1)
	defer delete(groups)
	groups[0]={1,0,4}
	poses[0]={at={10,0,0},turn=1}
	poses[1]={at={11,0,0},turn=1}
	poses[2]={at={500,0,0},turn=1}
	poses[3]={at={10,200,0},turn=1}
	c:=view_camera(&api.Refdef{view_axis={{1,0,0},{0,1,0},{0,0,1}},fov_x=90,fov_y=90})
	for frame in 0..<2 {
		begin_frame(&g,i32(frame))
		append(&s.spans,Span{world_view=true})
		testing.expect(t,draw_copies(&g,poses,groups))
		collect_copies(&g,&c)
		_=clear_scene(&g)
		testing.expect(t,len(store.places)==0 && len(store.poses)==3 && len(store.draws)==2)
		if len(store.draws)!=2 do return
		testing.expect(t,store.draws[0].first==0 && store.draws[0].count==u32(2-frame))
		testing.expect(t,store.draws[1].first==u32(2-frame) && store.draws[1].count==u32(1+frame))
		if frame==1 do testing.expect(t,store.poses[0].axis[0].x== -1)
		poses[1].at.x=800
		poses[0].turn=quaternion(x=f32(0),y=f32(0),z=f32(1),w=f32(0))
	}
	for invalid in ([]Copies{{1,-1,4},{1,0,5},{1,0,3},{1,0,-1},{2,0,4}}) {
		groups[0]=invalid
		testing.expect(t,!draw_copies(&g,poses,groups) && len(store.groups)==0)
	}
	groups[0]={1,0,4}
	poses[0].turn=0
	testing.expect(t,!draw_copies(&g,poses,groups))
}

@(test)
inline_copies :: proc(t:^testing.T) {
	g:=Game{}
	s:=&g.scene
	defer {destroy(s);delete(g.models)}
	m:=Mesh{name="*1",inline_id=1}
	append(&g.models,&m)
	g.bsp.models=[]world.Model{{},{surfaces=1}}
	g.bsp.surfaces=[]world.Surface{{indices=3,fog= -1}}
	g.bsp.indices=[]i32{0,1,2}
	s.faces=make([]Face,1)
	s.faces[0].count=3
	append(&s.vertices,Vertex{color={22,44,88,255}},Vertex{},Vertex{})
	append(&s.modes,Mode{state=sh.DEPTH_WRITE})
	append(&s.groups,Group{program=sh.implicit("$whiteimage",-3)})
	testing.expect(t,prepare_copies(&g,1))
	if len(s.copies.vertices)>0 {
		testing.expect(t,s.copies.vertices[0].v.color==s.vertices[0].color)
		testing.expect(t,s.copies.vertices[0].normal.w==0)
	}
}
