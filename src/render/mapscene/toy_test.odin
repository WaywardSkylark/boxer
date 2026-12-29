// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import engine "../../core"
import fs "../../files"
import "../md3"
import sh "../script"
import "../api"

@(test)
toy_views :: proc(t:^testing.T) {
	g:=Game{}
	s:=&g.scene
	defer destroy(s)
	prepare_sun(s)
	mesh:=Toy_Mesh{levels=3,mask=1}
	for &pair,i in mesh.parts {
		pair[0]=Part{count=u32(30-i*9)}
		pair[1]=Part{count=6}
	}
	s.toys.models[1]=mesh
	begin_frame(&g,0)
	body:=[1]api.Toy_Part{{model=1,axis={{1,0,0},{0,1,0},{0,0,2}}}}
	red,blue:=api.Color{1,0,0,1},api.Color{0,0,1,1}
	append(&s.spans,Span{world_view=true})
	testing.expect(t,draw_toy(&g,body[:],red,false)==.None)
	body[0].origin.x=20
	testing.expect(t,draw_toy(&g,body[:],blue,false)==.None)
	body[0].origin.x=400
	body[0].shadow_only=true
	testing.expect(t,draw_toy(&g,body[:],red,false)==.None)
	body[0].shadow_only=false
	body[0].origin.x=1500
	testing.expect(t,draw_toy(&g,body[:],blue,true)==.None)
	collect_toys(s,&Camera{})
	a:=&s.daylight
	testing.expect(t,len(a.casters)==3 && a.centre.x==200 && a.width>=640)
	testing.expect(t,len(a.draws)==1 && a.draws[0].part.count==36 && a.draws[0].count==3)
	testing.expect(t,len(s.toys.draws)==4 && len(s.copies.poses)==3)
	testing.expect(t,s.toys.draws[0].draw.count==2 && s.toys.draws[1].pane)
	testing.expect(t,s.toys.draws[2].hand && s.toys.draws[2].draw.part.count==30)
	testing.expect(t,s.copies.poses[0].origin.x==0 && s.copies.poses[0].light.ambient.x==1)
	testing.expect(t,s.copies.poses[1].origin.x==20 && s.copies.poses[1].light.ambient.z==1)
	_=clear_scene(&g)
	append(&s.spans,Span{world_view=true})
	testing.expect(t,draw_toy(&g,body[:],blue,false)==.None)
	collect_toys(s,&Camera{eye={540,0,0}})
	testing.expect(t,len(a.casters)==3 && a.centre.x==200)
	d:=s.toys.draws[4].draw
	testing.expect(t,d.span==1 && d.first==3 && d.part.count==12)
	begin_frame(&g,8)
	testing.expect(t,len(a.casters)==0 && len(s.toys.draws)==0 && !s.toys.cast_done)
}

@(test)
toy_ranges :: proc(t:^testing.T) {
	testing.expect(t,toy_detail({319,0,0},3,false)==0 && toy_detail({0,320,0},3,false)==1)
	testing.expect(t,toy_detail({0,0,960},3,false)==2 && toy_detail({0,0,960},1,false)==0)
	testing.expect(t,toy_material("pane_2")==.Pane && toy_material("chrome")==.Chrome)
}

@(test)
toy_face_paint :: proc(t:^testing.T) {
	points:=[3]md3.Point{{xyz={1,0,0}},{xyz={2,1,0}},{xyz={3,0,1}}}
	testing.expect(t,toy_material("face_1",points[:])==.Front_Face)
	testing.expect(t,toy_material("shell",points[:])==.Shell)
	points[2].xyz[0]=-1
	testing.expect(t,toy_material("face",points[:])==.Face)
	testing.expect(t,toy_material("face",points[2:])==.Face)
}

@(test)
toy_shell :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files}
	s:=&g.scene
	defer {destroy(s);delete(g.models)}
	md3.init_sines(&s.sines)
	mesh:=Mesh{name="unit.md3"}
	append(&g.models,&mesh)
	face:=md3.Surface{
		indices=[]i32{0,1,2},uv=[]md3.UV{{},{1,0},{0,1}},
		points=[]md3.Point{{},{xyz={0,64,0}},{xyz={0,0,64}}},
	}
	surfaces:=[3]md3.Surface{face,face,face}
	surfaces[0].name="shell"
	surfaces[1].name="brass"
	surfaces[2].name="pane"
	mesh.levels.count=1
	mesh.levels.models[0]={frames=[]md3.Frame{{}},surfaces=surfaces[:]}
	id,kind:=register_toy(&g,mesh.name)
	testing.expect(t,kind==.None && id==1)
	pair:=s.toys.models[id].parts[0]
	testing.expect(t,pair[0].count==3 && pair[1].first==3 && pair[1].count==6)
	testing.expect(t,s.modes[pair[0].mode].state&sh.DEPTH_WRITE!=0)
	testing.expect(t,s.modes[s.toys.far_wall].cull==.Back && s.modes[pair[1].mode].cull==.Front)
	depth:=s.modes[s.toys.depth]
	testing.expect(t,depth.cull==.Both && depth.state&(TOY_DEPTH|sh.DEPTH_WRITE)==TOY_DEPTH|sh.DEPTH_WRITE)
	testing.expect(t,s.copies.vertices[0].normal.w==f32(Toy_Material.Brass))
	testing.expect(t,s.copies.vertices[3].normal.w==f32(Toy_Material.Shell))
	testing.expect(t,s.copies.vertices[6].normal.w==f32(Toy_Material.Pane))
	_,_=register_toy(&g,mesh.name)
	testing.expect(t,len(s.copies.indices)==9)
}

@(test)
toy_map_light :: proc(t:^testing.T) {
	night:=night_settings(`{ _cones 1 } { _cone 1 origin "5 4 9" _aim "4 7 5" _radius 80 }`)
	testing.expect_value(t,toy_key(`{ _sun "3 -1 2" }`,&night),Vec{3,-1,2})
	for data in ([3]string{`{ _sun "0 0 0" }`,`{ _sun "5 4" }`,`{} { _sun "5 5 5" }`}) {
		testing.expect_value(t,toy_key(data,&night),Vec{1,-3,4})
	}
	testing.expect(t,toy_key("{}", &Night{}).z>0)
}
