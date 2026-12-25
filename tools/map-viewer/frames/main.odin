// SPDX-License-Identifier: GPL-2.0-or-later
// Replay the private native-ABI stream emitted by reference/frames.c.
package main

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:sys/linux"
import vk "vendor:vulkan"
import engine "../../../src/core"
import fs "../../../src/files"
import render "../../../src/render"
import scene "../../../src/render/mapscene"
import "../../../src/render/api"
import sh "../../../src/render/script"

Stream :: struct {
	data: []byte,
	models, skins, shaders: [65536]api.Handle,
}

take :: proc(s: ^Stream, n: int) -> []byte {
	if n < 0 || n > len(s.data) { panic("Truncated local renderer stream") }
	result := s.data[:n]
	s.data = s.data[n:]
	return result
}

read :: proc(s: ^Stream, $T: typeid) -> (v: T) {
	copy(mem.byte_slice(&v,size_of(T)), take(s,size_of(T)))
	return
}

name :: proc(s: ^Stream) -> string {
	n := read(s,byte)
	return string(take(s,int(n)))
}

lookup :: proc(table: ^[65536]api.Handle, id: i32) -> api.Handle {
	if id <= 0 || id >= len(table) { return 0 }
	return table[id]
}

draw :: proc(g: ^scene.Game, s: ^Stream) -> engine.Kind {
	for {
		code := read(s,byte)
		switch code {
		case 'E': return .None
		case 'c': scene.clear_scene(g) or_return
		case 'v':
			v := read(s,api.Refdef)
			scene.render_scene(g,&v) or_return
		case 'e':
			e := read(s,api.Entity)
			e.model = lookup(&s.models,e.model)
			e.custom_shader = lookup(&s.shaders,e.custom_shader)
			e.custom_skin = lookup(&s.skins,e.custom_skin)
			scene.add_entity(g,&e) or_return
		case 'p':
			p := read(s,[3]i32)
			if p[1] < 3 || p[2] < 1 || int(p[1])*int(p[2]) > 65536 { return scene.bad(g,"Bad polygon list") }
			n := int(p[1])*int(p[2])
			vertices := make([]api.Poly_Vertex,n,context.temp_allocator)
			copy(mem.slice_to_bytes(vertices),take(s,n*size_of(api.Poly_Vertex)))
			scene.add_polys(g,lookup(&s.shaders,p[0]),int(p[1]),vertices) or_return
		case 'l','a':
			l := read(s,[7]f32)
			scene.add_light(g,{l[0],l[1],l[2]},l[3],{l[4],l[5],l[6]},code=='a') or_return
		case 't':
			color := read(s,api.Color)
			scene.set_color(g,&color) or_return
		case 'd':
			d := read(s,[8]f32)
			shader := lookup(&s.shaders,read(s,i32))
			scene.draw_stretch_pic(g,d[0],d[1],d[2],d[3],d[4],d[5],d[6],d[7],shader) or_return
		case: return scene.bad(g,"Unknown draw")
		}
	}
}

ns :: proc(clock: linux.Clock_Id) -> i64 {
	t,err := linux.clock_gettime(clock)
	if err != .NONE { panic("No frame clock") }
	return i64(t.time_sec)*1_000_000_000 + i64(t.time_nsec)
}

// Exercise all world and client pictures, including late registrations,
// through every CPU filter used before upload. Keep the original slice
// for deletion since the resampler shortens the working view in place.
check_pictures :: proc(g: ^scene.Game) -> engine.Kind {
	levels := 0
	for src in g.scene.sources {
		p,found := render.load_source(g.files,src) or_return
		defer delete(p.rgba)
		if !found {
			fmt.eprintln("Missing image",src.name)
			return scene.bad(g,"Image load failed")
		}
		base := render.picture_base(p,!src.video,src.flags&sh.PICMIP!=0)
		if len(base.rgba)!=4*base.width*base.height || min(base.width,base.height)<1 {
			return scene.bad(g,"Invalid base picture dimensions")
		}
		levels+=1
		w,h := base.width,base.height
		for src.flags&sh.MIP!=0 && max(w,h)>1 {
			w,h = render.reduce(base.rgba,w,h,true)
			levels+=1
		}
	}
	fmt.println("Pictures",len(g.scene.sources),"levels",levels)
	return .None
}

