// SPDX-License-Identifier: GPL-2.0-or-later
package render

import vk "vendor:vulkan"
import engine "../core"

// Only optimal images share a block. Mapped buffers are separate, so no
// linear/optimal granularity padding is needed. Each arena has one lifetime.
Block :: struct {
	memory: vk.DeviceMemory,
	kind: u32,
	used, size: vk.DeviceSize,
}
Arena :: [dynamic]Block
Image :: struct { handle: vk.Image, view: vk.ImageView }
Buffer :: struct { handle: vk.Buffer, memory: vk.DeviceMemory, mapped: rawptr, mapped_size:vk.DeviceSize, invalidate:bool }

memory_type :: proc(r: ^Renderer, req: vk.MemoryRequirements, flags: vk.MemoryPropertyFlags) -> (u32, bool) {
	for i: u32 = 0; i < r.memory.memoryTypeCount; i += 1 {
		if req.memoryTypeBits & (1 << i) != 0 && flags <= r.memory.memoryTypes[i].propertyFlags {
			return i, true
		}
	}
	return 0, false
}

bind :: proc(r: ^Renderer, arena: ^Arena, image: vk.Image) -> engine.Kind {
	req: vk.MemoryRequirements
	vk.GetImageMemoryRequirements(r.device, image, &req)
	kind, ok := memory_type(r, req, {.DEVICE_LOCAL})
	if !ok { return fail(r, "No compatible device memory") }
	for &block in arena^ {
		if block.kind != kind { continue }
		at := (block.used + req.alignment - 1) &~ (req.alignment - 1)
		if at + req.size > block.size { continue }
		block.used = at + req.size
		return check(r, vk.BindImageMemory(r.device, image, block.memory, at), "BindImageMemory")
	}
	block := Block{kind = kind, used = req.size, size = max(req.size, 16<<20)}
	info := vk.MemoryAllocateInfo{sType = .MEMORY_ALLOCATE_INFO, allocationSize = block.size, memoryTypeIndex = kind}
	check(r, vk.AllocateMemory(r.device, &info, nil, &block.memory), "Allocate image block") or_return
	append(arena, block)
	return check(r, vk.BindImageMemory(r.device, image, block.memory, 0), "BindImageMemory")
}

view :: proc(r: ^Renderer, image: ^Image, format: vk.Format, aspect: vk.ImageAspectFlags, levels: u32, cube:=false) -> engine.Kind {
	info := vk.ImageViewCreateInfo{sType = .IMAGE_VIEW_CREATE_INFO, image = image.handle, format = format, viewType = .D2,
		subresourceRange = {aspectMask = aspect, levelCount = levels, layerCount = 1}}
	if cube {info.viewType=.CUBE;info.subresourceRange.layerCount=6}
	return check(r, vk.CreateImageView(r.device, &info, nil, &image.view), "CreateImageView")
}

make_image :: proc(r: ^Renderer, arena: ^Arena, image: ^Image, size: vk.Extent2D, format: vk.Format,
                   usage: vk.ImageUsageFlags, aspect: vk.ImageAspectFlags, levels: u32 = 1, samples:=vk.SampleCountFlags{._1}, cube:=false) -> engine.Kind {
	info := vk.ImageCreateInfo{sType = .IMAGE_CREATE_INFO, imageType = .D2, format = format,
		extent = {size.width, size.height, 1}, mipLevels = levels, arrayLayers = 1, samples = samples,
		tiling = .OPTIMAL, usage = usage, sharingMode = .EXCLUSIVE, initialLayout = .UNDEFINED}
	if cube {info.flags={.CUBE_COMPATIBLE};info.arrayLayers=6}
	check(r, vk.CreateImage(r.device, &info, nil, &image.handle), "CreateImage") or_return
	bind(r, arena, image.handle) or_return
	return view(r, image, format, aspect, levels,cube)
}

destroy_image :: proc(d: vk.Device, image: Image) {
	vk.DestroyImageView(d, image.view, nil)
	vk.DestroyImage(d, image.handle, nil)
}

