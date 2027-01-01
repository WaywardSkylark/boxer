// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:mem"
import "core:fmt"
import "core:strings"
import vk "vendor:vulkan"
import sdl "vendor:sdl3"
import ms "mapscene"
import sh "script"
import fs "../files"
import engine "../core"

Map_State :: struct {
	grass:ms.Grass,
	blades:Buffer,
	sun:Sun_Map,
	shine:Reflection,
	lit,pulsed:[dynamic]vk.Pipeline,
	cells:Cell_Store,
	model_vertices,model_indices:Buffer,
	poses:[FRAME_COUNT]Buffer,
	scene: ^ms.Scene,
	loading:bool,
	page_after:u64, // zero when no delayed page is pending
	camera: ms.Camera,
	vertices:[FRAME_COUNT]Buffer,
	fixed,packed:Buffer,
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
	delete(r.level.grass.patches)
	free_buffer(r.device,&r.level.blades)
	free_cells(r)
	free_sun(r)
	free_shine(r)
	free_buffer(r.device,&r.level.model_vertices)
	free_buffer(r.device,&r.level.model_indices)
	for &b in r.level.poses do free_buffer(r.device,&b)
	free_buffer(r.device,&r.level.packed)
	free_buffer(r.device,&r.level.fixed)
	for &b in r.level.vertices do free_buffer(r.device,&b)
	free_pipelines(r)
	for &b in r.level.indices do free_buffer(r.device, &b)
	delete(r.level.pictures)
	delete(r.level.posters)
	r.level = {}
}

free_pipelines :: proc(r:^Renderer) {
	for p in r.level.lit do vk.DestroyPipeline(r.device,p,nil)
	delete(r.level.lit);r.level.lit=nil
	for p in r.level.pulsed do vk.DestroyPipeline(r.device,p,nil)
	delete(r.level.pulsed);r.level.pulsed=nil
	for p in r.level.pipelines do vk.DestroyPipeline(r.device,p,nil)
	delete(r.level.pipelines)
	r.level.pipelines=nil
}

// Attach before the first frame. The caller retains the immutable map data
// and can reattach it to a fresh device after a restart.
attach_map :: proc(r: ^Renderer, level: ^ms.Scene, files: ^fs.System) -> engine.Kind {
	l := &r.level
	if level.max_indices==0 || (l.scene!=nil && (!l.loading || l.scene!=level)) {
		return fail(r,"Invalid map attachment")
	}
	if l.loading {
		// A fast registration can still be followed by a long texture upload.
		// Keep the page buffers alive until those pictures are available.
		show_page(r) or_return
		if l.page_after!=0 {
			sync_images(r,files) or_return
			show_page(r) or_return
			l.page_after=0
		}
		check(r,vk.QueueWaitIdle(r.queue),"Finish loading views") or_return
		for &b in l.vertices do free_buffer(r.device,&b)
		for &b in l.indices do free_buffer(r.device,&b)
		if level.reverse_depth || level.daylight.enabled || level.has_finish || level.shine!="" do free_pipelines(r)
		l.loading=false
	} else {
		l.scene=level
		l.white=add_picture(r,Pixels{1,1,[]byte{255,255,255,255}},false) or_return
	}
	{
		blades:=ms.plant(level,&l.grass)
		defer delete(blades)
		if len(blades)>0 do upload_vertices(r,&l.blades,mem.slice_to_bytes(blades[:])) or_return
	}
	{
		level.finish_pages=supports_finish_page(r)
		vertices:=ms.pack_world(level)
		defer delete(vertices)
		if len(vertices)>0 do upload_vertices(r,&l.fixed,mem.slice_to_bytes(vertices)) or_return
	}
	{
		indices:=ms.pack_indices(level)
		defer delete(indices)
		if len(indices)>0 do upload_vertices(r,&l.packed,mem.slice_to_bytes(indices),true) or_return
	}
	if len(level.copies.vertices)>0 {
		upload_vertices(r,&l.model_vertices,mem.slice_to_bytes(level.copies.vertices[:])) or_return
		upload_vertices(r,&l.model_indices,mem.slice_to_bytes(level.copies.indices[:]),true) or_return
		capacity:=ms.MAX_COPIES
		if level.daylight.enabled do capacity+=ms.SUN_PARTS
		for &b in l.poses do mapped_buffer(r,&b,vk.DeviceSize(capacity*size_of(ms.Pose)),{.VERTEX_BUFFER}) or_return
	}
	if level.daylight.enabled do create_sun(r) or_return
	map_buffers(r,level.max_vertices,level.max_indices) or_return
	blob:=ms.light_image()
	l.dlight=add_picture(r,Pixels{16,16,blob[:]},false,true) or_return
	size := level.tile_count*ms.TILE_SIZE
	atlas := Pixels{size,size,ms.atlas(level)}
	defer delete(atlas.rgba)
	l.atlas = add_picture(r,atlas,false) or_return
	if len(level.fogs)>0 {
		pixels:=ms.fog_pixels()
		defer delete(pixels)
		l.fog=add_picture(r,Pixels{256,32,pixels},false,true) or_return
	}
	if level.shine!="" do load_shine(r,files) or_return
	sync_images(r,files) or_return
	// A level can have no external sources and still have atlas and
	// built-in uploads. Build the window pipelines while those complete.
	flush_uploads(r) or_return
	// A new map brings a new immutable lamp table, even between two night maps.
	if r.target.night.enabled || level.night.enabled do r.dirty=true
	if r.window!=nil do prepare_target(r) or_return
	if r.target.pass!=0 do create_pipeline(r) or_return
	return check(r,vk.QueueWaitIdle(r.queue),"Finish map uploads")
}

