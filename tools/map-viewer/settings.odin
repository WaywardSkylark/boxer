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
	quality:=a.o.profile!=""
	if quality {
		g.config.width,g.config.height=1920,1080
		g.config.window_aspect,g.config.fullscreen=16.0/9.0,1
	}
	for pair in a.o.controls[:a.o.ncontrols] {
		if c.find(con,pair[0])==nil {
			if !quality {return scene.bad(g,"Unknown client setting")}
			fmt.println("No client control",pair[0])
		}
		c.set(con,pair[0],pair[1]) or_return
	}
	play.mode_settings(con) or_return
	play.begin_level(p) or_return
	scene.load_world(g,fmt.tprintf("maps/%s.bsp",a.o.name)) or_return

	w,h:=g.config.width,g.config.height
	if quality {
		fmt.println(a.o.profile,w,h,"mip",d.textures.picmip,"subdivisions",g.scene.settings.subdivisions,
		            "lod",g.scene.settings.lod_bias,"shadows",g.shadows,"flares",g.flares)
	}
	r:=api.Refdef{width=w,height=h,fov_x=90,fov_y=f32(math.atan2(f64(h),f64(w))*360/math.PI)}
	view:=scene.spawn(g.bsp.entities)
	player:[4]api.Entity
	extra:[4]api.Entity
	n:=0
	mark:api.Handle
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
		if quality {
			if g.shadows==1 {
				mark=scene.register_shader(g,"markShadow") or_return
				if mark==0 {return scene.bad(g,"Missing shadow shader")}
			}
			quad:=scene.register_shader(g,"powerups/quad") or_return
			if quad==0 {return scene.bad(g,"Missing quad shader")}
			extra=player
			n=len(extra)
			for &e in extra {e.custom_shader=quad;e.renderfx=api.RF_NOSHADOW}
		}
	case "items":
		view={{2112,64,616},0,180}
		for path,i in ([3]string{"models/powerups/armor/armor_yel.md3","models/weapons2/rocketl/rocketl.md3","models/powerups/health/medium_cross.md3"}) {
			extra[i]=fixed_model(g,path,"",{2032,24+40*f32(i),616},45) or_return
		}
		n=3
	case "portal","mirror":
		mirror:=a.o.job=="mirror"
		view={{-1152,mirror ? -1240 : -1760,56},0,-90}
		e:=&extra[0]
		e.kind=.Portal_Surface
		e.origin={-1152,mirror ? -1316 : -1816,mirror ? 56 : 48}
		e.old_origin=mirror ? e.origin : api.Vec{188,-376,72}
		e.axis=axis(45)
		n=1
	case "weapon":
		view={{2112,64,616},0,180}
		extra[0]=fixed_model(g,"models/weapons2/machinegun/machinegun.md3","",view.eye+api.Vec{-10,6,-6},180) or_return
		extra[1]=fixed_model(g,"models/weapons2/machinegun/machinegun_flash.md3","",{},0) or_return
		attach(g,&extra[0],&extra[1],"tag_flash") or_return
		n=2
		for &e in extra[:n] do e.renderfx=api.RF_DEPTHHACK|api.RF_FIRST_PERSON|api.RF_NOSHADOW
	case "fog":
		if len(g.bsp.fogs)==0 {return scene.bad(g,"Missing fog brush")}
		box:=g.bsp.brushes[g.bsp.fogs[0].brush].bounds
		view={(box[0]+box[1])*0.5+api.Vec{80,0,10},0,180}
		extra[0]=fixed_model(g,"models/powerups/armor/armor_yel.md3","",view.eye-api.Vec{80,0,10},45) or_return
		n=1
	case "lava": view={{120,-240,-60},37,75}
	case "curve": view={{672,440,52},15,-90}
	case "metal": view={{2112,64,616},0,180}
	case "sky": view={{668,2200,340},-40,-90}
	case "flare": view={{-64,-160,40},-50,90}
	case "world":
	case: return scene.bad(g,"Unknown settings view")
	}
	cam:=scene.camera(view,f32(w)/f32(h))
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
		render.resize(&d.gpu,{u32(w),u32(h)}) or_return
	}
	// Flares fade in over several frames. Keep both backends on the same clock.
	for ms in ([]int{a.o.ms-200,a.o.ms}) {
		if ms!=a.o.ms && a.o.job!="flare" {continue}
		p.real=int(ms)
		r.time=i32(ms)
		play.begin_frame(p) or_return
		if mark!=0 {
			v:[4]api.Poly_Vertex
			for &pt,i in v {
				uv:=[2]f32{i==1 || i==2 ? 1 : 0,i>=2 ? 1 : 0}
				pt={player[0].origin+api.Vec{(uv.x-0.5)*48,(uv.y-0.5)*48,-23.9},uv,207}
			}
			scene.add_polys(g,mark,4,v[:]) or_return
		}
		if lit {
			for &e in player do scene.add_entity(g,&e) or_return
			scene.add_light(g,player[0].origin+api.Vec{48,40,96},180,{1,0.7,0.3},false) or_return
		}
		for &e in extra[:n] do scene.add_entity(g,&e) or_return
		if a.o.job=="weapon" do scene.add_light(g,extra[1].origin,200,{1,1,0},false) or_return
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
	   (a.o.job=="sky" && (sky==0)!=s.settings.fast_sky) || (a.o.job=="flare" && g.flares && flares==0) ||
	   (lit && (lights==0)!=s.settings.no_lights) {
		return scene.bad(g,"Missing or unexpected settings geometry")
	}
	if a.o.inspect {return .None}
	return render.save_png(&d.gpu,a.o.png)
}
