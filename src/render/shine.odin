// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:fmt"
import "core:mem"
import vk "vendor:vulkan"
import fs "../files"
import engine "../core"

Reflection :: struct {
	image:Image,
	baked:bool,
	params:Buffer,
	set:vk.DescriptorSet,
	pool:vk.DescriptorPool,
	sampler:vk.Sampler,
}

free_shine :: proc(r:^Renderer) {
	a:=&r.level.shine
	vk.DestroyDescriptorPool(r.device,a.pool,nil)
	vk.DestroySampler(r.device,a.sampler,nil)
	destroy_image(r.device,a.image)
	free_buffer(r.device,&a.params)
}

Room :: [3][4]f32
SHINE_SIZE :: 4+size_of(Room)+6*4*(64*64+32*32+16*16+8*8+4*4+2*2+1)

room_box :: proc(data:[]byte)->(box:Room, ok:bool) {
	if len(data)!=SHINE_SIZE || string(data[:4])!="SHN1" do return
	copy(mem.slice_to_bytes(box[:]),data[4:][:size_of(Room)])
	for i in 0..<3 {
		lo,hi,eye:=box[0][i],box[1][i],box[2][i]
		if !(lo> -1e8 && lo<eye && eye<hi && hi<1e8) do return
	}
	return box,true
}

// Missing or invalid optional data leaves the ordinary map pipelines in use.
load_shine :: proc(r:^Renderer,files:^fs.System)->engine.Kind {
	f,found:=fs.open(files,fmt.tprintf("maps/%s.shine",r.level.scene.shine))
	if !found do return .None
	defer fs.close(&f)
	if f.size!=SHINE_SIZE do return .None
	data:=fs.read(files,&f) or_return
	defer delete(data)
	box,ok:=room_box(data[:])
	if !ok do return .None
	return upload_room(r,box,data[4+size_of(Room):])
}

// Maps without a probe use a small neutral horizon. The flag in eye.w
// selects infinite distance and leaves legacy wet-floor stages disabled.
upload_room :: proc(r:^Renderer,box:Room,data:[]byte)->engine.Kind {
	a:=&r.level.shine
	a.baked=len(data)>0
	side,levels:=64,7
	params:=box
	params[2][3]=0
	faces:=[6][4]byte{{66,77,91,255},{66,77,91,255},{66,77,91,255},
	                   {66,77,91,255},{208,222,245,255},{23,21,19,255}}
	pixels:=data
	if !a.baked {
		side,levels=1,1
		params[2][3]=1
		pixels=mem.slice_to_bytes(faces[:])
	}
	make_image(r,&r.images,&a.image,{u32(side),u32(side)},.R8G8B8A8_UNORM,{.TRANSFER_DST,.SAMPLED},{.COLOR},u32(levels),cube=true) or_return
	offset:=0
	for level in 0..<levels {
		n:=side>>u32(level)
		for face in 0..<6 {
			end:=offset+n*n*4
			upload_level(r,a.image.handle,u32(level),n,n,pixels[offset:end],layer=u32(face)) or_return
			offset=end
		}
	}
	sampler:=vk.SamplerCreateInfo{sType=.SAMPLER_CREATE_INFO,addressModeU=.CLAMP_TO_EDGE,addressModeV=.CLAMP_TO_EDGE,addressModeW=.CLAMP_TO_EDGE,
		minFilter=.LINEAR,magFilter=.LINEAR,mipmapMode=.NEAREST,maxLod=6}
	check(r,vk.CreateSampler(r.device,&sampler,nil,&a.sampler),"Reflection sampler") or_return
	sizes:=[2]vk.DescriptorPoolSize{{.UNIFORM_BUFFER,1},{.COMBINED_IMAGE_SAMPLER,1}}
	pool:=vk.DescriptorPoolCreateInfo{sType=.DESCRIPTOR_POOL_CREATE_INFO,maxSets=1,poolSizeCount=2,pPoolSizes=&sizes[0]}
	check(r,vk.CreateDescriptorPool(r.device,&pool,nil,&a.pool),"Reflection pool") or_return
	mapped_buffer(r,&a.params,size_of(Room),{.UNIFORM_BUFFER}) or_return
	(cast(^Room)a.params.mapped)^=params
	alloc:=vk.DescriptorSetAllocateInfo{sType=.DESCRIPTOR_SET_ALLOCATE_INFO,descriptorPool=a.pool,descriptorSetCount=1,pSetLayouts=&r.sun_layout}
	check(r,vk.AllocateDescriptorSets(r.device,&alloc,&a.set),"Reflection set") or_return
	buf:=vk.DescriptorBufferInfo{buffer=a.params.handle,range=size_of(Room)}
	image:=vk.DescriptorImageInfo{sampler=a.sampler,imageView=a.image.view,imageLayout=.SHADER_READ_ONLY_OPTIMAL}
	writes:=[2]vk.WriteDescriptorSet{
		{sType=.WRITE_DESCRIPTOR_SET,dstSet=a.set,descriptorCount=1,descriptorType=.UNIFORM_BUFFER,pBufferInfo=&buf},
		{sType=.WRITE_DESCRIPTOR_SET,dstSet=a.set,dstBinding=1,descriptorCount=1,descriptorType=.COMBINED_IMAGE_SAMPLER,pImageInfo=&image},
	}
	vk.UpdateDescriptorSets(r.device,2,&writes[0],0,nil)
	return .None
}

// The two paths use the same mask slot as the toy pipeline. Bind a valid
// descriptor even when uniform values replace the mask.
bind_finish :: proc(r:^Renderer,cmd:vk.CommandBuffer,finish:u64)->u32 {
	l:=&r.level
	id:=l.white
	options:=u32(finish>>16)
	if mask:=finish&0xffff;mask!=0 {
		id=l.pictures[mask-1]
		options|=1<<11
	}
	sets:=[2]vk.DescriptorSet{r.pictures[id].set,l.shine.set}
	vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,2,2,&sets[0],0,nil)
	return options<<8
}
