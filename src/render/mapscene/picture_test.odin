// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import world "../../world"
import "../api"
import sh "../script"

@(test)
mirror_billboards :: proc(t:^testing.T) {
	r:=api.Refdef{view_axis={{1,0,0},{0,1,0},{0,0,1}},fov_x=90,fov_y=70}
	panel:=api.Entity{kind=.Portal_Surface,axis=r.view_axis}
	g:Game
	defer shutdown(&g)
	s:=&g.scene
	h,status:=register_shader(&g,"$whiteimage")
	testing.expect(t,status==.None && h>0)
	g.beam=h
	reserve(&s.indices,12)
	reserve(&s.scratch,4)
	reserve(&s.output,8)
	reserve(&s.batches,2)
	for mirror in ([2]bool{true,false}) {
		if !mirror {panel.old_origin.x=50}
		c:=portal_view(&r,&panel,{-1,0,0},0).camera
		e:=api.Entity{kind=.Sprite,radius=4,rotation=90,custom_shader=g.beam}
		effect(&g,&c,&e)
		// A quarter turn puts the horizontal sprite axis along camera up.
		sign:=f32(mirror ? -1 : 1)
		d:=s.scratch[1].pos-s.scratch[0].pos
		testing.expect(t,abs(world.dot(d,c.up)-sign*8)<0.001)
		deform(s.scratch[:],&sh.Deform{kind=.Sprite},&c,0)
		d=s.scratch[1].pos-s.scratch[0].pos
		testing.expect(t,abs(world.dot(d,c.right)-sign*8)<0.001)
	}
}

@(test)
rail_core_gradient :: proc(t:^testing.T) {
	g:Game
	defer shutdown(&g)
	s:=&g.scene
	h,_:=register_shader(&g,"$whiteimage")
	reserve(&s.indices,6)
	reserve(&s.scratch,4)
	reserve(&s.output,4)
	reserve(&s.batches,1)
	c:=camera({},1)
	e:=api.Entity{kind=.Rail_Core,custom_shader=h,old_origin={128,64,0},origin={128,-64,0},shader_rgba=255}
	effect(&g,&c,&e)
	// Only the first triangle contains the dim start corner. Both ends
	// of the shared diagonal must be at full intensity.
	dim:=0
	for index in s.indices {
		if s.scratch[index].color[0]==63 {dim+=1}
	}
	testing.expect(t,len(s.indices)==6 && dim==1)
	s.settings=defaults
	s.settings.core_width=11
	clear(&s.indices);clear(&s.batches);clear(&s.output)
	effect(&g,&c,&e)
	testing.expect(t,abs(s.scratch[0].pos.z)==11)
}

@(test)
overlay_after_frozen_view :: proc(t:^testing.T) {
	g:=Game{ready=true,config={width=640,height=480}}
	defer shutdown(&g)
	s:=&g.scene
	data:[dynamic]byte
	append(&data,"scroll { { map *white\n tcMod scroll 0.25 0\n } }")
	append(&s.library.files,data)
	sh.index_files(&s.library)
	h,_:=register_shader(&g,"scroll")
	reserve(&s.spans,2)
	reserve(&s.indices,6)
	reserve(&s.scratch,4)
	reserve(&s.output,4)
	reserve(&s.batches,1)
	r:=api.Refdef{width=640,height=480,fov_x=90,fov_y=70,flags=api.RDF_NOWORLDMODEL}
	for ms in ([2]i32{1000,2000}) {
		begin_frame(&g,ms)
		testing.expect(t,render_scene(&g,&r)==.None)
		testing.expect(t,draw_stretch_pic(&g,0,0,640,480,0,0,1,1,h)==.None)
		testing.expect(t,len(s.output)==4 && s.output[0].uv.x==f32(ms)/4000)
	}
}

@(test)
portal_miss_marks_once_per_view :: proc(t:^testing.T) {
	w:=world.World{nodes=[]world.Node{{children={-1,-1}}},planes=[]world.Plane{{normal={1,0,0}}},
		leaves=[]world.Leaf{{cluster= -1,area= -1}}}
	g:=Game{ready=true,portals=true,config={width=640,height=480}}
	defer shutdown(&g)
	s:=&g.scene
	s.w,s.cluster=&w,-2
	append(&s.leaf_order,0)
	reserve(&s.spans,2)
	r:=api.Refdef{width=640,height=480,fov_x=90,fov_y=70,view_axis={{1,0,0},{0,1,0},{0,0,1}}}
	for i in 1..=2 {
		r.area_mask[0]=byte(i)
		testing.expect(t,render_scene(&g,&r)==.None)
		testing.expect(t,s.stamp==u64(i) && s.area_mask[0]==byte(i))
	}
}

