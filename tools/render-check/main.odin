// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:mem"
import "core:os"
import sdl "vendor:sdl3"
import vk "vendor:vulkan"
import render "../../src/render"
import engine "../../src/core"

Options :: struct { stress, validation: bool, png, root: string }
App :: struct {
	options: Options,
	window: ^sdl.Window,
	e: engine.Engine,
	gpu: render.Renderer,
	pics: [4]render.Pixels,
	frames, changes, restarts: int,
	quit, fullscreen, vsync, restarted: bool,
}

initialize :: proc(a: ^App) -> engine.Kind {
	render.start(&a.gpu, &a.e.errors, a.window, a.vsync, a.options.validation) or_return
	for p in a.pics {
		_ = render.add_picture(&a.gpu, p) or_return
	}
	return .None
}

toggle :: proc(a: ^App) -> engine.Kind {
	a.fullscreen = !a.fullscreen
	return render.set_fullscreen(&a.gpu, a.fullscreen)
}

events :: proc(a: ^App) -> engine.Kind {
	ev: sdl.Event
	for sdl.PollEvent(&ev) {
		#partial switch ev.type {
		case .QUIT, .WINDOW_CLOSE_REQUESTED: a.quit = true
		case .WINDOW_PIXEL_SIZE_CHANGED, .WINDOW_RESTORED, .WINDOW_ENTER_FULLSCREEN, .WINDOW_LEAVE_FULLSCREEN:
			a.gpu.dirty = true
		case .KEY_DOWN:
			if ev.key.repeat { continue }
			switch ev.key.key {
			case sdl.K_ESCAPE: a.quit = true
			case sdl.K_F11: toggle(a) or_return
			case sdl.K_V:
				a.vsync = !a.vsync
				render.set_vsync(&a.gpu, a.vsync)
			}
		}
	}
	return .None
}

exercise :: proc(a: ^App) -> engine.Kind {
	n := a.frames
	if n == 500 && !a.restarted {
		a.restarted = true
		return render.check(&a.gpu, .ERROR_DEVICE_LOST, "Injected device loss")
	}
	if n%50 == 0 {
		k := n/50
		if !sdl.SetWindowSize(a.window, i32(480+(k%4)*48), i32(300+(k%3)*36)) {
			return render.fail(&a.gpu, string(sdl.GetError()))
		}
		_ = sdl.SyncWindow(a.window)
		a.changes += 1
		a.gpu.dirty = true
	}
	if n == 175 || n == 190 || n == 775 || n == 790 {
		toggle(a) or_return
		_ = sdl.SyncWindow(a.window)
	}
	if n == 250 || n == 750 {
		a.vsync = !a.vsync
		render.set_vsync(&a.gpu, a.vsync)
	}
	if n == 350 {
		// Compositors need not implement minimize. Always test the zero-size path.
		_ = sdl.MinimizeWindow(a.window)
		_, err := render.frame(&a.gpu, {}, nil)
		if err != .None { return err }
		_ = sdl.RestoreWindow(a.window)
		_ = sdl.SyncWindow(a.window)
		a.gpu.dirty = true
	}
	return .None
}

run :: proc(a: ^App) -> engine.Kind {
	prepare(&a.e, a.options.root, &a.pics) or_return
	initialize(a) or_return
	if a.window == nil {
		draws := scene(960, 600, -0.58)
		_ = render.frame(&a.gpu, {960,600}, draws[:]) or_return
		// A stable clear color alone would also compare byte for byte.
		// Require visible geometry in the cube and all three card regions.
		pixels := cast([^][4]byte)a.gpu.target.readback.mapped
		for point in ([4][2]int{{480,235}, {298,470}, {480,470}, {662,470}}) {
			covered := 0
			for y := point.y-24; y < point.y+24; y += 1 {
				for x := point.x-24; x < point.x+24; x += 1 {
					if pixels[y*960+x] != pixels[0] do covered += 1
				}
			}
			if covered < 256 && a.options.root == "" { return render.fail(&a.gpu, "Blank scene region") }
		}
		return render.save_png(&a.gpu, a.options.png)
	}
	last := -1
	for !a.quit {
		free_all(context.temp_allocator)
		events(a) or_return
		if a.quit { break }
		result: engine.Kind
		if a.options.stress && last != a.frames {
			result = exercise(a)
			if result == .None { last = a.frames }
		}
		drawn := false
		if result == .None {
			w, h: i32
			if !sdl.GetWindowSizeInPixels(a.window, &w, &h) {
				return render.fail(&a.gpu, string(sdl.GetError()))
			}
			if w <= 0 || h <= 0 { sdl.Delay(16); continue }
			draws := scene(u32(w), u32(h), -0.58 + 0.009*f32(a.frames))
			drawn, result = render.frame(&a.gpu, {u32(w),u32(h)}, draws[:])
		}
		if result != .None {
			if !a.gpu.lost { return result }
			render.shutdown(&a.gpu)
			if engine.finish_frame(&a.e, int(sdl.GetTicks())) != .Drop { return .Fatal }
			a.restarts += 1
			initialize(a) or_return
			continue
		}
		if !drawn { sdl.Delay(8); continue }
		a.frames += 1
		if a.options.stress && a.frames == 1000 { break }
	}
	if a.options.stress {
		if a.frames != 1000 || a.restarts != 1 || a.changes != 20 || a.fullscreen || !a.vsync {
			return render.fail(&a.gpu, "Incomplete stress run")
		}
		fmt.println("1000 frames, 20 resizes, 1 device restart")
	}
	return .None
}

execute :: proc(options: Options) -> bool {
	a := App{options = options, vsync = true}
	if options.png == "" {
		if !sdl.Init({.VIDEO}) { fmt.eprintln(string(sdl.GetError())); return false }
		a.window = sdl.CreateWindow("iOdinquake3", 960, 600, {.VULKAN, .RESIZABLE, .HIGH_PIXEL_DENSITY})
		if a.window == nil {
			fmt.eprintln(string(sdl.GetError()))
			sdl.Quit()
			return false
		}
	}
	defer {
		render.shutdown(&a.gpu)
		for p in a.pics do delete(p.rgba)
		if a.window != nil {
			sdl.DestroyWindow(a.window)
			sdl.Quit()
		}
		engine.destroy(&a.e)
	}
	if run(&a) != .None {
		fmt.eprintln(string(a.e.errors.message[:a.e.errors.length]))
		return false
	}
	return true
}

main :: proc() {
	options: Options
	for i := 1; i < len(os.args); i += 1 {
		switch os.args[i] {
		case "--png", "--root":
			if i+1 == len(os.args) || os.args[i+1] == "" { os.exit(2) }
			if os.args[i] == "--png" { options.png = os.args[i+1] }
			else { options.root = os.args[i+1] }
			i += 1
		case "--stress": options.stress = true
		case "--validation": options.validation = true
		case: fmt.eprintln("usage: render-check [--png FILE | --stress] [--validation] [--root DIR]"); os.exit(2)
		}
	}
	if options.stress && options.png != "" { os.exit(2) }
	tracker: mem.Tracking_Allocator
	original := context.allocator
	mem.tracking_allocator_init(&tracker, original)
	context.allocator = mem.tracking_allocator(&tracker)
	ok := execute(options)
	context.allocator = original
	if len(tracker.allocation_map) != 0 {
		for _, entry in tracker.allocation_map do fmt.eprintln("unreleased", entry.size, entry.location)
		ok = false
	}
	mem.tracking_allocator_destroy(&tracker)
	if !ok do os.exit(1)
}