// LightScaleTexture operates after picmip reduction and before generating mips.
intensify :: proc(rgba:[]byte,scale:f32) {
	if scale<=1 {return}
	for i:=0;i<len(rgba);i+=4 {
		for &v in rgba[i:i+3] do v=byte(min(255,f32(v)*scale))
	}
}

// Registration is append-only for a level. Existing descriptor sets and
// pipelines remain valid for earlier frames still in flight.
sync_images :: proc(r:^Renderer,files:^fs.System) -> engine.Kind {
	l:=&r.level
	level:=l.scene
	if !l.loading && level.has_finish && l.shine.set==0 {
		upload_room(r,{},nil) or_return
		flush_uploads(r) or_return
	}
	start:=len(l.pictures)
	if start==len(level.sources) {return .None}
	grid_id := -1
	for i in start..<len(level.sources) {
		if r.window!=nil && (i-start)%32==31 do sdl.PumpEvents()
		if l.page_after!=0 do show_page(r) or_return
		source:=level.sources[i]
		if strings.equal_fold(source.name,"*identityLight") {
			v:=byte(255>>level.settings.overbright)
			id:=add_picture(r,Pixels{1,1,[]byte{v,v,v,255}},false) or_return
			append(&l.pictures,id)
			continue
		}
		p,found := load_source(files,source) or_return
		defer delete(p.rgba)
		if !found {
			if source.flags&ms.FINISH_IMAGE!=0 do fmt.eprintln("Missing material picture",source.name)
			if grid_id < 0 { grid_id = add_picture(r,p) or_return }
			append(&l.pictures,grid_id)
			l.missing += 1
			continue
		}
		if level.settings.map_grey>0 && i>=level.map_first && i<level.map_end && !source.video && source.flags&ms.FINISH_IMAGE==0 {
			ms.desaturate(p.rgba,level.settings.map_grey)
		}
		// Sky and explicitly unscaled stages retain level zero.
		base := picture_base(p, !source.video && source.flags&ms.NATIVE_IMAGE==0, source.flags&sh.PICMIP!=0 ? r.textures.picmip : 0,r.textures.weighted_mips)
		if source.flags&(sh.MIP|ms.TOY_IMAGE|ms.FINISH_IMAGE)==sh.MIP do intensify(base.rgba,r.textures.intensity)
		id := add_picture(r,base,source.flags&sh.MIP!=0,source.flags&sh.CLAMP!=0) or_return
		append(&l.pictures,id)
	}
	append(&l.posters,..l.pictures[start:])
	// New images are appended, never substituted under a pending draw.
	// Transfer barriers and the following draw share the graphics queue.
	return flush_uploads(r)
}

