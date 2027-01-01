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

@(test)
empty_copy_groups :: proc(t:^testing.T) {
	g:=Game{}
	s:=&g.scene
	defer {destroy(s);delete(g.models)}
	mesh:=Mesh{name="box",inline_id=1}
	g.bsp.models=[]world.Model{{},{bounds={{-1,-1,-1},{1,1,1}}}}
	store:=&s.copies
	for i in 0..<3 {
		append(&g.models,&mesh)
		append(&store.parts,Part{first=u32(3*i),count=3})
		m:Copy_Model
		m.details[0]={first=i,count=1}
		store.models[api.Handle(i+1)]=m
	}
	groups:=make([]Copies,3)
	defer delete(groups)
	for &group,i in groups do group.model=api.Handle(i+1)
	places:=make([]Instance,1)
	defer delete(places)
	places[0]={at={10,0,0},turn=1}
	c:=view_camera(&api.Refdef{view_axis={{1,0,0},{0,1,0},{0,0,1}},fov_x=90,fov_y=90})
	// The same three handles stay in the list as the middle model appears and disappears.
	for count,frame in ([3]int{0,1,0}) {
		begin_frame(&g,i32(frame))
		append(&s.spans,Span{world_view=true})
		groups[1].count=count
		groups[2].first=count
		testing.expect(t,draw_copies(&g,places[:count],groups))
		collect_copies(&g,&c)
		testing.expect(t,len(store.draws)==count && len(store.poses)==count)
		if len(store.draws)==1 do testing.expect(t,store.draws[0].part.first==3)
	}
	begin_frame(&g,3)
	testing.expect(t,draw_copies(&g,nil,nil))
	for invalid in ([]Copies{{4,0,0},{2,0,0},{1,0,0},{3,1,0},{3,0,-1}}) {
		groups[2]=invalid
		testing.expect(t,!draw_copies(&g,nil,groups) && len(store.groups)==0)
	}
}

@(test)
caster_before_camera_cull :: proc(t:^testing.T) {
	g:=Game{}
	s:=&g.scene
	defer {destroy(s);delete(g.entities);delete(g.models)}
	mesh:Mesh
	append(&g.models,&mesh)
	a:=&s.daylight
	a.part=1
	a.width=640
	a.direction={0.3,0,1}
	append(&s.copies.parts,Part{count=36})
	s.copies.models[1]=Copy_Model{}
	m:=s.copies.models[1]
	m.details[0].count=1
	s.copies.models[1]=m
	prepare_sun(s)
	reserve(&g.entities,4)
	begin_frame(&g,0)
	append(&s.spans,Span{world_view=true})
	a.mode=2
	// Cab hidden in first person still shadows the road.
	append(&g.entities,api.Entity{model=1,renderfx=api.RF_THIRD_PERSON,origin={-50,0,0}})
	append(&g.entities,api.Entity{model=1,origin={12,0,0},custom_shader=2,shader_rgba={0,255,0,255}})
	append(&g.entities,api.Entity{model=1,origin={2000,0,0}})
	scaled_parts(&g)
	testing.expect(t,len(s.copies.poses)==2 && len(a.casters)==2 && len(a.draws)==1)
	testing.expect(t,s.copies.poses[0].light.ambient.y<0 && s.copies.poses[0].light.directed==Vec{0,1,0})
	testing.expect(t,s.copies.poses[1].light.ambient.y==0)
	testing.expect(t,s.copies.poses[0].origin.x==12 && a.casters[0].origin.x== -50)
	begin_frame(&g,1)
	testing.expect(t,a.mode==0 && len(a.draws)==0 && len(a.casters)==0)
	// A roof blocks the direct beam, leaving the cab in fill light.
	a.mode=2
	a.covered=true
	append(&s.spans,Span{world_view=true})
	append(&g.entities,api.Entity{model=1})
	scaled_parts(&g)
	testing.expect(t,len(a.casters)==0 && len(s.copies.poses)==1 && s.copies.poses[0].light.ambient.x<0)
}

