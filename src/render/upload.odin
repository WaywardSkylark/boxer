// SPDX-License-Identifier: GPL-2.0-or-later
package render

import vk "vendor:vulkan"
import engine "../core"

SLOT_BYTES :: 4<<20
Ring :: struct {
	buffer: Buffer,
	slots: [3]Frame,
	next, used: int,
}

init_ring :: proc(r: ^Renderer) -> engine.Kind {
	mapped_buffer(r, &r.upload.buffer, len(r.upload.slots)*SLOT_BYTES, {.TRANSFER_SRC}) or_return
	for &slot in r.upload.slots do make_frame(r, &slot) or_return
	return .None
}

wait :: proc(r: ^Renderer, f: ^Frame) -> engine.Kind {
	return check(r, vk.WaitForFences(r.device, 1, &f.done, true, max(u64)), "WaitForFences")
}

begin :: proc(r: ^Renderer, f: ^Frame) -> engine.Kind {
	check(r, vk.ResetCommandBuffer(f.cmd, {}), "ResetCommandBuffer") or_return
	info := vk.CommandBufferBeginInfo{sType = .COMMAND_BUFFER_BEGIN_INFO, flags = {.ONE_TIME_SUBMIT}}
	return check(r, vk.BeginCommandBuffer(f.cmd, &info), "BeginCommandBuffer")
}

submit :: proc(r: ^Renderer, f: ^Frame, signal: vk.Semaphore = 0, ready: vk.Semaphore = 0) -> engine.Kind {
	check(r, vk.EndCommandBuffer(f.cmd), "EndCommandBuffer") or_return
	check(r, vk.ResetFences(r.device, 1, &f.done), "ResetFences") or_return
	info := vk.SubmitInfo{sType = .SUBMIT_INFO, commandBufferCount = 1, pCommandBuffers = &f.cmd}
	stage := vk.PipelineStageFlags{.COLOR_ATTACHMENT_OUTPUT}
	acquired := ready
	if acquired != 0 {
		info.waitSemaphoreCount = 1
		info.pWaitSemaphores = &acquired
		info.pWaitDstStageMask = &stage
	}
	sem := signal
	if signal != 0 {
		info.signalSemaphoreCount = 1
		info.pSignalSemaphores = &sem
	}
	return check(r, vk.QueueSubmit(r.queue, 1, &info, f.done), "QueueSubmit")
}

flush_uploads :: proc(r: ^Renderer) -> engine.Kind {
	ring := &r.upload
	if ring.used == 0 { return .None }
	submit(r, &ring.slots[ring.next]) or_return
	ring.next = (ring.next+1)%len(ring.slots)
	ring.used = 0
	return .None
}

// A fence protects each reusable mapped range. A mip can span many ranges.
// Copies and subsequent rendering are ordered on the same graphics queue.
upload_level :: proc(r: ^Renderer, image: vk.Image, level: u32, w, h: int, data: []byte, update:=false, layer:u32=0) -> engine.Kind {
	ring := &r.upload
	stride := w*4
	barrier := vk.ImageMemoryBarrier{sType = .IMAGE_MEMORY_BARRIER, image = image,
		subresourceRange = {aspectMask = {.COLOR}, baseMipLevel = level, levelCount = 1, baseArrayLayer = layer, layerCount = 1},
		srcQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED, dstQueueFamilyIndex = vk.QUEUE_FAMILY_IGNORED,
		oldLayout = .UNDEFINED, newLayout = .TRANSFER_DST_OPTIMAL, dstAccessMask = {.TRANSFER_WRITE}}
	src:=vk.PipelineStageFlags{.TOP_OF_PIPE}
	if update {
		barrier.oldLayout=.SHADER_READ_ONLY_OPTIMAL
		barrier.srcAccessMask={.SHADER_READ}
		src={.FRAGMENT_SHADER}
	}
	for y := 0; y < h; {
		if ring.used+stride > SLOT_BYTES { flush_uploads(r) or_return }
		f := &ring.slots[ring.next]
		if ring.used == 0 {
			wait(r, f) or_return
			begin(r, f) or_return
		}
		lines := min(h-y, (SLOT_BYTES-ring.used)/stride)
		offset := ring.next*SLOT_BYTES + ring.used
		ring.used += stride*lines
		dst := cast([^]byte)ring.buffer.mapped
		copy(dst[offset:offset+stride*lines], data[y*stride:(y+lines)*stride])
		if y == 0 {
			vk.CmdPipelineBarrier(f.cmd, src, {.TRANSFER}, {}, 0, nil, 0, nil, 1, &barrier)
		}
		region := vk.BufferImageCopy{bufferOffset = vk.DeviceSize(offset),
			imageSubresource = {aspectMask = {.COLOR}, mipLevel = level, baseArrayLayer = layer, layerCount = 1},
			imageOffset = {0, i32(y), 0}, imageExtent = {u32(w), u32(lines), 1}}
		vk.CmdCopyBufferToImage(f.cmd, ring.buffer.handle, image, .TRANSFER_DST_OPTIMAL, 1, &region)
		y += lines
		if y == h {
			barrier.oldLayout, barrier.newLayout = .TRANSFER_DST_OPTIMAL, .SHADER_READ_ONLY_OPTIMAL
			barrier.srcAccessMask, barrier.dstAccessMask = {.TRANSFER_WRITE}, {.SHADER_READ}
			vk.CmdPipelineBarrier(f.cmd, {.TRANSFER}, {.FRAGMENT_SHADER}, {}, 0, nil, 0, nil, 1, &barrier)
		}
	}
	return .None
}

// Share the texture staging ring and its fences. One transfer barrier
// after the last chunk covers earlier submissions on the same queue.
upload_vertices :: proc(r:^Renderer,b:^Buffer,data:[]byte,indices:=false) -> engine.Kind {
	usage:vk.BufferUsageFlags={.VERTEX_BUFFER,.TRANSFER_DST}
	access:vk.AccessFlags={.VERTEX_ATTRIBUTE_READ}
	if indices {usage={.INDEX_BUFFER,.TRANSFER_DST};access={.INDEX_READ}}
	allocate_buffer(r,b,vk.DeviceSize(len(data)),usage,{.DEVICE_LOCAL}) or_return
	ring:=&r.upload
	for at:=0;at<len(data); {
		if ring.used==SLOT_BYTES do flush_uploads(r) or_return
		f:=&ring.slots[ring.next]
		if ring.used==0 {
			wait(r,f) or_return
			begin(r,f) or_return
		}
		n:=min(len(data)-at,SLOT_BYTES-ring.used)
		offset:=ring.next*SLOT_BYTES+ring.used
		dst:=cast([^]byte)ring.buffer.mapped
		copy(dst[offset:offset+n],data[at:at+n])
		region:=vk.BufferCopy{srcOffset=vk.DeviceSize(offset),dstOffset=vk.DeviceSize(at),size=vk.DeviceSize(n)}
		vk.CmdCopyBuffer(f.cmd,ring.buffer.handle,b.handle,1,&region)
		ring.used+=n
		at+=n
		if at==len(data) {
			barrier:=vk.BufferMemoryBarrier{sType=.BUFFER_MEMORY_BARRIER,srcAccessMask={.TRANSFER_WRITE},
				dstAccessMask=access,buffer=b.handle,size=vk.DeviceSize(len(data)),
				srcQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED,dstQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED}
			vk.CmdPipelineBarrier(f.cmd,{.TRANSFER},{.VERTEX_INPUT},{},0,nil,1,&barrier,0,nil)
		}
	}
	return .None
}
