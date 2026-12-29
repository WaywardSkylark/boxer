// SPDX-License-Identifier: GPL-2.0-or-later
package render

import la "core:math/linalg"
import "core:math"
import "core:mem"
import vk "vendor:vulkan"
import ms "mapscene"
import engine "../core"

SUN_SIZE :: 512
Sun_Params :: struct {
	light:la.Matrix4f32,
	direction,warmth,sky,ground,shade:[4]f32,
	feet:[12][3][4]f32,
	lamps:[8][4]f32,
	pulses:[2]ms.Pulse,
}
#assert(size_of(Sun_Params)==(4+5+36+8+16)*16)
Sun_Frame :: struct {
	params,poses:Buffer,
	sets:[2]vk.DescriptorSet,
}
Sun_Map :: struct {
	pass:vk.RenderPass,
	fb:vk.Framebuffer,
	depth:Image,
	pipeline:vk.Pipeline,
	pool:vk.DescriptorPool,
	sampler:vk.Sampler,
	frames:[FRAME_COUNT]Sun_Frame,
}

sun_layout :: proc(r:^Renderer)->engine.Kind {
	b:=[2]vk.DescriptorSetLayoutBinding{
		{binding=0,descriptorType=.UNIFORM_BUFFER,descriptorCount=1,stageFlags={.VERTEX,.FRAGMENT}},
		{binding=1,descriptorType=.COMBINED_IMAGE_SAMPLER,descriptorCount=1,stageFlags={.FRAGMENT}},
	}
	info:=vk.DescriptorSetLayoutCreateInfo{sType=.DESCRIPTOR_SET_LAYOUT_CREATE_INFO,bindingCount=2,pBindings=&b[0]}
	return check(r,vk.CreateDescriptorSetLayout(r.device,&info,nil,&r.sun_layout),"Sun layout")
}

free_sun :: proc(r:^Renderer) {
	a:=&r.level.sun
	d:=r.device
	vk.DestroyDescriptorPool(d,a.pool,nil)
	vk.DestroySampler(d,a.sampler,nil)
	for &f in a.frames {
		free_buffer(d,&f.params)
		free_buffer(d,&f.poses)
	}
	vk.DestroyPipeline(d,a.pipeline,nil)
	vk.DestroyFramebuffer(d,a.fb,nil)
	vk.DestroyRenderPass(d,a.pass,nil)
	destroy_image(d,a.depth)
}