map_frame :: proc(r: ^Renderer, size: vk.Extent2D, view: ms.View) -> (bool,engine.Kind) {
	if size.width == 0 || size.height == 0 { return false,.None }
	l := &r.level
	l.camera = ms.camera(view,f32(size.width)/f32(size.height))
	ms.collect(l.scene,&l.camera)
	return frame(r,size,nil)
}

// Validate both mappings before writing either buffer.
copy_geometry :: proc(ib,vb:^Buffer,indices,vertices:[]byte) -> bool {
	if vk.DeviceSize(len(indices))>ib.mapped_size || vk.DeviceSize(len(vertices))>vb.mapped_size {return false}
	copy((cast([^]byte)ib.mapped)[:len(indices)],indices)
	copy((cast([^]byte)vb.mapped)[:len(vertices)],vertices)
	return true
}

map_picture :: proc(l:^Map_State,picture:int)->int {
	id:=l.white
	if picture==ms.ATLAS {id=l.atlas}
	else if picture==ms.FOG {id=l.fog}
	else if picture==ms.DLIGHT {id=l.dlight}
	else if picture<=ms.VIDEO {id=l.video[ms.VIDEO-picture].current}
	else if picture>=0 {id=l.pictures[picture]}
	if l.scene.settings.no_bind do id=l.dlight
	return id
}

