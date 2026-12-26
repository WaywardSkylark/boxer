// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import engine "../../core"
import fs "../../files"
import world "../../world"
import "../api"
import md3 "../md3"
import sh "../script"

@(test)
scene_calls :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files,config={width=640,height=480}}
	defer shutdown(&g)
	api_table:=calls(&g)
	cfg:api.Config
	testing.expect(t,api_table.begin_level(&g,&cfg)==.None)
	id,k:=api_table.register_shader_no_mip(&g,"$whiteimage")
	testing.expect(t,id!=0 && k==.None)
	testing.expect(t,api_table.end_level(&g)==.None)
	begin_frame(&g,100)
	r:=api.Refdef{width=640,height=480,view_axis={{1,0,0},{0,1,0},{0,0,1}},flags=api.RDF_NOWORLDMODEL,fov_x=90,fov_y=70}
	e:=api.Entity{origin={100,0,0},old_origin={100,120,0},radius=8,custom_shader=id,shader_rgba=255}
	for kind in ([5]api.Entity_Type{.Sprite,.Beam,.Rail_Core,.Rail_Rings,.Lightning}) {
		e.kind=kind
		testing.expect(t,api_table.add_entity(&g,&e)==.None)
	}
	p:[4]api.Poly_Vertex
	testing.expect(t,api_table.add_polys(&g,id,4,p[:])==.None)
	testing.expect(t,api_table.render_scene(&g,&r)==.None)
	testing.expect(t,len(g.scene.batches)==6 && len(g.scene.output)==60)
	testing.expect(t,len(g.entities)==0)
	color:=api.Color{1,0.5,0,1}
	_=api_table.set_color(&g,&color)
	_=api_table.draw_stretch_pic(&g,4,8,10,20,0,0,1,1,id)
	testing.expect(t,len(g.scene.spans)==2 && g.scene.output[len(g.scene.output)-1].color[1]==127)
	_=api_table.set_color(&g,nil)
	testing.expect(t,g.color[1]==255)
	begin_frame(&g,101)
	testing.expect(t,len(g.scene.batches)==0 && len(g.scene.indices)==0)
	for reverse in ([2]bool{false,true}) {
		g.scene.reverse_depth=reverse
		begin_frame(&g,102)
		testing.expect(t,api_table.render_scene(&g,&r)==.None)
		for _ in 0..<2 {
			testing.expect(t,api_table.draw_stretch_pic(&g,4,8,10,20,0,0,1,1,id)==.None)
		}
		testing.expect(t,len(g.scene.spans)==2 && len(g.scene.output)==8)
		view:=g.scene.spans[1]
		for v in g.scene.output {
			clip:=view.camera.transform*[4]f32{v.pos.x,v.pos.y,v.pos.z,1}
			testing.expect(t,clip.z==f32(reverse ? 1 : 0) && clip.w==1)
		}
	}
}

@(test)
mark_capacity :: proc(t:^testing.T) {
	out:[3]Vec
	frag:[1]api.Fragment
	m:=Mark{box={{-2,-2,-2},{2,2,2}},points=out[:2],fragments=frag[:]}
	add_fragment(&m,{0,0,0},{1,0,0},{1,1,0})
	testing.expect(t,m.count==0)
	m.points=out[:]
	add_fragment(&m,{0,0,0},{1,0,0},{1,1,0})
	testing.expect(t,m.count==1 && frag[0].num_points==3)
}

@(test)
reflections_and_shadow_plane :: proc(t:^testing.T) {
	r:=api.Refdef{view_origin={-10,2,5},view_axis={{1,0,0},{0,1,0},{0,0,1}},fov_x=90,fov_y=75}
	e:=api.Entity{kind=.Portal_Surface}
	p:=portal_view(&r,&e,{-1,0,0},0)
	testing.expect(t,p.camera.mirror && p.camera.eye==Vec{10,2,5} && p.camera.forward.x== -1)
	e.old_origin={100,0,0}
	e.axis=r.view_axis
	p=portal_view(&r,&e,{-1,0,0},0)
	testing.expect(t,!p.camera.mirror && p.pvs==e.old_origin)
	e.origin.z=10
	e.shadow_plane=2
	input:=Inputs{entity=&e,light={direction={1,0,0}}}
	v:=projected({0,0,3},&input)
	testing.expect(t,global_point(&e,v).z==2)
}

