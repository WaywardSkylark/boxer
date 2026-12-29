// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:math/linalg"
import vk "vendor:vulkan"
import engine "../core"
import ms "mapscene"

Effect :: enum { None, Bright, Blur, Air, Expose, Compose }
Small_Target :: struct {
	image:Image,
	frame:vk.Framebuffer,
	source:vk.DescriptorSet,
}
Night_Pass :: struct {
	enabled,copy:bool,
	nearest:vk.Sampler,
	beams:Buffer,
	small,resume:vk.RenderPass,
	pool:vk.DescriptorPool,
	pipeline:[Effect]vk.Pipeline,
	bright,blur:Small_Target,
}

night_active :: proc(r:^Renderer) -> bool {
	return r.level.scene!=nil && r.level.scene.night.enabled
}

destroy_night :: proc(r:^Renderer) {
	n,d:=&r.target.night,r.device
	for p in n.pipeline do vk.DestroyPipeline(d,p,nil)
	for b in ([2]^Small_Target{&n.bright,&n.blur}) {
		vk.DestroyFramebuffer(d,b.frame,nil)
		destroy_image(d,b.image)
	}
	vk.DestroyDescriptorPool(d,n.pool,nil)
	free_buffer(d,&n.beams)
	vk.DestroySampler(d,n.nearest,nil)
	vk.DestroyRenderPass(d,n.small,nil)
	vk.DestroyRenderPass(d,n.resume,nil)
}

effect_pipeline :: proc(r:^Renderer,e:Effect,info:^vk.GraphicsPipelineCreateInfo,b:^vk.PipelineColorBlendAttachmentState,s:^vk.PipelineMultisampleStateCreateInfo) {
	info.renderPass=r.target.night.small
	if e==.Bright || e==.Blur do return
	b.blendEnable=true
	b.srcColorBlendFactor,b.dstColorBlendFactor=.ONE,.ONE
	b.srcAlphaBlendFactor,b.dstAlphaBlendFactor=.ONE,.ZERO
	if e==.Expose || e==.Compose {
		info.renderPass=r.target.pass
		s.rasterizationSamples=r.target.samples
		b.colorWriteMask={.R,.G,.B}
		if e==.Expose do b.srcColorBlendFactor=.DST_COLOR
		if e==.Compose do b.dstColorBlendFactor=.SRC_ALPHA
	}
}

night_source :: proc(r:^Renderer,v:vk.ImageView,s:vk.Sampler,out:^vk.DescriptorSet,beams:^Buffer=nil)->engine.Kind {
	layout:=&r.set_layout
	if beams!=nil do layout=&r.sun_layout
	alloc:=vk.DescriptorSetAllocateInfo{sType=.DESCRIPTOR_SET_ALLOCATE_INFO,descriptorPool=r.target.night.pool,
		descriptorSetCount=1,pSetLayouts=layout}
	check(r,vk.AllocateDescriptorSets(r.device,&alloc,out),"Night sampler set") or_return
	image:=vk.DescriptorImageInfo{sampler=s,imageView=v,imageLayout=.SHADER_READ_ONLY_OPTIMAL}
	write:=vk.WriteDescriptorSet{sType=.WRITE_DESCRIPTOR_SET,dstSet=out^,descriptorCount=1,
		descriptorType=.COMBINED_IMAGE_SAMPLER,pImageInfo=&image}
	if beams!=nil {
		write.dstBinding=1
		buf:=vk.DescriptorBufferInfo{buffer=beams.handle,range=size_of(Beam_Table)}
		data:=vk.WriteDescriptorSet{sType=.WRITE_DESCRIPTOR_SET,dstSet=out^,descriptorCount=1,
			descriptorType=.UNIFORM_BUFFER,pBufferInfo=&buf}
		vk.UpdateDescriptorSets(r.device,1,&data,0,nil)
	}
	vk.UpdateDescriptorSets(r.device,1,&write,0,nil)
	return .None
}

// Two std140 vec4s per lamp. The two views share this read-only table.
Beam_Table :: [8]struct { source,axis:[4]f32 }
#assert(size_of(Beam_Table)==8*32)

beam_table :: proc(look:^ms.Night)->(table:Beam_Table) {
	for light,i in look.lights[:look.count] {
		d:=light.aim-light.origin
		length:=linalg.length(d)
		d/=length
		o:=light.origin
		table[i]={{o.x,o.y,o.z,light.radius/length},{d.x,d.y,d.z,length}}
	}
	return
}

