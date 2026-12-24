// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import vk "vendor:vulkan"
import engine "../../src/core"
import "../../src/render/api"
import scene "../../src/render/mapscene"
import render "../../src/render"

axis :: proc(yaw:f32) -> api.Axes {
	r:=yaw*(math.PI/180)
	c,s:=math.cos(r),math.sin(r)
	return {{c,s,0},{-s,c,0},{0,0,1}}
}

fixed_model :: proc(g:^scene.Game,name,skin:string,pos:api.Vec,yaw:f32) -> (e:api.Entity,kind:engine.Kind) {
	e.origin,e.old_origin,e.axis=pos,pos,axis(yaw)
	e.model=scene.register_model(g,name) or_return
	if skin!="" do e.custom_skin=scene.register_skin(g,skin) or_return
	if e.model==0 || (skin!="" && e.custom_skin==0) {return {},scene.bad(g,"Missing fixed model or skin")}
	return e,.None
}

attach :: proc(g:^scene.Game,parent:^api.Entity,child:^api.Entity,name:string) -> engine.Kind {
	o:api.Orientation
	ok:=scene.lerp_tag(g,&o,parent.model,0,0,0,name) or_return
	if !ok {return scene.bad(g,"Missing attachment point")}
	child.origin=scene.global_point(parent,o.origin)
	child.old_origin=child.origin
	for a,i in o.axis do child.axis[i]=parent.axis[0]*a.x+parent.axis[1]*a.y+parent.axis[2]*a.z
	return .None
}

job :: proc(a:^App) -> engine.Kind {
	g:=scene.Game{files=&a.files,config={width=960,height=600}}
	defer scene.shutdown(&g)
	cfg:api.Config
	scene.begin_level(&g,&cfg) or_return
	scene.load_world(&g,fmt.tprintf("maps/%s.bsp",a.o.name)) or_return
	r:=api.Refdef{width=960,height=600,fov_x=90,fov_y=f32(math.atan2(600.0,960.0)*360/math.PI),
	              time=1375,view_origin={2112,64,616},view_axis=axis(180)}
	entities:[4]api.Entity
	n:=0
	bg:api.Handle
	switch a.o.job {
	case "player":
		n=4
		for part,i in ([3]string{"lower","upper","head"}) {
			entities[i]=fixed_model(&g,fmt.tprintf("models/players/sarge/%s.md3",part),
			                        fmt.tprintf("models/players/sarge/%s_default.skin",part),{2032,64,606},25) or_return
		}
		entities[3]=fixed_model(&g,"models/weapons2/machinegun/machinegun.md3","",{},0) or_return
		attach(&g,&entities[0],&entities[1],"tag_torso") or_return
		attach(&g,&entities[1],&entities[2],"tag_head") or_return
		attach(&g,&entities[1],&entities[3],"tag_weapon") or_return
	case "items":
		n=3
		for path,i in ([3]string{"models/powerups/armor/armor_yel.md3","models/weapons2/rocketl/rocketl.md3","models/powerups/health/medium_cross.md3"}) {
			entities[i]=fixed_model(&g,path,"",{2032,24+40*f32(i),616},45) or_return
		}
	case "menu":
		n=1
		bg=scene.register_no_mip(&g,"menuback") or_return
		entities[0]=fixed_model(&g,"models/mapobjects/banner/banner5.md3","",{300,0,-32},180+5*math.sin(f32(0.275))) or_return
		r.flags=api.RDF_NOWORLDMODEL
		r.x,r.width,r.height=80,800,150
		r.view_origin,r.view_axis={},axis(0)
		r.fov_x,r.fov_y=60,19.6875
	case "portal","mirror":
		n=1
		mirror:=a.o.job=="mirror"
		r.view_origin=mirror ? api.Vec{-1152,-1240,56} : api.Vec{-1152,-1760,56}
		r.view_axis=axis(-90)
		e:=&entities[0]
		e.kind=.Portal_Surface
		e.origin=mirror ? api.Vec{-1152,-1316,56} : api.Vec{-1152,-1816,48}
		e.old_origin=mirror ? e.origin : api.Vec{188,-376,72}
		e.axis=axis(45)
	case:return scene.bad(&g,"Unknown job")
	}
	scene.end_level(&g) or_return
	scene.begin_frame(&g,r.time)
	if bg>0 do scene.draw_stretch_pic(&g,0,0,960,600,0,0,1,1,bg) or_return
	for &e in entities[:n] do scene.add_entity(&g,&e) or_return
	scene.render_scene(&g,&r) or_return
	fmt.printf("%s %d views, %d draws, %d vertices\n",a.o.job,len(g.scene.spans),len(g.scene.batches),len(g.scene.output))
	if (a.o.job=="mirror" || a.o.job=="portal") && len(g.scene.spans)!=2 {return scene.bad(&g,"Missing portal view")}
	if a.o.inspect {return .None}
	if a.o.png=="" {return scene.bad(&g,"Fixed scene needs an output path")}
	defer render.shutdown(&a.gpu)
	render.start(&a.gpu,&a.e.errors,nil,false,a.o.validation) or_return
	render.attach_map(&a.gpu,&g.scene,&a.files) or_return
	render.resize(&a.gpu,vk.Extent2D{960,600}) or_return
	_=render.game_frame(&a.gpu,&g) or_return
	fmt.println(a.o.job,a.gpu.level.missing,"missing images")
	return render.save_png(&a.gpu,a.o.png)
}