@(test)
late_registration :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files}
	defer shutdown(&g)
	cfg:api.Config
	_=begin_level(&g,&cfg)
	_=end_level(&g)
	old:=len(g.scene.modes)
	id,k:=register_material(&g,"$whiteimage",-1,true)
	testing.expect(t,id!=0 && k==.None && len(g.scene.modes)>old)
	for i in 0..<2 {
		h,_:=register_model(&g,"missing.md3")
		b,_:=register_skin(&g,"none.skin")
		p,_:=register_shader(&g,"absent")
		testing.expect(t,h==0 && b==0 && p==0)
	}
	for names in g.missing[:3] do testing.expect(t,len(names)==1)
}

@(test)
view_order_and_limits :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files,config={width=320,height=200}}
	defer shutdown(&g)
	cfg:api.Config
	_=begin_level(&g,&cfg)
	a,_:=register_material(&g,"$whiteimage",-1,true)
	b,_:=register_material(&g,"$whiteimage",-4,true)
	_=end_level(&g)
	begin_frame(&g,0)
	e:=api.Entity{kind=.Sprite,custom_shader=b,radius=2}
	_=add_entity(&g,&e)
	e.custom_shader=a
	e.renderfx=api.RF_DEPTHHACK
	_=add_entity(&g,&e)
	r:=api.Refdef{width=320,height=200,fov_x=90,fov_y=60,flags=api.RDF_NOWORLDMODEL}
	_=render_scene(&g,&r)
	testing.expect(t,len(g.scene.batches)==2 && g.scene.batches[0].weapon && !g.scene.batches[1].weapon)
	for i in 0..<cap(g.entities)+2 do _=add_entity(&g,&e)
	testing.expect(t,g.scene.dropped==2)
}

@(test)
scratch_images :: proc(t:^testing.T) {
	err:engine.Errors
	files:=fs.System{errors=&err}
	g:=Game{files=&files}
	defer shutdown(&g)
	rgba: [16]byte
	rgba[0]=42
	id,kind:=video_frame(&g,15,"video/test.roq",2,2,rgba[:])
	testing.expect(t,id!=0 && kind==.None)
	rgba[0]=1
	testing.expect(t,g.video[15].pixels[0]==42)
	next,_:=video_frame(&g,15,"test.roq",1,1,rgba[:4])
	testing.expect(t,id==next && len(g.materials)==1 && g.video[15].pixels[0]==1)
	_,bad_slot:=video_frame(&g,16,"",1,1,rgba[:4])
	testing.expect(t,bad_slot==.Drop)
}

@(test)
hud_sun :: proc(t:^testing.T) {
	s:Scene
	e:=api.Entity{axis={{1,0,0},{0,1,0},{0,0,1}}}
	p:sh.Shader
	testing.expect(t,sh.parse("{ q3map_sun 1 1 1 80 90 0\n { map sky } }",&p))
	set_sun(&s,&p)
	input:=entity_inputs(&s,&e,nil,true)
	testing.expect(t,input.light.direction.y>0.9999 && input.light.ambient.x==182 && input.light.directed.y==150)
}

@(test)
hud_white :: proc(t:^testing.T) {
	s:Scene
	defer destroy(&s)
	g:Group
	p:=&g.program
	testing.expect(t,sh.parse("{ { map *white blendfunc blend rgbgen vertex } }",p))
	sh.finish(p)
	register(&s,p,&g,false)
	testing.expect(t,g.passes[0].pictures[0]==WHITE && len(s.sources)==0)
	v:=Vertex{color={0,255,0,255}}
	c:Camera
	testing.expect(t,shade(p,&p.stages[0],&v,&c,0)==v.color)
}