small_size :: proc(w,h:u32)->vk.Extent2D {
	return {(w+5)/6,(h+5)/6}
}

setup_night :: proc(r:^Renderer)->engine.Kind {
	t,d:=&r.target,r.device
	n:=&t.night
	desc:=vk.AttachmentDescription{format=t.format,samples={._1},loadOp=.DONT_CARE,storeOp=.STORE,
		stencilLoadOp=.DONT_CARE,stencilStoreOp=.DONT_CARE,initialLayout=.UNDEFINED,finalLayout=.SHADER_READ_ONLY_OPTIMAL}
	color:=vk.AttachmentReference{0,.COLOR_ATTACHMENT_OPTIMAL}
	sub:=vk.SubpassDescription{pipelineBindPoint=.GRAPHICS,colorAttachmentCount=1,pColorAttachments=&color}
	// Both views and consecutive frames can reuse the same scratch images.
	deps:=[2]vk.SubpassDependency{
		{srcSubpass=vk.SUBPASS_EXTERNAL,dstSubpass=0,srcStageMask={.FRAGMENT_SHADER},dstStageMask={.COLOR_ATTACHMENT_OUTPUT},
		 srcAccessMask={.SHADER_READ},dstAccessMask={.COLOR_ATTACHMENT_WRITE}},
		{srcSubpass=0,dstSubpass=vk.SUBPASS_EXTERNAL,srcStageMask={.COLOR_ATTACHMENT_OUTPUT},dstStageMask={.FRAGMENT_SHADER},
		 srcAccessMask={.COLOR_ATTACHMENT_WRITE},dstAccessMask={.SHADER_READ}},
	}
	info:=vk.RenderPassCreateInfo{sType=.RENDER_PASS_CREATE_INFO,attachmentCount=1,pAttachments=&desc,
		subpassCount=1,pSubpasses=&sub,dependencyCount=2,pDependencies=&deps[0]}
	check(r,vk.CreateRenderPass(d,&info,nil,&n.small),"Night pass") or_return
	vert:=shader(r,#load("shaders/night.vert.spv")) or_return
	defer vk.DestroyShaderModule(d,vert,nil)
	air:=#load("shaders/night_AIR.frag.spv")
	if t.samples!={._1} do air=#load("shaders/night_MS.frag.spv")
	stages:=#partial [Effect][]byte{
		.Bright=#load("shaders/night_BRIGHT.frag.spv"), .Blur=#load("shaders/night_BLUR.frag.spv"),
		.Air=air,.Expose=#load("shaders/night_EXPOSE.frag.spv"),.Compose=#load("shaders/night_COMPOSE.frag.spv"),
	}
	for data,e in stages {
		if e==.None do continue
		frag:=shader(r,data) or_return
		defer vk.DestroyShaderModule(d,frag,nil)
		graphics(r,vert,frag,{},&n.pipeline[e],true,false,e) or_return
	}
	mapped_buffer(r,&n.beams,size_of(Beam_Table),{.UNIFORM_BUFFER}) or_return
	(cast(^Beam_Table)n.beams.mapped)^=beam_table(&r.level.scene.night)
	count:=u32(len(t.attachments))
	sizes:=[2]vk.DescriptorPoolSize{{.COMBINED_IMAGE_SAMPLER,2+2*count},{.UNIFORM_BUFFER,count}}
	pool:=vk.DescriptorPoolCreateInfo{sType=.DESCRIPTOR_POOL_CREATE_INFO,maxSets=2+2*count,poolSizeCount=2,pPoolSizes=&sizes[0]}
	check(r,vk.CreateDescriptorPool(d,&pool,nil,&n.pool),"Night pool") or_return
	nearest:=vk.SamplerCreateInfo{sType=.SAMPLER_CREATE_INFO}
	check(r,vk.CreateSampler(d,&nearest,nil,&n.nearest),"Depth sampler") or_return
	for &a in t.attachments {
		depth:=Image{handle=a.depth.handle}
		view(r,&depth,r.depth_format,{.DEPTH},1) or_return
		a.depth_read=depth.view
		night_source(r,a.depth_read,n.nearest,&a.depth_source,&n.beams) or_return
		source:=t.gamma.pass!=0 ? a.intermediate.view : a.color.view
		night_source(r,source,r.linear_edge,&a.glow_source) or_return
	}
	small:=small_size(t.size.width,t.size.height)
	for b in ([2]^Small_Target{&n.bright,&n.blur}) {
		make_image(r,&t.arena,&b.image,small,t.format,{.COLOR_ATTACHMENT,.SAMPLED},{.COLOR}) or_return
		fb:=vk.FramebufferCreateInfo{sType=.FRAMEBUFFER_CREATE_INFO,renderPass=n.small,attachmentCount=1,
			pAttachments=&b.image.view,width=small.width,height=small.height,layers=1}
		check(r,vk.CreateFramebuffer(d,&fb,nil,&b.frame),"Night framebuffer") or_return
		night_source(r,b.image.view,r.linear_edge,&b.source) or_return
	}
	return .None
}

