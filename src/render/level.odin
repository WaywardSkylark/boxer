// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:mem"
import vk "vendor:vulkan"
import ms "mapscene"
import sh "script"
import fs "../files"
import engine "../core"

Map_State :: struct {
	scene: ^ms.Scene,
	camera: ms.Camera,
	vertices:[FRAME_COUNT]Buffer,
	pipelines:[dynamic]vk.Pipeline,
	format:vk.Format,
	white,fog,dlight:int,
	indices: [FRAME_COUNT]Buffer,
	pictures: [dynamic]int,
	posters:[dynamic]int,
	video:[16]Video_Cache,
	atlas, missing: int,
}

free_map :: proc(r: ^Renderer) {
	for &b in r.level.vertices do free_buffer(r.device,&b)
	free_pipelines(r)
	for &b in r.level.indices do free_buffer(r.device, &b)
	delete(r.level.pictures)
	delete(r.level.posters)
	r.level = {}
}

free_pipelines :: proc(r:^Renderer) {
	for p in r.level.pipelines do vk.DestroyPipeline(r.device,p,nil)
	delete(r.level.pipelines)
	r.level.pipelines=nil
}

// Attach before the first frame. The caller retains the immutable map data
// and can reattach it to a fresh device after a restart.
attach_map :: proc(r: ^Renderer, level: ^ms.Scene, files: ^fs.System) -> engine.Kind {
	l := &r.level
	if l.scene != nil || level.max_indices == 0 {
		return fail(r,"Invalid map attachment")
	}
	l.scene = level
	for &b in l.vertices {
		mapped_buffer(r,&b,vk.DeviceSize(size_of(ms.Draw_Vertex)*level.max_vertices),{.VERTEX_BUFFER}) or_return
	}
	l.white=add_picture(r,Pixels{1,1,[]byte{255,255,255,255}},false) or_return
	blob:=ms.light_image()
	l.dlight=add_picture(r,Pixels{16,16,blob[:]},false,true) or_return
	for &b in l.indices {
		mapped_buffer(r,&b,vk.DeviceSize(4*level.max_indices),{.INDEX_BUFFER}) or_return
	}
	size := level.tile_count*128
	atlas := Pixels{size,size,ms.atlas(level)}
	defer delete(atlas.rgba)
	l.atlas = add_picture(r,atlas,false) or_return
	if len(level.fogs)>0 {
		pixels:=ms.fog_pixels()
		defer delete(pixels)
		l.fog=add_picture(r,Pixels{256,32,pixels},false,true) or_return
	}
	return sync_images(r,files)
}

// Registration is append-only for a level. Existing descriptor sets and
// pipelines remain valid for earlier frames still in flight.
sync_images :: proc(r:^Renderer,files:^fs.System) -> engine.Kind {
	l:=&r.level
	level:=l.scene
	start:=len(l.pictures)
	if start==len(level.sources) {return .None}
	grid_id, sky_id := -1,-1
	for i in start..<len(level.sources) {
		source:=level.sources[i]
		p,found := load_source(files,source) or_return
		defer delete(p.rgba)
		if !found {
			if level.has_sky && i <= level.sky[5] {
				if sky_id < 0 {
					sky_id = add_picture(r,Pixels{1,1,[]byte{45,64,92,255}},false) or_return
				}
				append(&l.pictures,sky_id)
			} else {
				if grid_id < 0 { grid_id = add_picture(r,p) or_return }
				append(&l.pictures,grid_id)
				l.missing += 1
			}
			continue
		}
		// Default r_picmip 1. Sky and explicitly unscaled stages retain level zero.
		base := p
		if source.flags&sh.PICMIP!=0 {
			base.width,base.height = reduce(base.rgba,p.width,p.height,true)
			base.rgba = base.rgba[:4*base.width*base.height]
		}
		id := add_picture(r,base,source.flags&sh.MIP!=0,source.flags&sh.CLAMP!=0) or_return
		append(&l.pictures,id)
	}
	append(&l.posters,..l.pictures[start:])
	flush_uploads(r) or_return
	return check(r,vk.QueueWaitIdle(r.queue),"Finish map uploads")
}

map_frame :: proc(r: ^Renderer, size: vk.Extent2D, view: ms.View) -> (bool,engine.Kind) {
	if size.width == 0 || size.height == 0 { return false,.None }
	l := &r.level
	l.camera = ms.camera(view,f32(size.width)/f32(size.height))
	ms.collect(l.scene,&l.camera)
	return frame(r,size,nil)
}