draw_map :: proc(r: ^Renderer, cmd: vk.CommandBuffer) {
	l := &r.level
	s := l.scene
	if len(s.batches)==0 && len(s.spans)==0 { return }
	// frame has waited for this slot's fence before we touch its index data.
	b := &l.indices[r.next]
	vb:=&l.vertices[r.next]
	if !copy_geometry(b,vb,mem.slice_to_bytes(s.indices[:]),mem.slice_to_bytes(s.output[:])) {
		ms.overflow(s)
		return
	}
	if len(s.copies.poses)>0 {
		buf:=&l.poses[r.next]
		data:=mem.slice_to_bytes(s.copies.poses[:])
		if len(data)>int(buf.mapped_size) {ms.overflow(s);return}
		copy((cast([^]byte)buf.mapped)[:len(data)],data)
	}
	offset:vk.DeviceSize
	bound:vk.Buffer
	index_buffer:=b.handle
	vk.CmdBindIndexBuffer(cmd,index_buffer,0,.UINT32)
	last:vk.Pipeline
	camera:=&l.camera
	span:=0
	toys:=false
	vp:=vk.Viewport{width=f32(r.target.size.width),height=f32(r.target.size.height),maxDepth=1}
	if len(s.spans)==0 {
		camera.mist_strength=s.mist.strength
		push_air(r,cmd,camera,vp,true)
		if len(l.grass.patches)>0 do draw_grass(r,cmd,camera,vp.width)
	}
	for i in 0..=len(s.batches) {
		for {
			// Panes need the baked world behind them. Finish a view before
			// moving the viewport or submitting the first translucent effect.
			if toys && (i==len(s.batches) || span<len(s.spans) && s.spans[span].first==i || s.batches[i].sort>3) {
				draw_toys(r,cmd,camera,span-1,&vp)
				toys=false
				bound,last,index_buffer=0,0,0
			}
			if r.target.night.enabled && (i==len(s.batches) || span<len(s.spans) && s.spans[span].first==i) {
				if span==0 && len(s.spans)==0 || span>0 && s.spans[span-1].world_view {
					draw_night(r,cmd,camera,vp)
					last=0
				}
			}
			if span==len(s.spans) || s.spans[span].first!=i {break}
			view:=&s.spans[span]
			span+=1
			camera=&view.camera
			toys=view.world_view && len(s.toys.draws)>0
			vp=vk.Viewport{x=f32(view.x),y=f32(view.y),width=f32(view.width),height=f32(view.height),maxDepth=1}
			push_air(r,cmd,camera,vp,view.world_view)
			vk.CmdSetViewport(cmd,0,1,&vp)
			rect:=visible_rect(view.x,view.y,view.width,view.height,r.target.size)
			vk.CmdSetScissor(cmd,0,1,&rect)
			if view.clear_depth && rect.extent.width!=0 && rect.extent.height!=0 {
				clear:=vk.ClearAttachment{aspectMask={.DEPTH}}
				if has_stencil(r) && !r.target.measure do clear.aspectMask+={.STENCIL}
				clear.clearValue.depthStencil={s.reverse_depth ? 0 : 1,0}
				area:=vk.ClearRect{rect=rect,layerCount=1}
				vk.CmdClearAttachments(cmd,1,&clear,1,&area)
				if view.flash!=0 {
					grey:=f32(view.flash-1)/255
					color:=vk.ClearAttachment{aspectMask={.COLOR}}
					color.clearValue.color.float32={grey,grey,grey,1}
					vk.CmdClearAttachments(cmd,1,&color,1,&area)
				}
			}
			if view.world_view && len(l.grass.patches)>0 {
				draw_grass(r,cmd,camera,vp.width)
				bound=0
				last=0
			}
			if view.world_view && (len(l.cells.slots)>0 || len(s.copies.draws)>0) {
				draw_cells(r,cmd,camera)
				if len(s.copies.draws)>0 do draw_models(r,cmd,camera,span-1)
				bound=0
				last=0
				index_buffer=0
			}
		}
		if i==len(s.batches) {break}
		batch:=s.batches[i]
		if s.settings.debug_sort>0 && batch.sort>s.settings.debug_sort {continue}
		if set_depth_range(&vp,batch.sky,batch.weapon,s.reverse_depth) {
			vk.CmdSetViewport(cmd,0,1,&vp)
		}
		pipeline:=surface_pipeline(l,batch.mode,!batch.sky && !batch.weapon && span>0 && s.spans[span-1].world_view)
		if last!=pipeline {
			vk.CmdBindPipeline(cmd,.GRAPHICS,pipeline)
			if s.modes[batch.mode].offset {
				sign:=f32(s.reverse_depth ? -1 : 1)
				vk.CmdSetDepthBias(cmd,sign*s.settings.units,0,sign*s.settings.factor)
			}
			last=pipeline
		}
		mvp:=batch.sky ? camera.sky : camera.transform
		vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&mvp)
		options:=s.modes[batch.mode].state>>28
		if !l.loading && s.modes[batch.mode].state&ms.FINISH!=0 {
			options|=bind_finish(r,cmd,batch.finish)
			if s.modes[batch.mode].state&ms.CURVED==ms.CURVED {
				delta:=vk.DeviceSize(batch.finish>>40)*size_of(ms.Draw_Vertex)
				binding:=u32(1)
				if s.modes[batch.mode].state&ms.PAGE!=0 do binding=2
				vk.CmdBindVertexBuffers(cmd,binding,1,&l.fixed.handle,&delta)
			}
		} else if l.shine.baked && s.modes[batch.mode].state&ms.SHINE!=0 {
			options|=((s.modes[batch.mode].state>>9)&127)<<8
			vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,3,1,&l.shine.set,0,nil)
		}
		// Alpha tests use 0, 1, 2 or 4. Painted domes use 6 and sky boxes 7.
		if batch.sky && s.air.enabled do options=7
		if s.mist.limit>0 && s.dome>=0 && batch.picture==s.dome && s.modes[batch.mode].state&ms.PAGE==0 do options=6
		vk.CmdPushConstants(cmd,r.layout,{.VERTEX},64,4,&options)
		picture:=batch.picture
		if s.modes[batch.mode].state&ms.PAGE!=0 {
			g:=&s.groups[picture]
			picture=g.passes[0].pictures[0]
			other:=map_picture(l,g.passes[1].pictures[0])
			set:=u32(2)
			if s.modes[batch.mode].state&ms.FINISH!=0 do set=4
			vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,set,1,&r.pictures[other].set,0,nil)
			delta:=vk.DeviceSize(g.passes[1].fixed-g.passes[0].fixed)*size_of(ms.Draw_Vertex)
			vk.CmdBindVertexBuffers(cmd,1,1,&l.fixed.handle,&delta)
		}
		id:=map_picture(l,picture)
		vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&r.pictures[id].set,0,nil)
		buffer:=batch.fixed ? l.fixed.handle : vb.handle
		if buffer!=bound {
			vk.CmdBindVertexBuffers(cmd,0,1,&buffer,&offset)
			bound=buffer
		}
		ib:=batch.resident ? l.packed.handle : b.handle
		if index_buffer!=ib {
			vk.CmdBindIndexBuffer(cmd,ib,0,.UINT32)
			index_buffer=ib
		}
		vk.CmdDrawIndexed(cmd,batch.count,1,batch.first,batch.base,0)
	}
}