Night_Params :: struct {
	gain,z_scale,z_offset:f32,
	a,b,rect:[4]f32,
}
#assert(size_of(Night_Params)==60)

night_triangle :: proc(r:^Renderer,cmd:vk.CommandBuffer,e:Effect,source:vk.DescriptorSet,p:Night_Params) {
	set:=source
	vk.CmdBindPipeline(cmd,.GRAPHICS,r.target.night.pipeline[e])
	vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,e==.Air ? 3 : 0,1,&set,0,nil)
	params:=p
	vk.CmdPushConstants(cmd,r.layout,{.FRAGMENT},68,size_of(params),&params)
	vk.CmdDraw(cmd,3,1,0,0)
}

depth_layout :: proc(r:^Renderer,cmd:vk.CommandBuffer,image:vk.Image,reading:bool) {
	b:=vk.ImageMemoryBarrier{sType=.IMAGE_MEMORY_BARRIER,image=image,
		srcQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED,dstQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED,
		subresourceRange={aspectMask={.DEPTH},levelCount=1,layerCount=1},
		oldLayout=.DEPTH_STENCIL_ATTACHMENT_OPTIMAL,newLayout=.SHADER_READ_ONLY_OPTIMAL,
		srcAccessMask={.DEPTH_STENCIL_ATTACHMENT_WRITE,.DEPTH_STENCIL_ATTACHMENT_READ},dstAccessMask={.SHADER_READ}}
	if has_stencil(r) do b.subresourceRange.aspectMask+={.STENCIL}
	src:=vk.PipelineStageFlags{.EARLY_FRAGMENT_TESTS,.LATE_FRAGMENT_TESTS}
	dst:=vk.PipelineStageFlags{.FRAGMENT_SHADER}
	if !reading {
		b.srcAccessMask,b.dstAccessMask=b.dstAccessMask,b.srcAccessMask
		b.oldLayout,b.newLayout=b.newLayout,b.oldLayout
		src,dst=dst,src
	}
	vk.CmdPipelineBarrier(cmd,src,dst,{},0,nil,0,nil,1,&b)
}

