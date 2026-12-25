// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import sdl "vendor:sdl3"
import vk "vendor:vulkan"
import engine "../../src/core"
import fs "../../src/files"
import world "../../src/world"
import render "../../src/render"
import scene "../../src/render/mapscene"

Options :: struct {
	root, name, png, job: string,
	setting:string,
	profile:string,
	controls:[32][2]string,
	ncontrols:int,
	view: scene.View,
	fixed, benchmark, validation, inspect, frozen: bool,
	ms:int,
	probe:string,
	passes:int,
}

options :: proc(args: []string) -> (o: Options, ok: bool) {
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--root", "--png":
			if i+1 >= len(args) || args[i+1] == "" { return }
			if args[i] == "--root" { o.root = args[i+1] }
			else { o.png = args[i+1] }
			i += 1
		case "--passes":
			if i+2>=len(args) {return}
			o.probe=args[i+1]
			o.passes,_=strconv.parse_int(args[i+2])
			if o.passes<1 || o.passes>8 {return}
			i+=2
		case "--profile":
			i+=1
			if i>=len(args) {return}
			o.profile=args[i]
		case "--setting":
			if i+2>=len(args) || o.ncontrols==len(o.controls) {return}
			o.setting=args[i+1]
			o.controls[o.ncontrols]={o.setting,args[i+2]}
			o.ncontrols+=1
			i+=2
		case "--job":
			i+=1
			if i>=len(args) {return}
			o.job=args[i]
		case "--time":
			i+=1
			if i>=len(args) {return}
			ms,valid:=strconv.parse_int(args[i],10)
			if !valid || ms<0 || ms>2147483647 {return}
			o.ms,o.frozen=ms,true
		case "--view":
			if i+5 >= len(args) { return }
			for field in ([5]^f32{&o.view.eye.x,&o.view.eye.y,&o.view.eye.z,&o.view.pitch,&o.view.yaw}) {
				i += 1
				n, valid := strconv.parse_f32(args[i])
				if !valid || !(abs(n) <= 1e7) { return }
				field^ = n
			}
			o.fixed = true
		case "--benchmark": o.benchmark = true
		case "--validation": o.validation = true
		case "--inspect": o.inspect = true
		case:
			if o.name != "" || strings.has_prefix(args[i],"-") { return }
			o.name = strings.trim_suffix(strings.trim_prefix(args[i],"maps/"),".bsp")
		}
	}
	if o.setting!="" && (o.job=="" || (o.png=="" && !o.inspect)) {return}
	ok = o.name != "" && o.root != "" && fs.safe_path(o.name) && (!o.benchmark || o.png != "")
	return
}

App :: struct {
	o: Options,
	e: engine.Engine,
	files: fs.System,
	w: world.World,
	level: scene.Scene,
	gpu: render.Renderer,
	window: ^sdl.Window,
	vsync, fullscreen: bool,
	view: scene.View,
}

read_map :: proc(a: ^App) -> engine.Kind {
	fs.init(&a.files,&a.e.errors,"")
	fs.add_game(&a.files,a.o.root,"baseq3") or_return
	if a.o.job!="" {return .None}
	path := strings.concatenate({"maps/",a.o.name,".bsp"})
	defer delete(path)
	f,ok := fs.open(&a.files,path)
	if !ok { return engine.raise_error(&a.e.errors,.Drop,"Map not found") }
	defer fs.close(&f)
	bytes := fs.read(&a.files,&f) or_return
	defer delete(bytes)
	return world.load(&a.w,bytes[:],&a.e.errors)
}

initialize :: proc(a: ^App) -> engine.Kind {
	render.start(&a.gpu,&a.e.errors,a.window,a.vsync,a.o.validation) or_return
	return render.attach_map(&a.gpu,&a.level,&a.files)
}

triangles :: proc(a:^App) -> (n:int) {
	for b in a.level.batches do n+=int(b.count)/3
	return
}