@(test)
model_frustum :: proc(t:^testing.T) {
	c:=camera({},1)
	e:=api.Entity{origin={10,13,0},axis={{1,0,0},{0,1,0},{0,0,1}}}
	a:=md3.Frame{bounds={{-1,-1,-1},{1,1,1}}}
	b:=md3.Frame{bounds={{-1,-4,-1},{1,1,1}}}
	testing.expect(t,!mesh_visible(&c,&e,&a,&a))
	testing.expect(t,mesh_visible(&c,&e,&a,&b))
	e.axis[1].y=4
	testing.expect(t,mesh_visible(&c,&e,&a,&a))
	e.origin={1,0,0}
	testing.expect(t,mesh_visible(&c,&e,&a,&a))
}

@(test)
projection_material :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files}
	defer shutdown(&g)
	cfg:api.Config
	testing.expect(t,begin_level(&g,&cfg)==.None)
	s:=&g.scene
	data:[dynamic]byte
	append(&data,`projectionShadow {
		polygonOffset
		deformVertexes projectionShadow
		{ map *white
		  blendFunc GL_ONE GL_ZERO
		  rgbGen wave square 0 0 0 0
		}
	}`)
	append(&s.library.files,data)
	sh.index_files(&s.library)
	testing.expect(t,end_level(&g)==.None && effects(&g,3,false)==.None)
	m:=material(&g,g.projection)
	testing.expect(t,m!=nil)
	if m==nil {return}
	e:=api.Entity{origin={0,0,10},axis={{1,0,0},{0,1,0},{0,0,1}},shadow_plane=2}
	input:=Inputs{entity=&e,light={direction={0,0,1}}}
	c:Camera
	append(&s.scratch,Vertex{pos={1,2,3},color=255})
	append(&s.indices,0,0,0)
	submit(&g,&c,m,&input,0,true)
	testing.expect(t,len(s.batches)==1 && len(s.output)==1)
	if len(s.batches)!=1 || len(s.output)!=1 {return}
	b:=s.batches[0]
	testing.expect(t,b.picture==WHITE && b.sort==4 && s.modes[b.mode].offset)
	testing.expect(t,s.modes[b.mode].state==sh.DEPTH_WRITE)
	testing.expect(t,s.output[0].pos==Vec{1,2,2} && s.output[0].color==[4]byte{0,0,0,255})
}

@(test)
overbright_hud_and_video :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files,config={width=640,height=480}}
	defer shutdown(&g)
	cfg:api.Config
	testing.expect(t,begin_level(&g,&cfg)==.None)
	g.scene.settings.overbright=1
	hud,k:=register_no_mip(&g,"$whiteimage")
	testing.expect(t,hud!=0 && k==.None)
	testing.expect(t,end_level(&g)==.None)
	begin_frame(&g,100)
	color:=api.Color{1,0.5,0,0.75}
	_=set_color(&g,&color)
	_=draw_stretch_pic(&g,4,8,10,20,0,0,1,1,hud)
	testing.expect(t,g.color==[4]byte{255,127,0,191})
	testing.expect(t,g.scene.output[0].color==[4]byte{127,63,0,191})
	_=set_color(&g,nil)
	movie,status:=video_frame(&g,0,"clip",1,1,[]byte{80,160,255,255})
	testing.expect(t,status==.None && g.video[0].pixels[0]==80)
	_=draw_stretch_pic(&g,0,0,640,480,0,0,1,1,movie)
	testing.expect(t,g.scene.output[4].color==[4]byte{127,127,127,255})
}