replay :: proc(files: ^fs.System, prefix, mode: string) -> engine.Kind {
	g := scene.Game{files=files,config={width=960,height=600}}
	defer scene.shutdown(&g)
	gpu: render.Renderer
	defer render.shutdown(&gpu)
	s := new(Stream)
	defer free(s)
	bytes,err := os.read_entire_file(fmt.tprintf("%s.calls",prefix),context.allocator)
	if err != nil { return scene.bad(&g,"Missing stream") }
	defer delete(bytes)
	s.data = bytes
	cfg: api.Config
	scene.begin_level(&g,&cfg) or_return
	frames, missing := 0,0
	for len(s.data)>0 {
		code := read(s,byte)
		switch code {
		case 'W': scene.load_world(&g,name(s)) or_return
		case 'R':
			a := name(s)
			b := name(s)
			scene.remap_shader(&g,a,b,name(s)) or_return
		case 'M','K','S','N':
			id := read(s,i32)
			path := name(s)
			if id<1 || id>=len(s.models) { return scene.bad(&g,"Bad asset index") }
			dst := &s.shaders[id]
			switch code {
			case 'M':
				dst = &s.models[id]
				dst^ = scene.register_model(&g,path) or_return
			case 'K':
				dst = &s.skins[id]
				dst^ = scene.register_skin(&g,path) or_return
			case 'S': dst^ = scene.register_shader(&g,path) or_return
			case 'N': dst^ = scene.register_no_mip(&g,path) or_return
			}
			if dst^==0 {
				if missing<10 do fmt.eprintln("Missing",path)
				missing+=1
			}
		case 'B':
			h := read(s,[4]i32)
			if frames==0 {
				scene.end_level(&g) or_return
				fmt.println("Stitches",g.scene.stitches)
				if mode!="inspect" {
					render.start(&gpu,files.errors,nil,false,mode=="validation") or_return
					fmt.println("Device",strings.trim_right(string(gpu.properties.deviceName[:]),"\x00"))
					render.attach_map(&gpu,&g.scene,files) or_return
					render.resize(&gpu,vk.Extent2D{960,600}) or_return
					if mode=="timing" do render.time_offscreen(&gpu) or_return
				}
			}
			frames+=1
			if frames!=int(h[0]) { return scene.bad(&g,"Frame sequence") }
			wall := ns(.MONOTONIC)
			cpu := ns(.THREAD_CPUTIME_ID)
			scene.begin_frame(&g,h[1])
			draw(&g,s) or_return
			if mode!="inspect" {
				drawn := render.game_frame(&gpu,&g) or_return
				if !drawn { return scene.bad(&g,"Skipped frame") }
				cpu = ns(.THREAD_CPUTIME_ID)-cpu
				wall = ns(.MONOTONIC)-wall
				if mode=="timing" && h[3]!=0 {
					ms := render.gpu_ms(&gpu) or_return
					fmt.printf("cost\t%d\t%.6f\t%.6f\t%.6f\n",frames,f64(cpu)/1e6,ms,f64(wall)/1e6)
				}
				if mode=="validation" && h[2]!=0 {
					render.save_png(&gpu,fmt.tprintf("%s-%03d.png",prefix,frames)) or_return
				}
			}
			free_all(context.temp_allocator)
		case: return scene.bad(&g,"Unknown record")
		}
	}
	if mode=="inspect" do check_pictures(&g) or_return
	fmt.println("Frames",frames,"missing registrations",missing)
	if frames<6 { return scene.bad(&g,"Short stream") }
	return .None
}

run :: proc() -> bool {
	if len(os.args)!=4 || (os.args[3]!="timing" && os.args[3]!="validation" && os.args[3]!="inspect") { return false }
	e: engine.Engine
	defer engine.destroy(&e)
	files: fs.System
	fs.init(&files,&e.errors,"")
	defer fs.destroy(&files)
	if fs.add_game(&files,os.args[1],"baseq3")!=.None || replay(&files,os.args[2],os.args[3])!=.None {
		fmt.eprintln(string(e.errors.message[:e.errors.length]))
		return false
	}
	return true
}

main :: proc() {
	if !run() do os.exit(1)
}