free_arena :: proc(d: vk.Device, arena: ^Arena) {
	for block in arena^ do vk.FreeMemory(d, block.memory, nil)
	delete(arena^)
	arena^ = nil
}

// CPU reads of an uncached mapping can cost more than drawing the picture.
// Prefer cached readback even if it needs invalidation after the fence.
buffer_type :: proc(r: ^Renderer, req: vk.MemoryRequirements, flags: vk.MemoryPropertyFlags, readback: bool) -> (u32, bool) {
	if readback {
		if k, ok := memory_type(r, req, {.HOST_VISIBLE, .HOST_CACHED, .HOST_COHERENT}); ok do return k, true
		if k, ok := memory_type(r, req, {.HOST_VISIBLE, .HOST_CACHED}); ok do return k, true
	}
	return memory_type(r, req, flags)
}

allocate_buffer :: proc(r: ^Renderer, b: ^Buffer, size: vk.DeviceSize, usage: vk.BufferUsageFlags, flags:vk.MemoryPropertyFlags, readback := false) -> engine.Kind {
	info := vk.BufferCreateInfo{sType = .BUFFER_CREATE_INFO, size = size, usage = usage, sharingMode = .EXCLUSIVE}
	check(r, vk.CreateBuffer(r.device, &info, nil, &b.handle), "CreateBuffer") or_return
	req: vk.MemoryRequirements
	vk.GetBufferMemoryRequirements(r.device, b.handle, &req)
	kind, ok := buffer_type(r, req, flags, readback)
	if !ok { return fail(r, "No compatible buffer memory") }
	b.invalidate = readback && .HOST_COHERENT not_in r.memory.memoryTypes[kind].propertyFlags
	alloc := vk.MemoryAllocateInfo{sType = .MEMORY_ALLOCATE_INFO, allocationSize = req.size, memoryTypeIndex = kind}
	check(r, vk.AllocateMemory(r.device, &alloc, nil, &b.memory), "Allocate buffer memory") or_return
	return check(r, vk.BindBufferMemory(r.device, b.handle, b.memory, 0), "BindBufferMemory")
}

mapped_buffer :: proc(r: ^Renderer, b: ^Buffer, size: vk.DeviceSize, usage: vk.BufferUsageFlags) -> engine.Kind {
	allocate_buffer(r,b,size,usage,{.HOST_VISIBLE,.HOST_COHERENT}) or_return
	check(r, vk.MapMemory(r.device, b.memory, 0, size, {}, &b.mapped), "MapMemory") or_return
	b.mapped_size=size
	return .None
}

// Each readback owns a whole allocation. Include any padding to the
// non-coherent atom boundary in both the map and the invalidation.
picture_buffer :: proc(r: ^Renderer, b: ^Buffer, size: vk.DeviceSize) -> engine.Kind {
	allocate_buffer(r, b, size, {.TRANSFER_DST}, {.HOST_VISIBLE, .HOST_COHERENT}, readback = true) or_return
	check(r, vk.MapMemory(r.device, b.memory, 0, vk.DeviceSize(vk.WHOLE_SIZE), {}, &b.mapped), "Map picture") or_return
	b.mapped_size = size
	return .None
}

read_picture :: proc(r: ^Renderer, b: ^Buffer) -> engine.Kind {
	if !b.invalidate do return .None
	m := vk.MappedMemoryRange{sType = .MAPPED_MEMORY_RANGE, memory = b.memory, size = vk.DeviceSize(vk.WHOLE_SIZE)}
	return check(r, vk.InvalidateMappedMemoryRanges(r.device, 1, &m), "Invalidate picture")
}

free_buffer :: proc(d: vk.Device, b: ^Buffer) {
	if b.mapped != nil do vk.UnmapMemory(d, b.memory)
	vk.DestroyBuffer(d, b.handle, nil)
	vk.FreeMemory(d, b.memory, nil)
	b^ = {}
}