draw_night :: proc(r:^Renderer,cmd:vk.CommandBuffer,c:^ms.Camera,v:vk.Viewport) {
	t:=&r.target
	n:=&t.night
	a:=&t.attachments[t.index]
	look:=&r.level.scene.night
	rect:=visible_rect(i32(v.x),i32(v.y),i32(v.width),i32(v.height),t.size)
	if rect.extent.width==0 || rect.extent.height==0 do return
	w,h:=f32(t.size.width),f32(t.size.height)
	extent:=small_size(rect.extent.width,rect.extent.height)
	full:=small_size(t.size.width,t.size.height)
	fw,fh:=f32(full.width),f32(full.height)
	x,y:=f32(rect.offset.x),f32(rect.offset.y)
	dx,dy:=f32(rect.extent.width),f32(rect.extent.height)
	u,b:=f32(extent.width)/fw,f32(extent.height)/fh
	unit:=1/f32(u32(1)<<display_bits(r))
	axes:=air_for_view(r.level.scene,c,v,true)
	right:=c.right*(axes.ray.x*.5*dx)
	down:=c.up*(axes.ray.y*.5*dy)
	f:=c.forward+c.right*((x+.5*dx)*axes.ray.x+axes.ray.z)+c.up*((y+.5*dy)*axes.ray.y+axes.ray.w)
	params:=[4][4]f32{{f.x,f.y,f.z,0},{right.x,right.y,right.z,0},{down.x,down.y,down.z,0},{x/w,y/h,dx/w,dy/h}}
	small:=vk.Rect2D{extent=extent}
	vp:=vk.Viewport{width=f32(extent.width),height=f32(extent.height),maxDepth=1}
	begin:=vk.RenderPassBeginInfo{sType=.RENDER_PASS_BEGIN_INFO,renderPass=n.small,framebuffer=n.bright.frame,renderArea=small}
	vk.CmdEndRenderPass(cmd)
	depth_layout(r,cmd,a.depth.handle,true)
	vk.CmdBeginRenderPass(cmd,&begin,.INLINE)
	vk.CmdSetViewport(cmd,0,1,&vp)
	vk.CmdSetScissor(cmd,0,1,&small)
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&params)
	night_triangle(r,cmd,.Bright,a.glow_source,{gain=look.glow*unit,z_scale=1/unit,
		rect={(x+.5)/w,(y+.5)/h,(x+dx-.5)/w,(y+dy-.5)/h}})
	vk.CmdEndRenderPass(cmd)
	begin.framebuffer=n.blur.frame
	vk.CmdBeginRenderPass(cmd,&begin,.INLINE)
	params[3]={0,0,u,b}
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&params)
	night_triangle(r,cmd,.Blur,n.bright.source,{rect={1/fw,1/fh,.5/fw,.5/fh},a={u-.5/fw,b-.5/fh,0,0}})
	params[3]={x/w,y/h,dx/w,dy/h}
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&params)
	// Hardware depth = Z scale + Z offset / forward distance.
	p:=Night_Params{gain=look.mist,z_scale=c.sky[2,0]*c.forward.x+c.sky[2,1]*c.forward.y+c.sky[2,2]*c.forward.z,
		z_offset=c.sky[2,3],a={c.eye.x,c.eye.y,c.eye.z,f32(look.count)},b={unit*look.cones*1.22,0,0,unit}}
	if r.level.scene.reverse_depth { p.z_scale=0; p.z_offset=c.transform[2,3] }
	// Read and reconstruct depth only once, regardless of lamp count.
	if look.mist>0 || look.count>0 do night_triangle(r,cmd,.Air,a.depth_source,p)
	vk.CmdEndRenderPass(cmd)
	depth_layout(r,cmd,a.depth.handle,false)
	begin.renderPass,begin.framebuffer,begin.renderArea=n.resume,a.framebuffer,vk.Rect2D{extent=t.size}
	vk.CmdBeginRenderPass(cmd,&begin,.INLINE)
	vp={x=x,y=y,width=dx,height=dy,maxDepth=1}
	vk.CmdSetViewport(cmd,0,1,&vp)
	vk.CmdSetScissor(cmd,0,1,&rect)
	params[3]={0,0,u,b}
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&params)
	if look.exposure>1 do night_triangle(r,cmd,.Expose,n.blur.source,{gain=look.exposure-1})
	night_triangle(r,cmd,.Compose,n.blur.source,{gain=min(look.exposure,1),rect={.5/fw,.5/fh,u-.5/fw,b-.5/fh}})
}

// A sampled target needs no display copy when the display ramp is neutral.
// The last resumed scene leaves it readable, as for another viewport.
finish_night :: proc(r:^Renderer,cmd:vk.CommandBuffer,image:vk.Image) {
	b:=vk.ImageMemoryBarrier{sType=.IMAGE_MEMORY_BARRIER,image=image,
		srcQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED,dstQueueFamilyIndex=vk.QUEUE_FAMILY_IGNORED,
		subresourceRange={aspectMask={.COLOR},levelCount=1,layerCount=1},
		oldLayout=.SHADER_READ_ONLY_OPTIMAL,newLayout=.PRESENT_SRC_KHR,
		srcAccessMask={.COLOR_ATTACHMENT_WRITE}}
	dst:=vk.PipelineStageFlags{.BOTTOM_OF_PIPE}
	if r.window==nil {
		dst={.TRANSFER}
		b.newLayout=.TRANSFER_SRC_OPTIMAL
		b.dstAccessMask={.TRANSFER_READ}
	}
	vk.CmdPipelineBarrier(cmd,{.COLOR_ATTACHMENT_OUTPUT},dst,{},0,nil,0,nil,1,&b)
}