sun_depth :: proc(r:^Renderer,format:vk.Format)->engine.Kind {
	a:=&r.level.sun
	make_image(r,&r.images,&a.depth,{SUN_SIZE,SUN_SIZE},format,{.SAMPLED,.DEPTH_STENCIL_ATTACHMENT},{.DEPTH}) or_return
	desc:=vk.AttachmentDescription{format=format,samples={._1},loadOp=.CLEAR,storeOp=.STORE,stencilLoadOp=.DONT_CARE,
		stencilStoreOp=.DONT_CARE,initialLayout=.UNDEFINED,finalLayout=.SHADER_READ_ONLY_OPTIMAL}
	ref:=vk.AttachmentReference{0,.DEPTH_STENCIL_ATTACHMENT_OPTIMAL}
	sub:=vk.SubpassDescription{pipelineBindPoint=.GRAPHICS,pDepthStencilAttachment=&ref}
	// Both frames in flight share this depth map. Finish reading the previous
	// map before clearing, finish the new writes before sampling.
	stages:=vk.PipelineStageFlags{.EARLY_FRAGMENT_TESTS,.LATE_FRAGMENT_TESTS}
	deps:=[2]vk.SubpassDependency{
		{srcSubpass=vk.SUBPASS_EXTERNAL,dstSubpass=0,srcStageMask={.FRAGMENT_SHADER},srcAccessMask={.SHADER_READ},
		 dstStageMask=stages,dstAccessMask={.DEPTH_STENCIL_ATTACHMENT_WRITE}},
		{srcSubpass=0,dstSubpass=vk.SUBPASS_EXTERNAL,srcStageMask=stages,srcAccessMask={.DEPTH_STENCIL_ATTACHMENT_WRITE},
		 dstStageMask={.FRAGMENT_SHADER},dstAccessMask={.SHADER_READ}},
	}
	pass:=vk.RenderPassCreateInfo{sType=.RENDER_PASS_CREATE_INFO,attachmentCount=1,pAttachments=&desc,
		subpassCount=1,pSubpasses=&sub,dependencyCount=2,pDependencies=&deps[0]}
	check(r,vk.CreateRenderPass(r.device,&pass,nil,&a.pass),"Sun pass") or_return
	fb:=vk.FramebufferCreateInfo{sType=.FRAMEBUFFER_CREATE_INFO,renderPass=a.pass,attachmentCount=1,
		pAttachments=&a.depth.view,width=SUN_SIZE,height=SUN_SIZE,layers=1}
	check(r,vk.CreateFramebuffer(r.device,&fb,nil,&a.fb),"Sun framebuffer") or_return
	vert:=shader(r,#load("shaders/caster.vert.spv")) or_return
	defer vk.DestroyShaderModule(r.device,vert,nil)
	return graphics(r,vert,0,{state=ms.INSTANCED},&a.pipeline,casting=true)
}

create_sun :: proc(r:^Renderer)->engine.Kind {
	a:=&r.level.sun
	for format in ([]vk.Format{.D16_UNORM,.D32_SFLOAT}) {
		props:vk.FormatProperties
		vk.GetPhysicalDeviceFormatProperties(r.physical,format,&props)
		if .DEPTH_STENCIL_ATTACHMENT in props.optimalTilingFeatures && .SAMPLED_IMAGE in props.optimalTilingFeatures {
			sun_depth(r,format) or_return
			break
		}
	}
	sampler:=vk.SamplerCreateInfo{sType=.SAMPLER_CREATE_INFO,addressModeU=.CLAMP_TO_EDGE,addressModeV=.CLAMP_TO_EDGE,addressModeW=.CLAMP_TO_EDGE}
	check(r,vk.CreateSampler(r.device,&sampler,nil,&a.sampler),"Sun sampler") or_return
	N :: 2*FRAME_COUNT
	sizes:=[2]vk.DescriptorPoolSize{{.UNIFORM_BUFFER,N},{.COMBINED_IMAGE_SAMPLER,N}}
	pool:=vk.DescriptorPoolCreateInfo{sType=.DESCRIPTOR_POOL_CREATE_INFO,maxSets=N,poolSizeCount=2,pPoolSizes=&sizes[0]}
	check(r,vk.CreateDescriptorPool(r.device,&pool,nil,&a.pool),"Sun pool") or_return
	for &f in a.frames {
		mapped_buffer(r,&f.params,size_of(Sun_Params),{.UNIFORM_BUFFER}) or_return
		mapped_buffer(r,&f.poses,ms.SUN_POSES*size_of(ms.Pose),{.VERTEX_BUFFER}) or_return
		for &set,i in f.sets {
			alloc:=vk.DescriptorSetAllocateInfo{sType=.DESCRIPTOR_SET_ALLOCATE_INFO,descriptorPool=a.pool,descriptorSetCount=1,pSetLayouts=&r.sun_layout}
			check(r,vk.AllocateDescriptorSets(r.device,&alloc,&set),"Sun set") or_return
			buf:=vk.DescriptorBufferInfo{buffer=f.params.handle,range=size_of(Sun_Params)}
			image:=vk.DescriptorImageInfo{sampler=a.sampler,imageView=r.pictures[r.level.white].image.view,imageLayout=.SHADER_READ_ONLY_OPTIMAL}
			if i==1 && a.pass!=0 do image.imageView=a.depth.view
			writes:=[2]vk.WriteDescriptorSet{
				{sType=.WRITE_DESCRIPTOR_SET,dstSet=set,descriptorCount=1,descriptorType=.UNIFORM_BUFFER,pBufferInfo=&buf},
				{sType=.WRITE_DESCRIPTOR_SET,dstSet=set,dstBinding=1,descriptorCount=1,descriptorType=.COMBINED_IMAGE_SAMPLER,pImageInfo=&image},
			}
			vk.UpdateDescriptorSets(r.device,2,&writes[0],0,nil)
		}
	}
	return .None
}

sun_params :: proc(s:^ms.Sun,shadow:bool)->(p:Sun_Params) {
	z:=la.normalize(s.direction)
	up:=ms.Vec{0,0,1}
	if abs(z.z)>0.99 do up={0,1,0}
	x:=la.normalize(la.cross(up,z))
	y:=la.cross(z,x)
	for v,i in ([3]ms.Vec{x,y,-z}) {
		k:=(i==2 ? f32(0.5) : 2)/s.width
		for j in 0..<3 do p.light[i,j]=v[j]*k
		offset:=la.dot(s.centre,v)*k
		p.light[i,3]=i==2 ? 0.5-offset : -math.round(offset*(SUN_SIZE/2))/(SUN_SIZE/2)
	}
	p.light[3,3]=1
	p.direction={z.x,z.y,z.z,f32(int(shadow))}
	p.warmth={s.warmth.x,s.warmth.y,s.warmth.z,0}
	p.warmth.w=f32(s.count)
	p.feet=s.feet
	p.sky={s.sky.x,s.sky.y,s.sky.z,0}
	p.ground={s.ground.x,s.ground.y,s.ground.z,0}
	p.shade={s.shade.x,s.shade.y,s.shade.z,0}
	return
}

record_sun :: proc(r:^Renderer,cmd:vk.CommandBuffer) {
	l:=&r.level
	if l.scene==nil || l.scene.daylight.mode==0 do return
	s:=&l.scene.daylight
	a:=&l.sun
	f:=&a.frames[r.next]
	shadow:=s.mode==2 && a.pass!=0 && len(s.draws)>0
	p:=sun_params(s,shadow)
	copy(p.pulses[:],s.pulses[:s.pulse_count])
	if l.scene.toys.cast_done {
		p.shade.w=1
		n:=&l.scene.night
		p.sky.w=f32(n.count)
		for b,i in n.lights[:n.count] {
			p.lamps[i]={b.origin.x,b.origin.y,b.origin.z,1}
		}
	}
	(cast(^Sun_Params)f.params.mapped)^=p
	vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,1,1,&f.sets[int(shadow)],0,nil)
	if !shadow do return
	data:=mem.slice_to_bytes(s.casters[:])
	copy((cast([^]byte)f.poses.mapped)[:len(data)],data)
	clear:=vk.ClearValue{depthStencil={1,0}}
	area:=vk.Rect2D{extent={SUN_SIZE,SUN_SIZE}}
	info:=vk.RenderPassBeginInfo{sType=.RENDER_PASS_BEGIN_INFO,renderPass=a.pass,framebuffer=a.fb,
		renderArea=area,clearValueCount=1,pClearValues=&clear}
	vk.CmdBeginRenderPass(cmd,&info,.INLINE)
	vp:=vk.Viewport{width=SUN_SIZE,height=SUN_SIZE,maxDepth=1}
	vk.CmdSetViewport(cmd,0,1,&vp)
	vk.CmdSetScissor(cmd,0,1,&area)
	vk.CmdBindPipeline(cmd,.GRAPHICS,a.pipeline)
	buffers:=[2]vk.Buffer{l.model_vertices.handle,f.poses.handle}
	offsets:[2]vk.DeviceSize
	vk.CmdBindVertexBuffers(cmd,0,2,&buffers[0],&offsets[0])
	vk.CmdBindIndexBuffer(cmd,l.model_indices.handle,0,.UINT32)
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&p.light)
	for d in s.draws do vk.CmdDrawIndexed(cmd,d.part.count,d.count,d.part.first,0,d.first)
	vk.CmdEndRenderPass(cmd)
}

surface_pipeline :: proc(l:^Map_State,i:int,world:bool)->vk.Pipeline {
	if world && l.scene.daylight.mode>0 && i<len(l.lit) {
		if l.scene.daylight.pulse_count>0 && l.pulsed[i]!=0 do return l.pulsed[i]
		if l.lit[i]!=0 do return l.lit[i]
	}
	return l.pipelines[i]
}