@(test)
crossing_translucent_sprites :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files,config={width=640,height=480}}
	defer shutdown(&g)
	cfg:api.Config
	testing.expect(t,begin_level(&g,&cfg)==.None)
	s:=&g.scene
	data:[dynamic]byte
	append(&data,`smoke {
		{ map *white blendFunc blend rgbGen vertex alphaGen vertex }
	}
	glow {
		{ map *white blendFunc blend rgbGen vertex alphaGen vertex }
	}
	twopass {
		{ map *white blendFunc blend rgbGen vertex }
		{ map *white blendFunc add rgbGen vertex }
	}`)
	append(&s.library.files,data)
	sh.index_files(&s.library)
	smoke,_:=register_shader(&g,"smoke")
	glow,_:=register_shader(&g,"glow")
	testing.expect(t,smoke>0 && glow>smoke && end_level(&g)==.None)
	r:=api.Refdef{width=640,height=480,view_axis={{1,0,0},{0,1,0},{0,0,1}},flags=api.RDF_NOWORLDMODEL,fov_x=90,fov_y=70}
	begin_frame(&g,100)
	// Reverse submission order. The center ray hits both quads.
	e:=api.Entity{kind=.Sprite,origin={100,1,0},radius=8,custom_shader=glow,shader_rgba={0,0,255,128}}
	_=add_entity(&g,&e)
	e.origin={101,-1,0}
	e.custom_shader=smoke
	e.shader_rgba={255,0,0,128}
	_=add_entity(&g,&e)
	testing.expect(t,render_scene(&g,&r)==.None && len(s.batches)==2)
	center:[3]int
	for b in s.batches {
		testing.expect(t,b.picture==WHITE && s.modes[b.mode].state&255==0x65 && b.sort==9)
		color:=s.output[b.base].color
		a:=int(color[3])
		for &x,k in center do x=(int(color[k])*a+x*(255-a)+127)/255
	}
	// The first registered layer contributes through the second.
	testing.expect(t,center==[3]int{64,0,128})

	begin_frame(&g,116)
	late,status:=register_shader(&g,"twopass")
	testing.expect(t,status==.None && late>glow)
	e.custom_shader=late
	_=add_entity(&g,&e)
	e.custom_shader=smoke
	_=add_entity(&g,&e)
	testing.expect(t,render_scene(&g,&r)==.None && len(s.batches)==3)
	if len(s.batches)!=3 {return}
	a,b,c:=s.batches[0],s.batches[1],s.batches[2]
	testing.expect(t,a.shader_order<b.shader_order && b.shader_order==c.shader_order)
	testing.expect(t,b.first==c.first && b.first!=a.first)
	testing.expect(t,s.modes[b.mode].state&255==0x65 && s.modes[c.mode].state&255==0x22)
}

@(test)
missing_outer_sky_keeps_clouds :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	s:Scene
	defer destroy(&s)
	data:[dynamic]byte
	append(&data,"sky { skyparms full 128 -\n { map low\n depthWrite }\n { map high\n blendfunc add }\n}")
	append(&s.library.files,data)
	sh.index_files(&s.library)
	w:world.World
	w.nodes=[]world.Node{{children={-1,-1}}}
	w.leaves=[]world.Leaf{{}}
	w.models=[]world.Model{{}}
	w.shaders=[]world.Shader{{flags=SKY}}
	copy(w.shaders[0].name[:],"sky")
	testing.expect(t,build(&s,&w,&files,true)==.None)
	testing.expect(t,!s.has_sky && len(s.sources)==2 && len(s.vertices)==0)
	c:=camera({},1)
	s.sky_bounds[4]={{-1,-1},{1,1}}
	draw_clouds(&s,&c)
	testing.expect(t,len(s.batches)==2 && s.batches[0].sky && s.batches[1].sky)
}