draw_map :: proc(r: ^Renderer, cmd: vk.CommandBuffer) {
	l := &r.level
	s := l.scene
	if len(s.indices)==0 || len(s.output)==0 { return }
	// frame has waited for this slot's fence before we touch its index data.
	b := &l.indices[r.next]
	src := mem.slice_to_bytes(s.indices[:])
	copy((cast([^]byte)b.mapped)[:len(src)],src)
	vb:=&l.vertices[r.next]
	vertices:=mem.slice_to_bytes(s.output[:])
	copy((cast([^]byte)vb.mapped)[:len(vertices)],vertices)
	offset:vk.DeviceSize
	vk.CmdBindVertexBuffers(cmd,0,1,&vb.handle,&offset)
	vk.CmdBindIndexBuffer(cmd,b.handle,0,.UINT32)
	last, bound := -1,-1
	previous_options := max(u32)
	previous_camera: ^ms.Camera
	previous_sky := false
	camera:=&l.camera
	span:=0
	weapon:=false
	vp:=vk.Viewport{width=f32(r.target.size.width),height=f32(r.target.size.height),maxDepth=1}
	for batch,i in s.batches {
		for span<len(s.spans) && s.spans[span].first==i {
			view:=&s.spans[span]
			span+=1
			camera=&view.camera
			weapon=false
			vp=vk.Viewport{x=f32(view.x),y=f32(view.y),width=f32(view.width),height=f32(view.height),maxDepth=1}
			vk.CmdSetViewport(cmd,0,1,&vp)
			rect:=vk.Rect2D{offset={view.x,view.y},extent={u32(view.width),u32(view.height)}}
			vk.CmdSetScissor(cmd,0,1,&rect)
			// The render pass has already cleared both depth and stencil.
			if view.clear_depth && i>0 {
				clear:=vk.ClearAttachment{aspectMask={.DEPTH}}
				if has_stencil(r) do clear.aspectMask+={.STENCIL}
				clear.clearValue.depthStencil={1,0}
				area:=vk.ClearRect{rect=rect,layerCount=1}
				vk.CmdClearAttachments(cmd,1,&clear,1,&area)
			}
		}
		if weapon!=batch.weapon {
			weapon=batch.weapon
			vp.maxDepth=weapon ? 0.3 : 1
			vk.CmdSetViewport(cmd,0,1,&vp)
		}
		if last!=batch.mode {
			vk.CmdBindPipeline(cmd,.GRAPHICS,l.pipelines[batch.mode])
			last=batch.mode
		}
		if camera!=previous_camera || previous_sky!=batch.sky {
			mvp:=batch.sky ? camera.sky : camera.transform
			vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&mvp)
			previous_camera,previous_sky=camera,batch.sky
		}
		options:=s.modes[batch.mode].state>>28
		if batch.sky do options|=8
		if options!=previous_options {
			vk.CmdPushConstants(cmd,r.layout,{.VERTEX},64,4,&options)
			previous_options=options
		}
		id:=l.white
		if batch.picture==ms.ATLAS {id=l.atlas}
		else if batch.picture==ms.FOG {id=l.fog}
		else if batch.picture==ms.DLIGHT {id=l.dlight}
		else if batch.picture<=ms.VIDEO {id=l.video[ms.VIDEO-batch.picture].current}
		else if batch.picture>=0 {id=l.pictures[batch.picture]}
		if id!=bound {
			vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&r.pictures[id].set,0,nil)
			bound=id
		}
		vk.CmdDrawIndexed(cmd,batch.count,1,batch.first,batch.base,0)
	}
}

// The client fills the game through api.Calls between begin_frame and
// game_frame. Attach the scene after end_level and before creating targets.
game_frame :: proc(r:^Renderer,g:^ms.Game) -> (drawn:bool,kind:engine.Kind) {
	if !g.ready || r.level.scene!=&g.scene {return false,fail(r,"Unattached game scene")}
	sync_images(r,g.files) or_return
	sync_video(r,g) or_return
	if r.target.pass!=0 && len(r.level.pipelines)!=len(g.scene.modes) do create_pipeline(r) or_return
	return frame(r,{u32(g.config.width),u32(g.config.height)},nil)
}