// As in RB_StageIteratorSky, collapse depth after perspective division.
// Setting clip z to w can still leave different depths across triangles.
set_depth_range :: proc(vp:^vk.Viewport,sky,weapon:bool,reverse:=false) -> bool {
	lo:=f32(sky ? 1 : 0)
	hi:=f32(weapon && !sky ? 0.3 : 1)
	if reverse do lo,hi=1-hi,1-lo
	if vp.minDepth==lo && vp.maxDepth==hi {return false}
	vp.minDepth,vp.maxDepth=lo,hi
	return true
}

// Scissors and clears must lie inside the target. Viewports need not.
visible_rect :: proc(x,y,w,h:i32,size:vk.Extent2D) -> vk.Rect2D {
	x0,y0:=clamp(x,0,i32(size.width)),clamp(y,0,i32(size.height))
	x1,y1:=clamp(x+w,x0,i32(size.width)),clamp(y+h,y0,i32(size.height))
	return {offset={x0,y0},extent={u32(x1-x0),u32(y1-y0)}}
}

// The client fills the game through api.Calls between begin_frame and
// game_frame. Attach the scene after end_level and before creating targets.
game_frame :: proc(r:^Renderer,g:^ms.Game) -> (drawn:bool,kind:engine.Kind) {
	if !g.ready || r.level.scene!=&g.scene {return false,fail(r,"Unattached game scene")}
	sync_images(r,g.files) or_return
	sync_video(r,g) or_return
	if g.scene.settings.images!=0 do show_images(r,g) or_return
	if r.target.pass!=0 && len(r.level.pipelines)!=len(g.scene.modes) do create_pipeline(r) or_return
	return frame(r,{u32(g.config.width),u32(g.config.height)},nil)
}

// Show the registered level images in rows of twenty, optionally scaled
// relative to a 512 pixel image. The white shader supplies the 2D quad.
show_images :: proc(r:^Renderer,g:^ms.Game)->engine.Kind {
	s:=&g.scene
	clear(&s.batches);clear(&s.spans);clear(&s.output);clear(&s.indices)
	g.color=255
	w,h:=f32(g.config.width)/20,f32(g.config.height)/15
	for id,i in r.level.pictures {
		if i>=300 {break}
		x,y:=w,h
		if s.settings.images==2 {
			x*=f32(r.pictures[id].width)/512
			y*=f32(r.pictures[id].height)/512
		}
		start:=len(s.batches)
		ms.draw_stretch_pic(g,w*f32(i%20),h*f32(i/20),x,y,0,0,1,1,g.beam) or_return
		if len(s.batches)>start do s.batches[start].picture=i
	}
	return .None
}

