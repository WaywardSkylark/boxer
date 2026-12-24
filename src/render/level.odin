// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:mem"
import vk "vendor:vulkan"
import ms "mapscene"
import fs "../files"
import engine "../core"

Map_State :: struct {
	scene: ^ms.Scene,
	camera: ms.Camera,
	vertices: Buffer,
	indices: [FRAME_COUNT]Buffer,
	pictures: []int,
	atlas, missing: int,
}

free_map :: proc(r: ^Renderer) {
	free_buffer(r.device, &r.level.vertices)
	for &b in r.level.indices do free_buffer(r.device, &b)
	delete(r.level.pictures)
	r.level = {}
}

// Upload the fixed vertices once. Only visible indices change per frame.
upload_vertices :: proc(r: ^Renderer, data: []byte) -> engine.Kind {
	b := &r.level.vertices
	size := vk.DeviceSize(len(data))
	info := vk.BufferCreateInfo{sType = .BUFFER_CREATE_INFO, size = size, usage = {.TRANSFER_DST,.VERTEX_BUFFER}}
	check(r, vk.CreateBuffer(r.device, &info, nil, &b.handle), "Vertex buffer") or_return
	req: vk.MemoryRequirements
	vk.GetBufferMemoryRequirements(r.device, b.handle, &req)
	kind, ok := memory_type(r, req, {.DEVICE_LOCAL})
	if !ok { return fail(r, "No local vertex memory") }
	alloc := vk.MemoryAllocateInfo{sType = .MEMORY_ALLOCATE_INFO, allocationSize = req.size, memoryTypeIndex = kind}
	check(r, vk.AllocateMemory(r.device, &alloc, nil, &b.memory), "Vertex memory") or_return
	check(r, vk.BindBufferMemory(r.device, b.handle, b.memory, 0), "Bind vertex buffer") or_return
	ring := &r.upload
	for at := 0; at < len(data); {
		flush_uploads(r) or_return
		f := &ring.slots[ring.next]
		wait(r, f) or_return
		begin(r, f) or_return
		ring.used = min(SLOT_BYTES,len(data)-at)
		offset := ring.next*SLOT_BYTES
		dst := cast([^]byte)ring.buffer.mapped
		copy(dst[offset:offset+ring.used], data[at:at+ring.used])
		region := vk.BufferCopy{vk.DeviceSize(offset),vk.DeviceSize(at),vk.DeviceSize(ring.used)}
		vk.CmdCopyBuffer(f.cmd,ring.buffer.handle,b.handle,1,&region)
		at += ring.used
		if at == len(data) {
			barrier := vk.MemoryBarrier{sType = .MEMORY_BARRIER,srcAccessMask = {.TRANSFER_WRITE},dstAccessMask = {.VERTEX_ATTRIBUTE_READ}}
			vk.CmdPipelineBarrier(f.cmd,{.TRANSFER},{.VERTEX_INPUT},{},1,&barrier,0,nil,0,nil)
		}
	}
	return .None
}

// Attach before the first frame. The caller retains the immutable map data
// and can reattach it to a fresh device after a restart.
attach_map :: proc(r: ^Renderer, level: ^ms.Scene, files: ^fs.System) -> engine.Kind {
	l := &r.level
	if l.scene != nil || len(level.vertices) == 0 || level.max_indices == 0 {
		return fail(r,"Invalid map attachment")
	}
	l.scene = level
	upload_vertices(r,mem.slice_to_bytes(level.vertices[:])) or_return
	for &b in l.indices {
		mapped_buffer(r,&b,vk.DeviceSize(4*level.max_indices),{.INDEX_BUFFER}) or_return
	}
	size := level.tile_count*128
	atlas := Pixels{size,size,ms.atlas(level)}
	defer delete(atlas.rgba)
	l.atlas = add_picture(r,atlas,false) or_return
	l.pictures = make([]int,len(level.sources))
	grid_id, sky_id := -1,-1
	for source,i in level.sources {
		p,found := load_picture(files,source.name) or_return
		defer delete(p.rgba)
		if !found {
			if level.has_sky && i <= level.sky[5] {
				if sky_id < 0 {
					sky_id = add_picture(r,Pixels{1,1,[]byte{45,64,92,255}},false) or_return
				}
				l.pictures[i] = sky_id
			} else {
				if grid_id < 0 { grid_id = add_picture(r,p) or_return }
				l.pictures[i] = grid_id
				l.missing += 1
			}
			continue
		}
		// Default r_picmip 1. Sky and explicitly unscaled stages retain level zero.
		base := p
		if !source.no_mip {
			base.width,base.height = reduce(base.rgba,p.width,p.height)
			base.rgba = base.rgba[:4*base.width*base.height]
		}
		l.pictures[i] = add_picture(r,base) or_return
	}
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
	if len(s.indices) == 0 { return }
	// frame has waited for this slot's fence before we touch its index data.
	b := &l.indices[r.next]
	src := mem.slice_to_bytes(s.indices[:])
	copy((cast([^]byte)b.mapped)[:len(src)],src)
	offset: vk.DeviceSize
	vk.CmdBindVertexBuffers(cmd,0,1,&l.vertices.handle,&offset)
	vk.CmdBindIndexBuffer(cmd,b.handle,0,.UINT32)
	vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,1,1,&r.pictures[l.atlas].set,0,nil)
	for batch,i in s.batches {
		if i == 0 || batch.sky != s.batches[i-1].sky {
			mvp := batch.sky ? l.camera.sky : l.camera.transform
			vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,size_of(mvp),&mvp)
		}
		picture := &r.pictures[l.pictures[batch.picture]]
		vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&picture.set,0,nil)
		vk.CmdDrawIndexed(cmd,batch.count,1,batch.first,0,0)
	}
}
