// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import c "../../src/console"
import engine "../../src/core"
import "../../src/play"
import "../../src/render"
import "../../src/render/api"
import scene "../../src/render/mapscene"
import "../../src/world"

// Run the client's cvar registration, latch application and scene setup.
// Only the final attachment differs from the window path.
setting_view :: proc(a:^App)->engine.Kind {
	p:=new(play.Program)
	defer free(p)
	con:=&p.shell.console
	c.init(con,&a.e.errors)
	defer c.destroy(con)
	p.fs=a.files
	defer a.files=p.fs
	play.display(p,false) or_return
	defer play.close_display(p)
	d:=p.display
	g:=&d.scene
	play.mode_settings(con) or_return
	if c.find(con,a.o.setting)==nil {return scene.bad(g,"Unknown client setting")}
	c.set(con,a.o.setting,a.o.value) or_return
	play.mode_settings(con) or_return
	play.begin_level(p) or_return
	scene.load_world(g,fmt.tprintf("maps/%s.bsp",a.o.name)) or_return

	r:=api.Refdef{width=960,height=600,fov_x=90,fov_y=f32(math.atan2(600.0,960.0)*360/math.PI)}
	view:=scene.spawn(g.bsp.entities)
	player:[4]api.Entity
	lit:=a.o.job=="lit"
	switch a.o.job {
	case "lit":
		view={{668,2304,128},0,-90}
		pos:=view.eye+api.Vec{0,-94,0}
		hit:=world.trace(&g.bsp,pos,pos-api.Vec{0,0,256},{},0,1,false)
		if hit.fraction==1 {return scene.bad(g,"Missing shadow receiver")}
		pos=hit.endpos+api.Vec{0,0,24}
		view.eye.z=pos.z+20
		fmt.printf("player=%f %f %f\n",pos.x,pos.y,pos.z)
		for part,i in ([3]string{"lower","upper","head"}) {
			player[i]=fixed_model(g,fmt.tprintf("models/players/sarge/%s.md3",part),
				fmt.tprintf("models/players/sarge/%s_default.skin",part),pos,110) or_return
		}
		player[3]=fixed_model(g,"models/weapons2/machinegun/machinegun.md3","",{},0) or_return
		attach(g,&player[0],&player[1],"tag_torso") or_return
		attach(g,&player[1],&player[2],"tag_head") or_return
		attach(g,&player[1],&player[3],"tag_weapon") or_return
		for &e in player {
			e.renderfx|=api.RF_SHADOW_PLANE
			e.shadow_plane=pos.z-23
		}
	case "sky": view={{668,2200,340},-40,-90}
	case "flare": view={{-64,-160,40},-50,90}
	case "world":
	case: return scene.bad(g,"Unknown settings view")
	}
	cam:=scene.camera(view,1.6)
	r.view_origin=view.eye
	r.view_axis={cam.forward,-cam.right,cam.up}
	fmt.printf("%s %s view=%f %f %f %f %f\n",a.o.setting,play.get(p,a.o.setting),
	           view.eye.x,view.eye.y,view.eye.z,view.pitch,view.yaw)
	play.end_level(p) or_return
	if !a.o.inspect {
		gamma:=d.gpu.gamma
		render.start(&d.gpu,&a.e.errors,nil,false,a.o.validation,d.textures) or_return
		render.set_gamma(&d.gpu,gamma)
		render.attach_map(&d.gpu,&g.scene,&p.fs) or_return
		render.resize(&d.gpu,{960,600}) or_return
	}
	// Flares fade in over several frames. Keep both backends on the same clock.
	for ms in ([]int{a.o.ms-200,a.o.ms}) {
		if ms!=a.o.ms && a.o.job!="flare" {continue}
		p.real=int(ms)
		r.time=i32(ms)
		play.begin_frame(p) or_return
		if lit {
			for &e in player do scene.add_entity(g,&e) or_return
			scene.add_light(g,player[0].origin+api.Vec{48,40,96},180,{1,0.7,0.3},false) or_return
		}
		scene.render_scene(g,&r) or_return
		if !a.o.inspect do _=render.game_frame(&d.gpu,g) or_return
	}
	s:=&g.scene
	sky,shadow,lights,flares:=0,0,0,0
	for b in s.batches {
		if b.sky do sky+=1
		if g.shadows>=2 && b.mode==g.shadow_mode[0] do shadow+=1
		if b.picture==scene.DLIGHT do lights+=1
	}
	for f in g.fade {if f.visible do flares+=1}
	fmt.println("sky",sky,"shadows",shadow,"lights",lights,"flares",flares,"vertices",len(s.output),"indices",len(s.indices))
	if len(s.batches)==0 || s.dropped!=0 || (lit && g.shadows>=2 && shadow==0) ||
	   (a.o.job=="sky" && (sky==0)!=s.settings.fast_sky) || (g.flares && flares==0) ||
	   (lit && (lights==0)!=s.settings.no_lights) {
		return scene.bad(g,"Missing or unexpected settings geometry")
	}
	if a.o.inspect {return .None}
	return render.save_png(&d.gpu,a.o.png)
}
