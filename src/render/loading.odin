// SPDX-License-Identifier: GPL-2.0-or-later
package render

import sdl "vendor:sdl3"
import vk "vendor:vulkan"
import engine "../core"
import ms "mapscene"

// CG_Init submits 2D views while shaders and the world are still being
// registered. Keep their textures and pipelines when sizing the final map.
loading_frame :: proc(r:^Renderer,g:^ms.Game)->(drawn:bool,kind:engine.Kind) {
	prepare_loading(r,g) or_return
	return frame(r,{u32(g.config.width),u32(g.config.height)},nil)
}

// Local games submit once. Prepare just the page before registering the
// world, then present at the first slow checkpoint without sleeping or
// entering the game loop. VM updates above remain immediate.
loading_page :: proc(r:^Renderer,g:^ms.Game,started:u64)->engine.Kind {
	prepare_loading(r,g) or_return
	prepare_target(r) or_return
	r.level.page_after=started+200
	return show_page(r)
}

page_due :: proc(after:^u64,now:u64)->bool {
	if after^==0 || now<after^ do return false
	after^=0
	return true
}

show_page :: proc(r:^Renderer)->engine.Kind {
	if r.level.page_after==0 || !page_due(&r.level.page_after,sdl.GetTicks()) do return .None
	if r.dirty do return .None
	sdl.PumpEvents()
	_=frame(r,r.target.size,nil) or_return
	return .None
}

prepare_loading :: proc(r:^Renderer,g:^ms.Game)->engine.Kind {
	l,s:=&r.level,&g.scene
	if !g.loading || g.ready || len(s.output)>ms.LOADING_VERTICES || len(s.indices)>ms.LOADING_INDICES {
		return fail(r,"Invalid loading view")
	}
	if l.scene==nil {
		l.scene=s
		l.loading=true
		map_buffers(r,ms.LOADING_VERTICES,ms.LOADING_INDICES) or_return
		l.white=add_picture(r,Pixels{1,1,[]byte{255,255,255,255}},false) or_return
		l.atlas=l.white
	}
	sync_images(r,g.files) or_return
	if r.target.pass!=0 do create_pipeline(r) or_return
	return .None
}

map_buffers :: proc(r:^Renderer,vertices,indices:int)->engine.Kind {
	for &b in r.level.vertices {
		mapped_buffer(r,&b,vk.DeviceSize(size_of(ms.Draw_Vertex)*vertices),{.VERTEX_BUFFER}) or_return
	}
	for &b in r.level.indices {
		mapped_buffer(r,&b,vk.DeviceSize(4*indices),{.INDEX_BUFFER}) or_return
	}
	return .None
}