@(test)
remap_brush_surfaces :: proc(t:^testing.T) {
	err:engine.Errors
	files:fs.System
	fs.init(&files,&err,"")
	defer fs.destroy(&files)
	g:=Game{files=&files}
	defer shutdown(&g)
	cfg:api.Config
	_=begin_level(&g,&cfg)
	s:=&g.scene
	s.w=&g.bsp
	shaders:[2]world.Shader
	copy(shaders[0].name[:],"wall")
	copy(shaders[1].name[:],"panel")
	s.w.shaders=shaders[:]
	s.w.surfaces=[]world.Surface{{indices=3,fog= -1}}
	s.w.indices=[]i32{0,1,2}
	s.w.models=[]world.Model{{},{surfaces=1}}
	mesh:=new(Mesh)
	mesh.inline_id=1
	append(&g.models,mesh)
	src:=group(s,0,-1,-1)
	dst:=group(s,1,-1,-1)
	s.faces=make([]Face,1)
	s.faces[0]=Face{picture=src,next= -1,count=3}
	resize(&s.vertices,3)
	reserve(&s.output,64)
	reserve(&s.indices,64)
	reserve(&s.scratch,64)
	reserve(&s.batches,16)
	c:=camera({},1)
	e:=api.Entity{kind=.Model,model=1,axis={{1,0,0},{0,1,0},{0,0,1}}}
	// The brush model also subtracts the entity's own shader clock.
	s.time=2
	e.shader_time=1
	panel:=&s.groups[dst]
	panel.program.stages[0].animation=2
	panel.program.stages[0].speed=1
	panel.passes[0].pictures[1]=WHITE
	for name,i in ([]string{"panel","wall"}) {
		testing.expect(t,remap_shader(&g,"WALL",name,"1")==.None)
		clear(&s.batches)
		emit(s,&c,&s.groups[src],0)
		draw_mesh(&g,&c,&e,false,false)
		want:=s.groups[i==0 ? dst : src].passes[0].pictures[0]
		testing.expect(t,len(s.batches)==2)
		for b,j in s.batches do testing.expect(t,b.picture==(i==0 && j==0 ? WHITE : want))
	}
	// A destination first registered at runtime can add a lightmap pass.
	testing.expect(t,remap_shader(&g,"wall.tga","$whiteimage","0")==.None)
	clear(&s.batches)
	emit(s,&c,&s.groups[src],0)
	draw_mesh(&g,&c,&e,false,false)
	testing.expect(t,len(s.batches)==4)
	for b,j in s.batches do testing.expect(t,b.picture==(j%2==0 ? ATLAS : WHITE))
}

@(test)
remap_beyond_buffers :: proc(t:^testing.T) {
	w:world.World
	w.surfaces=[]world.Surface{{indices=3,fog= -1}}
	w.indices=[]i32{0,1,2}
	s:=Scene{w=&w,tile_count=1,faces=[]Face{{next= -1,count=3}}}
	resize(&s.vertices,3)
	defer {delete(s.vertices);delete(s.output);delete(s.indices);delete(s.scratch);delete(s.batches)}
	reserve(&s.output,5)
	reserve(&s.indices,16)
	reserve(&s.batches,16)
	wall,panel:=new(Group),new(Group)
	defer {free(wall);free(panel)}
	wall.fog,wall.fog_mode,wall.program.count= -1,-1,1
	panel^=wall^
	panel.program.count=2
	c:=camera({},1)
	emit(&s,&c,wall,0)
	testing.expect(t,len(s.output)==3 && len(s.batches)==1 && s.dropped==0)
	clear(&s.output);clear(&s.indices);clear(&s.batches)
	wall.remap=panel
	emit(&s,&c,wall,0)
	testing.expect(t,len(s.output)==0 && cap(s.output)==5 && len(s.indices)==0 && len(s.batches)==0 && s.dropped==1)
}

@(test)
registration_limits :: proc(t:^testing.T) {
	err:engine.Errors
	files:=fs.System{errors=&err}
	g:=Game{files=&files}
	defer delete(g.models)
	defer delete(g.skins)
	defer delete(g.materials)
	model:Mesh
	skin:Costume
	shader:Material
	for _ in 0..<1024 {append(&g.models,&model);append(&g.skins,&skin)}
	for _ in 0..<16384 do append(&g.materials,&shader)
	for call in ([3]proc(rawptr,string)->(api.Handle,engine.Kind){register_model,register_skin,register_shader}) {
		h,kind:=call(&g,"extra")
		testing.expect(t,h==0 && kind==.None)
	}
	h,kind:=video_frame(&g,0,"movie",1,1,[]byte{0,0,0,255})
	testing.expect(t,h==0 && kind==.None && err.pending==.None)
	testing.expect(t,len(g.models)==1024 && len(g.skins)==1024 && len(g.materials)==16384)
}

@(test)
model_surface_without_material :: proc(t:^testing.T) {
	g:Game
	defer shutdown(&g)
	prepare_model_default(&g)
	s:=md3.Surface{name="body"}
	e:api.Entity
	skin:md3.Skin
	for custom in ([2]^md3.Skin{nil,&skin}) {
		m:=model_material(&g,&s,&e,custom)
		testing.expect(t,m.group.program.count==1 && m.group.program.sort==3)
		testing.expect(t,g.scene.sources[m.group.passes[0].pictures[0]].name=="*default")
	}
}