// Draw each material once for all visible instances of a detail level.
draw_models :: proc(r:^Renderer,cmd:vk.CommandBuffer,c:^ms.Camera,span:int) {
	l:=&r.level
	buffers:=[2]vk.Buffer{l.model_vertices.handle,l.poses[r.next].handle}
	offsets:[2]vk.DeviceSize
	vk.CmdBindVertexBuffers(cmd,0,2,&buffers[0],&offsets[0])
	vk.CmdBindIndexBuffer(cmd,l.model_indices.handle,0,.UINT32)
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&c.transform)
	last,image:= -1,-1
	for draw in l.scene.copies.draws {
		if draw.span!=span {continue}
		part:=draw.part
		changed:=part.mode!=last
		if changed {
			last=part.mode
			vk.CmdBindPipeline(cmd,.GRAPHICS,surface_pipeline(l,last,true))
		}
		if changed || l.scene.modes[last].state&ms.FINISH!=0 {
			options:=l.scene.modes[last].state>>28
			if l.scene.modes[last].state&ms.FINISH!=0 do options|=bind_finish(r,cmd,part.finish)
			vk.CmdPushConstants(cmd,r.layout,{.VERTEX},64,4,&options)
		}
		id:=l.white
		if part.picture>=0 do id=l.pictures[part.picture]
		if id!=image {
			vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&r.pictures[id].set,0,nil)
			image=id
		}
		vk.CmdDrawIndexed(cmd,part.count,draw.count,part.first,0,draw.first)
	}
}

draw_toys :: proc(r:^Renderer,cmd:vk.CommandBuffer,c:^ms.Camera,span:int,vp:^vk.Viewport) {
	l:=&r.level
	buffers:=[2]vk.Buffer{l.model_vertices.handle,l.poses[r.next].handle}
	offsets:[2]vk.DeviceSize
	vk.CmdBindVertexBuffers(cmd,0,2,&buffers[0],&offsets[0])
	vk.CmdBindIndexBuffer(cmd,l.model_indices.handle,0,.UINT32)
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&c.transform)
	last,image,mask:= -1,-2,-2
	// Each assembly has an opaque core, far walls, then near walls.
	// Repeat at weapon depth only after the world assembly is complete.
	// Record the closest resin surface only after blending, so even a
	// single-sheet pane shields the toy from the air beyond it.
	for pass in 0..<8 {
		layer:=pass%4
		if layer==3 && !l.scene.night.enabled do continue
		for d in l.scene.toys.draws {
			draw:=d.draw
			if draw.span!=span || d.hand!=(pass>=4) || d.pane!=(layer!=0) do continue
			if set_depth_range(vp,false,d.hand,l.scene.reverse_depth) do vk.CmdSetViewport(cmd,0,1,vp)
			p:=draw.part
			if layer==1 do p.mode=l.scene.toys.far_wall
			if layer==3 do p.mode=l.scene.toys.depth
			if p.mode!=last {
				last=p.mode
				vk.CmdBindPipeline(cmd,.GRAPHICS,surface_pipeline(l,last,true))
			}
			if image!=p.picture {
				image=p.picture
				id:=l.white if image<0 else l.pictures[image]
				vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&r.pictures[id].set,0,nil)
			}
			if mask!=d.mask {
				mask=d.mask
				id:=l.white if mask<0 else l.pictures[mask]
				vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,2,1,&r.pictures[id].set,0,nil)
			}
			vk.CmdDrawIndexed(cmd,p.count,draw.count,p.first,0,draw.first)
		}
	}
}