@(test)
detail_stages :: proc(t:^testing.T) {
	for off in ([2]bool{false,true}) {
		g:Game
		defer shutdown(&g)
		s:=&g.scene
		s.settings.no_detail=off
		data:[dynamic]byte
		append(&data,"panel { { map base } { detail map overlay blendFunc add } { map top blendFunc add } }")
		append(&s.library.files,data)
		sh.index_files(&s.library)
		w:=world.World{shaders=[]world.Shader{{}}}
		copy(w.shaders[0].name[:],"panel")
		s.w=&w
		i:=group(s,0,-1,-1)
		h,kind:=register_shader(&g,"panel")
		testing.expect(t,kind==.None && h!=0)
		for p in ([2]^sh.Shader{&s.groups[i].program,&material(&g,h).group.program}) {
			testing.expect(t,p.count==3-int(off) && p.stages[p.count-1].images[0]=="top")
		}
		testing.expect(t,len(s.sources)==3-int(off))
	}
}

@(test)
inspection_lines :: proc(t:^testing.T) {
	s:Scene
	defer destroy(&s)
	s.settings.tris,s.settings.normals=true,true
	append(&s.scratch,Vertex{pos={1,0,0},normal={0,0,1}},Vertex{pos={0,1,0}},Vertex{})
	append(&s.indices,0,1,2)
	mesh_lines(&s,0,3,nil)
	testing.expect(t,len(s.lines)==12 && s.lines[7].pos==Vec{1,0,2})
	reserve(&s.output,12);reserve(&s.indices,15);reserve(&s.batches,1)
	draw_lines(&s)
	testing.expect(t,len(s.batches)==1 && s.batches[0].count==12 && s.indices[14]==11)
	clear(&s.lines)
	p:=world.Patch{planes=[]world.Plane{
		{normal={0,0,1}},{normal={1,0,0},dist=1},{normal={-1,0,0},dist=1},
		{normal={0,1,0},dist=1},{normal={0,-1,0},dist=1},
	},facets=[]world.Facet{{surface=0,n=5}}}
	for i in 0..<4 do p.facets[0].border[i]=i+1
	patch_lines(&s,&p)
	testing.expect(t,len(s.lines)==8)
	for v in s.lines do testing.expect(t,abs(v.pos.x)==1 && abs(v.pos.y)==1 && v.pos.z==0)
}

@(test)
adjacent_pictures :: proc(t:^testing.T) {
	g:=Game{ready=true,config={width=640,height=480}}
	defer shutdown(&g)
	s:=&g.scene
	h,status:=register_shader(&g,"$whiteimage")
	testing.expect(t,status==.None && h>0)
	reserve(&s.spans,4)
	reserve(&s.indices,24)
	reserve(&s.output,16)
	reserve(&s.batches,4)
	s.settings.overbright=1
	begin_frame(&g,10)
	for i in 0..<4 {
		if i==2 {
			r:=api.Refdef{width=640,height=480,fov_x=90,fov_y=70,flags=api.RDF_NOWORLDMODEL}
			testing.expect(t,render_scene(&g,&r)==.None)
		}
		g.color={byte(10*i),100,255,byte(120+i)}
		testing.expect(t,draw_stretch_pic(&g,f32(i),5,2,4,0,1,1,0,h)==.None)
	}
	testing.expect(t,len(s.spans)==3 && len(s.batches)==2)
	for b,i in s.batches {
		testing.expect(t,b.first==u32(i*12) && b.count==12 && b.base==i32(i*8))
		for k,j in ([12]u32{0,1,2,0,2,3,4,5,6,4,6,7}) {
			testing.expect(t,s.indices[i*12+j]==k)
		}
	}
	for v,j in s.output {
		i:=j/4
		testing.expect_value(t,v.color,[4]byte{byte(5*i),50,127,byte(120+i)})
		if j%4==2 do testing.expect(t,v.pos==Vec{f32(i+2),9,0} && v.uv==UV{1,0})
	}
}
