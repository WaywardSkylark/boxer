// SPDX-License-Identifier: GPL-2.0-or-later
package render

import vk "vendor:vulkan"
import engine "../core"

// Loading screens and the completed map share the same baked lighting.
// Keep the final pass in sync with that scene, even during a mode switch.
display_bits :: proc(r:^Renderer) -> uint {
	if r.level.scene==nil {return 0}
	return r.level.scene.settings.overbright
}

greyscale :: proc(r:^Renderer) -> f32 {
	if r.level.scene==nil {return 0}
	return r.level.scene.settings.grey
}

needs_gamma :: proc(r:^Renderer) -> bool {
	return r.target.night.copy || r.gamma!=1 || display_bits(r)!=0 || greyscale(r)!=0
}

set_gamma :: proc(r:^Renderer,value:f32) {
	was:=needs_gamma(r)
	r.gamma=value
	if was!=needs_gamma(r) do r.dirty=true
}

Gamma :: struct {
	pass:vk.RenderPass,
	pipeline:vk.Pipeline,
	pool:vk.DescriptorPool,
	sampler:vk.Sampler,
}

gamma_setup :: proc(r:^Renderer)->engine.Kind {
	t:=&r.target
	g:=&t.gamma
	desc:=vk.AttachmentDescription{format=t.format,samples={._1},loadOp=.DONT_CARE,storeOp=.STORE,
		stencilLoadOp=.DONT_CARE,stencilStoreOp=.DONT_CARE,initialLayout=.UNDEFINED,finalLayout=.PRESENT_SRC_KHR}
	color:=vk.AttachmentReference{0,.COLOR_ATTACHMENT_OPTIMAL}
	sub:=vk.SubpassDescription{pipelineBindPoint=.GRAPHICS,colorAttachmentCount=1,pColorAttachments=&color}
	info:=vk.RenderPassCreateInfo{sType=.RENDER_PASS_CREATE_INFO,attachmentCount=1,pAttachments=&desc,
		subpassCount=1,pSubpasses=&sub}
	// Offscreen comparisons copy the same final image instead of presenting it.
	dep:=vk.SubpassDependency{srcSubpass=0,dstSubpass=vk.SUBPASS_EXTERNAL,
		srcStageMask={.COLOR_ATTACHMENT_OUTPUT},srcAccessMask={.COLOR_ATTACHMENT_WRITE},
		dstStageMask={.TRANSFER},dstAccessMask={.TRANSFER_READ}}
	if r.window==nil {
		desc.finalLayout=.TRANSFER_SRC_OPTIMAL
		info.dependencyCount,info.pDependencies=1,&dep
	}
	check(r,vk.CreateRenderPass(r.device,&info,nil,&g.pass),"Gamma pass") or_return
	vert:=shader(r,#load("shaders/gamma.vert.spv")) or_return
	defer vk.DestroyShaderModule(r.device,vert,nil)
	frag:=shader(r,#load("shaders/gamma.frag.spv")) or_return
	defer vk.DestroyShaderModule(r.device,frag,nil)
	graphics(r,vert,frag,{},&g.pipeline,true) or_return
	sampler:=vk.SamplerCreateInfo{sType=.SAMPLER_CREATE_INFO}
	check(r,vk.CreateSampler(r.device,&sampler,nil,&g.sampler),"Gamma sampler") or_return
	size:=vk.DescriptorPoolSize{type=.COMBINED_IMAGE_SAMPLER,descriptorCount=u32(len(t.attachments))}
	pool:=vk.DescriptorPoolCreateInfo{sType=.DESCRIPTOR_POOL_CREATE_INFO,maxSets=size.descriptorCount,poolSizeCount=1,pPoolSizes=&size}
	check(r,vk.CreateDescriptorPool(r.device,&pool,nil,&g.pool),"Gamma descriptors") or_return
	for &a in t.attachments {
		make_image(r,&t.arena,&a.intermediate,t.size,t.format,{.COLOR_ATTACHMENT,.SAMPLED},{.COLOR}) or_return
		fb:=vk.FramebufferCreateInfo{sType=.FRAMEBUFFER_CREATE_INFO,renderPass=g.pass,attachmentCount=1,
			pAttachments=&a.color.view,width=t.size.width,height=t.size.height,layers=1}
		check(r,vk.CreateFramebuffer(r.device,&fb,nil,&a.final),"Gamma framebuffer") or_return
		alloc:=vk.DescriptorSetAllocateInfo{sType=.DESCRIPTOR_SET_ALLOCATE_INFO,descriptorPool=g.pool,
			descriptorSetCount=1,pSetLayouts=&r.set_layout}
		check(r,vk.AllocateDescriptorSets(r.device,&alloc,&a.source),"Gamma descriptor") or_return
		image:=vk.DescriptorImageInfo{sampler=g.sampler,imageView=a.intermediate.view,imageLayout=.SHADER_READ_ONLY_OPTIMAL}
		write:=vk.WriteDescriptorSet{sType=.WRITE_DESCRIPTOR_SET,dstSet=a.source,descriptorCount=1,
			descriptorType=.COMBINED_IMAGE_SAMPLER,pImageInfo=&image}
		vk.UpdateDescriptorSets(r.device,1,&write,0,nil)
	}
	return .None
}

gamma_draw :: proc(r:^Renderer,cmd:vk.CommandBuffer,a:^Attachment) {
	t:=&r.target
	area:=vk.Rect2D{extent=t.size}
	info:=vk.RenderPassBeginInfo{sType=.RENDER_PASS_BEGIN_INFO,renderPass=t.gamma.pass,framebuffer=a.final,renderArea=area}
	vk.CmdBeginRenderPass(cmd,&info,.INLINE)
	vk.CmdBindPipeline(cmd,.GRAPHICS,t.gamma.pipeline)
	vp:=vk.Viewport{width=f32(t.size.width),height=f32(t.size.height),maxDepth=1}
	vk.CmdSetViewport(cmd,0,1,&vp)
	vk.CmdSetScissor(cmd,0,1,&area)
	vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&a.source,0,nil)
	correction:=[3]f32{1/r.gamma,f32(int(1)<<display_bits(r)),greyscale(r)}
	vk.CmdPushConstants(cmd,r.layout,{.FRAGMENT},68,12,&correction)
	vk.CmdDraw(cmd,3,1,0,0)
	vk.CmdEndRenderPass(cmd)
}