@(test)
mixed_copies :: proc(t:^testing.T) {
	g:=Game{}
	s:=&g.scene
	defer {destroy(s);delete(g.models);delete(g.materials)}
	s.settings=defaults
	md3.init_sines(&s.sines)
	surface:=md3.Surface{
		shaders=[]md3.Shader{{index=1}},indices=[]i32{0,1,2},
		uv=[]md3.UV{{},{1,0},{0,1}},points=[]md3.Point{{},{xyz={0,64,0}},{xyz={0,0,64}}},
	}
	glass:=surface
	glass.shaders=[]md3.Shader{{index=2}}
	mesh:=Mesh{name="mixed"}
	mesh.levels.count=1
	mesh.levels.models[0]={frames=[]md3.Frame{{bounds={{-1,-1,-1},{1,1,1}}}},surfaces=[]md3.Surface{glass,surface}}
	append(&g.models,&mesh)
	solid:=Material{}
	solid.group.program=sh.implicit("$whiteimage",-1)
	solid.group.passes[0].pictures[0]=WHITE
	append(&s.modes,Mode{state=sh.DEPTH_WRITE})
	window:=solid
	window.group.program.sort=9
	window.group.program.stages[0].state=0x65|FINISH
	window.group.passes[0].finish=2<<16
	append(&g.materials,&solid,&window)
	window.group.program.stages[0].rgb=.Wave
	testing.expect(t,!prepare_copies(&g,1))
	window.group.program.stages[0].rgb=.Diffuse
	solid.group.program.stages[0].rgb=.Wave
	testing.expect(t,!prepare_copies(&g,1) && len(s.copies.panes)==0)
	solid.group.program.stages[0].rgb=.Diffuse
	testing.expect(t,prepare_copies(&g,1))
	reserve(&s.output,16)
	reserve(&s.indices,16)
	reserve(&s.batches,4)
	places:=make([]Instance,3)
	defer delete(places)
	places[0]={at={10,0,0},turn=1}
	places[1]={at={11,0,0},turn=1}
	places[2]={at={10,200,0},turn=1}
	groups:=make([]Copies,1)
	defer delete(groups)
	groups[0]={1,0,3}
	c:=view_camera(&api.Refdef{view_axis={{1,0,0},{0,1,0},{0,0,1}},fov_x=90,fov_y=90})
	append(&s.spans,Span{world_view=true})
	testing.expect(t,draw_copies(&g,places,groups))
	collect_copies(&g,&c)
	testing.expect(t,len(s.copies.draws)==1 && s.copies.draws[0].count==2)
	testing.expect(t,len(s.batches)==2 && len(s.output)==6 && len(s.indices)==6)
	for b,i in s.batches {
		testing.expect(t,b.sort==9 && s.output[i*3].pos==places[i].at)
		light:=s.copies.poses[i].light
		colour:=light.ambient+light.directed*max(0,light.direction.z)
		testing.expect(t,abs(f32(s.output[i*3].color.a)-min(255,max(colour.x,colour.y,colour.z)))<2)
	}
}

// A caster counts by the sun's own box: its whole size, not where its origin lies.
@(test)
sun_box :: proc(t:^testing.T) {
	a:=Sun{width=640,direction={0,0,1},centre={1000,0,0}}
	axes:=sun_axes(&a)
	testing.expect(t,in_sun(&a,&axes,{1000,300,600},0) && !in_sun(&a,&axes,{1000,330,0},0))
	testing.expect(t,in_sun(&a,&axes,{1000,1200,0},900) && !in_sun(&a,&axes,{1000,1300,0},900))
	testing.expect(t,!in_sun(&a,&axes,{1000,0,700},10))
}

// Places in runs of 32: whatever the eye sees one by one is there, and a run behind it costs one question.
@(test)
copies_in_runs :: proc(t:^testing.T) {
	g:=Game{}
	s:=&g.scene
	defer {destroy(s);delete(g.models)}
	mesh:=Mesh{name="box",inline_id=1}
	g.bsp.models=[]world.Model{{},{bounds={{-20,-20,-20},{20,20,20}}}}
	append(&g.models,&mesh)
	append(&s.copies.parts,Part{count=3})
	m:Copy_Model
	m.details[0].count=1
	s.copies.models[1]=m
	places:[200]Instance
	for &p,i in places do p={at={f32(i%32)*9-140,f32(i/32)*300-900,0},turn=1}
	for yaw in 0..<24 {
		c:=camera(View{yaw=f32(yaw)*15},1)
		counts:[2]int
		for all,k in ([2]bool{false,true}) {
			begin_frame(&g,0)
			append(&s.spans,Span{world_view=true})
			c.all=all
			testing.expect(t,draw_copies(&g,places[:],{{1,0,len(places)}}))
			collect_copies(&g,&c)
			counts[k]=len(s.copies.poses)
			if !all do testing.expect(t,s.tally[.Groups].tested==7 && s.tally[.Things].tested<200)
		}
		single:=0
		c.all=false
		for &p in places do if !outside_model(&c,&api.Entity{origin=p.at,axis={{1,0,0},{0,1,0},{0,0,1}}},g.bsp.models[1].bounds) do single+=1
		testing.expect(t,counts[0]==single && counts[1]==200)
	}
}