inspect :: proc(a: ^App) -> engine.Kind {
	count := 0
	for src in a.level.sources {
		p,found := render.load_source(&a.files,src) or_return
		delete(p.rgba)
		if found do count += 1
	}
	c := scene.camera(a.view,1.6)
	scene.collect(&a.level,&c)
	fmt.println("stitched",a.level.stitches,"LoD cracks")
	fmt.printf("%s: %d vertices, %d/%d pictures, leaf %d, cluster %d, %d draws, %d triangles\n",
		a.o.name,len(a.level.vertices),count,len(a.level.sources),a.level.leaf,a.level.cluster,
		len(a.level.batches),triangles(a))
	return .None
}

capture :: proc(a: ^App, start: time.Tick) -> engine.Kind {
	size := vk.Extent2D{960,600}
	// Include render pass and pipeline setup in load, never in timed frames.
	render.resize(&a.gpu,size) or_return
	load := time.duration_milliseconds(time.tick_since(start))
	_ = render.map_frame(&a.gpu,size,a.view) or_return
	if a.o.benchmark {
		if len(a.level.batches) == 0 { return render.fail(&a.gpu,"No visible geometry") }
		for i in 0..<4 { _ = render.map_frame(&a.gpu,size,a.view) or_return }
		t := time.tick_now()
		N :: 60
		for i in 0..<N { _ = render.map_frame(&a.gpu,size,a.view) or_return }
		ms := time.duration_milliseconds(time.tick_since(t))/N
		v := a.view
		fmt.printf("%s 960x600 load_ms=%.3f frame_ms=%.3f draws=%d triangles=%d pipelines=%d missing=%d view=%.9f %.9f %.9f %.9f %.9f\n",
			a.o.name,load,ms,len(a.level.batches),triangles(a),len(a.level.modes),a.gpu.level.missing,
			v.eye.x,v.eye.y,v.eye.z,v.pitch,v.yaw)
	}
	return render.save_png(&a.gpu,a.o.png)
}

controls :: proc(a: ^App, dt: f32) -> (quit: bool, kind: engine.Kind) {
	ev: sdl.Event
	for sdl.PollEvent(&ev) {
		#partial switch ev.type {
		case .QUIT, .WINDOW_CLOSE_REQUESTED: return true,.None
		case .WINDOW_PIXEL_SIZE_CHANGED, .WINDOW_RESTORED, .WINDOW_ENTER_FULLSCREEN, .WINDOW_LEAVE_FULLSCREEN:
			a.gpu.dirty = true
		case .KEY_DOWN:
			if ev.key.repeat { continue }
			switch ev.key.key {
			case sdl.K_ESCAPE: return true,.None
			case sdl.K_V:
				a.vsync = !a.vsync
				render.set_vsync(&a.gpu,a.vsync)
			case sdl.K_F11:
				a.fullscreen = !a.fullscreen
				render.set_fullscreen(&a.gpu,a.fullscreen) or_return
			}
		}
	}
	dx,dy: f32
	_ = sdl.GetRelativeMouseState(&dx,&dy)
	a.view.yaw -= dx*0.12
	a.view.pitch = clamp(a.view.pitch+dy*0.12,-89.9,89.9)
	c := scene.camera(a.view,1)
	keys := sdl.GetKeyboardState(nil)
	vec := scene.Vec{}
	if keys[sdl.Scancode.W] do vec += c.forward
	if keys[sdl.Scancode.S] do vec -= c.forward
	if keys[sdl.Scancode.A] do vec -= c.right
	if keys[sdl.Scancode.D] do vec += c.right
	if keys[sdl.Scancode.SPACE] do vec.z += 1
	if keys[sdl.Scancode.LCTRL] do vec.z -= 1
	length := math.sqrt(world.dot(vec,vec))
	speed: f32 = keys[sdl.Scancode.LSHIFT] ? 960 : 320
	if length > 0 do a.view.eye += vec*(speed*dt/length)
	return
}

fly :: proc(a: ^App) -> engine.Kind {
	if !sdl.SetWindowRelativeMouseMode(a.window,true) { return render.fail(&a.gpu,string(sdl.GetError())) }
	t := time.tick_now()
	start:=t
	for {
		free_all(context.temp_allocator)
		dt := min(f32(time.duration_seconds(time.tick_since(t))),0.1)
		t = time.tick_now()
		quit := controls(a,dt) or_return
		if quit { return .None }
		w,h: i32
		if !sdl.GetWindowSizeInPixels(a.window,&w,&h) { return render.fail(&a.gpu,string(sdl.GetError())) }
		if w < 1 || h < 1 { sdl.Delay(20); continue }
		if !a.o.frozen do a.level.time=f32(time.duration_seconds(time.tick_since(start)))
		drawn,kind := render.map_frame(&a.gpu,{u32(w),u32(h)},a.view)
		if kind != .None {
			if !a.gpu.lost { return kind }
			render.shutdown(&a.gpu)
			if engine.finish_frame(&a.e,int(sdl.GetTicks())) != .Drop { return .Fatal }
			initialize(a) or_return
		}
		if !drawn do sdl.Delay(8)
	}
}

run :: proc(a: ^App) -> engine.Kind {
	start := time.tick_now()
	read_map(a) or_return
	if a.o.setting!="" {return setting_view(a)}
	if a.o.job!="" {return job(a)}
	scene.build(&a.level,&a.w,&a.files) or_return
	if a.o.probe!="" {
		found:=false
		for &group in a.level.groups {
			if strings.equal_fold(world.name(a.w.shaders[group.shader].name[:]),a.o.probe) {
				group.program.count=min(group.program.count,a.o.passes)
				found=true
			}
		}
		if !found {return engine.raise_error(&a.e.errors,.Drop,"No surface for shader probe")}
	}
	a.level.time=f32(a.o.ms)*0.001
	a.view = a.o.fixed ? a.o.view : scene.spawn(a.w.entities)
	if a.o.inspect { return inspect(a) }
	if a.o.png == "" {
		if !sdl.Init({.VIDEO}) { return engine.raise_error(&a.e.errors,.Fatal,string(sdl.GetError())) }
		a.window = sdl.CreateWindow("iOdinquake3 map viewer",960,600,{.VULKAN,.RESIZABLE,.HIGH_PIXEL_DENSITY})
		if a.window == nil { return engine.raise_error(&a.e.errors,.Fatal,string(sdl.GetError())) }
	}
	initialize(a) or_return
	if a.window == nil { return capture(a,start) }
	return fly(a)
}

execute :: proc(o: Options) -> bool {
	a := App{o=o,vsync=true}
	defer {
		render.shutdown(&a.gpu)
		if a.window != nil do sdl.DestroyWindow(a.window)
		if !o.inspect && o.png == "" do sdl.Quit()
		scene.destroy(&a.level)
		world.destroy(&a.w)
		fs.destroy(&a.files)
		engine.destroy(&a.e)
	}
	if run(&a) != .None {
		fmt.eprintln(o.name,string(a.e.errors.message[:a.e.errors.length]))
		return false
	}
	return true
}

main :: proc() {
	o,ok := options(os.args[1:])
	if !ok {
		fmt.eprintln("usage: map-viewer --root DIR MAP [--png FILE] [--view X Y Z PITCH YAW] [--time MS] [--benchmark] [--validation] [--inspect] [--job NAME --setting CVAR VALUE]")
		os.exit(2)
	}
	tracker: mem.Tracking_Allocator
	original := context.allocator
	if o.validation || o.inspect {
		mem.tracking_allocator_init(&tracker,original)
		context.allocator = mem.tracking_allocator(&tracker)
	}
	ok = execute(o)
	context.allocator = original
	if o.validation || o.inspect {
		for _,entry in tracker.allocation_map {
			fmt.eprintln("unreleased",entry.size,entry.location)
			ok = false
		}
		mem.tracking_allocator_destroy(&tracker)
	}
	if !ok do os.exit(1)
}
