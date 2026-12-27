// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:mem"
import ms "mapscene"
import sh "script"
import vk "vendor:vulkan"
import engine "../core"

create_bindings :: proc(r: ^Renderer) -> engine.Kind {
	binding := vk.DescriptorSetLayoutBinding{descriptorType = .COMBINED_IMAGE_SAMPLER, descriptorCount = 1, stageFlags = {.FRAGMENT}}
	set := vk.DescriptorSetLayoutCreateInfo{sType = .DESCRIPTOR_SET_LAYOUT_CREATE_INFO, bindingCount = 1, pBindings = &binding}
	check(r, vk.CreateDescriptorSetLayout(r.device, &set, nil, &r.set_layout), "CreateDescriptorSetLayout") or_return
	push := [2]vk.PushConstantRange{{stageFlags={.VERTEX},size=68},{stageFlags={.FRAGMENT},offset=68,size=60}}
	sun_layout(r) or_return
	sets := [2]vk.DescriptorSetLayout{r.set_layout, r.sun_layout}
	layout := vk.PipelineLayoutCreateInfo{sType = .PIPELINE_LAYOUT_CREATE_INFO, setLayoutCount = 2,
		pSetLayouts = &sets[0], pushConstantRangeCount = 2, pPushConstantRanges = &push[0]}
	check(r, vk.CreatePipelineLayout(r.device, &layout, nil, &r.layout), "CreatePipelineLayout") or_return
	// Non-mipmapped images retain linear filtering across texture mode changes.
	sampler:=sampler_info({filter=.Linear},1)
	check(r,vk.CreateSampler(r.device,&sampler,nil,&r.linear),"Linear sampler") or_return
	sampler.addressModeU,sampler.addressModeV=.CLAMP_TO_EDGE,.CLAMP_TO_EDGE
	check(r,vk.CreateSampler(r.device,&sampler,nil,&r.linear_edge),"Linear clamp sampler") or_return
	return create_samplers(r)
}

create_samplers :: proc(r:^Renderer) -> engine.Kind {
	sampler:=sampler_info(r.textures,r.properties.limits.maxSamplerAnisotropy)
	check(r, vk.CreateSampler(r.device, &sampler, nil, &r.sampler), "CreateSampler") or_return
	sampler.addressModeU,sampler.addressModeV=.CLAMP_TO_EDGE,.CLAMP_TO_EDGE
	return check(r,vk.CreateSampler(r.device,&sampler,nil,&r.edge),"Clamp sampler")
}

grow_pool :: proc(r: ^Renderer) -> engine.Kind {
	size := vk.DescriptorPoolSize{type = .COMBINED_IMAGE_SAMPLER, descriptorCount = 1024}
	pool := vk.DescriptorPoolCreateInfo{sType = .DESCRIPTOR_POOL_CREATE_INFO, maxSets = size.descriptorCount,
		poolSizeCount = 1, pPoolSizes = &size}
	handle: vk.DescriptorPool
	check(r, vk.CreateDescriptorPool(r.device, &pool, nil, &handle), "CreateDescriptorPool") or_return
	append(&r.pools, handle)
	r.sets_left = size.descriptorCount
	return .None
}

create_pass :: proc(r: ^Renderer) -> engine.Kind {
	t := &r.target
	final := r.window != nil ? vk.ImageLayout.PRESENT_SRC_KHR : vk.ImageLayout.TRANSFER_SRC_OPTIMAL
	if t.gamma.pass!=0 do final=.SHADER_READ_ONLY_OPTIMAL
	desc := [3]vk.AttachmentDescription{
		{format = t.format, samples = {._1}, loadOp = .CLEAR, storeOp = .STORE,
		 stencilLoadOp = .DONT_CARE, stencilStoreOp = .DONT_CARE, initialLayout = .UNDEFINED, finalLayout = final},
		{format = r.depth_format, samples = {._1}, loadOp = .CLEAR, storeOp = .DONT_CARE,
		 stencilLoadOp = .CLEAR, stencilStoreOp = .DONT_CARE, initialLayout = .UNDEFINED, finalLayout = .DEPTH_STENCIL_ATTACHMENT_OPTIMAL},
		{},
	}
	color := vk.AttachmentReference{0, .COLOR_ATTACHMENT_OPTIMAL}
	depth := vk.AttachmentReference{1, .DEPTH_STENCIL_ATTACHMENT_OPTIMAL}
	sub := vk.SubpassDescription{pipelineBindPoint = .GRAPHICS, colorAttachmentCount = 1,
		pColorAttachments = &color, pDepthStencilAttachment = &depth}
	if t.measure do desc[1].stencilStoreOp=.STORE
	resolve:=vk.AttachmentReference{2,.COLOR_ATTACHMENT_OPTIMAL}
	count:=u32(2)
	if t.samples!={._1} {
		desc[2]=desc[0]
		desc[2].loadOp=.DONT_CARE
		desc[0].finalLayout=.COLOR_ATTACHMENT_OPTIMAL
		desc[0].storeOp=.DONT_CARE
		desc[0].samples,desc[1].samples=t.samples,t.samples
		sub.pResolveAttachments=&resolve
		count=3
	}
	stages := vk.PipelineStageFlags{.COLOR_ATTACHMENT_OUTPUT, .EARLY_FRAGMENT_TESTS, .LATE_FRAGMENT_TESTS}
	deps := [2]vk.SubpassDependency{
		{srcSubpass = vk.SUBPASS_EXTERNAL, dstSubpass = 0, srcStageMask = stages, dstStageMask = stages,
		 srcAccessMask = {.COLOR_ATTACHMENT_WRITE, .DEPTH_STENCIL_ATTACHMENT_WRITE},
		 dstAccessMask = {.COLOR_ATTACHMENT_WRITE, .DEPTH_STENCIL_ATTACHMENT_WRITE}},
		{srcSubpass = 0, dstSubpass = vk.SUBPASS_EXTERNAL, srcStageMask = {.COLOR_ATTACHMENT_OUTPUT},
		 srcAccessMask = {.COLOR_ATTACHMENT_WRITE}, dstStageMask = {.TRANSFER}, dstAccessMask = {.TRANSFER_READ}},
	}
	if t.gamma.pass!=0 {
		deps[1].dstStageMask={.FRAGMENT_SHADER}
		deps[1].dstAccessMask={.SHADER_READ}
	}
	info := vk.RenderPassCreateInfo{sType = .RENDER_PASS_CREATE_INFO, attachmentCount = count, pAttachments = &desc[0],
		subpassCount = 1, pSubpasses = &sub, dependencyCount = r.window == nil || t.gamma.pass!=0 ? 2 : 1, pDependencies = &deps[0]}
	return check(r, vk.CreateRenderPass(r.device, &info, nil, &t.pass), "CreateRenderPass")
}

// Vulkan requires an aligned word pointer and a byte count. Transmuting
// the slice directly would preserve its element count and truncate the copy.
shader_words :: proc(bytes: []byte) -> []u32 {
	if len(bytes) < 20 || len(bytes)%4 != 0 { return nil }
	words := make([]u32, len(bytes)/4)
	copy(mem.slice_to_bytes(words), bytes)
	return words
}

shader :: proc(r: ^Renderer, bytes: []byte) -> (module: vk.ShaderModule, kind: engine.Kind) {
	words := shader_words(bytes)
	if len(words) == 0 { return 0, fail(r, "Invalid SPIR-V size") }
	defer delete(words)
	info := vk.ShaderModuleCreateInfo{sType = .SHADER_MODULE_CREATE_INFO, codeSize = len(bytes), pCode = &words[0]}
	check(r, vk.CreateShaderModule(r.device, &info, nil, &module), "CreateShaderModule") or_return
	return
}

create_pipeline :: proc(r: ^Renderer) -> engine.Kind {
	l:=&r.level
	if l.scene!=nil && len(l.pipelines)==len(l.scene.modes) && l.format==r.target.format {return .None}
	vs, fs := #load("shaders/scene.vert.spv"), #load("shaders/scene.frag.spv")
	if r.level.scene != nil {
		vs, fs = #load("shaders/map.vert.spv"), #load("shaders/map.frag.spv")
		if l.scene.air.enabled do fs=#load("shaders/haze_map.frag.spv")
	}
	vert := shader(r, vs) or_return
	defer vk.DestroyShaderModule(r.device, vert, nil)
	frag := shader(r, fs) or_return
	defer vk.DestroyShaderModule(r.device, frag, nil)
	if l.scene==nil {return graphics(r,vert,frag,{},&r.target.pipeline)}
	if l.format!=r.target.format do free_pipelines(r)
	l.format=r.target.format
	instance_shader:vk.ShaderModule
	sun_v,sun_c,sun_f:vk.ShaderModule
	defer {
		vk.DestroyShaderModule(r.device,sun_v,nil)
		vk.DestroyShaderModule(r.device,sun_c,nil)
		vk.DestroyShaderModule(r.device,sun_f,nil)
	}
	if l.scene.daylight.enabled && !l.loading {
		sun_v=shader(r,#load("shaders/sun_map.vert.spv")) or_return
		sun_c=shader(r,#load("shaders/sun_copies.vert.spv")) or_return
		code:=#load("shaders/sun_map.frag.spv")
		if l.scene.air.enabled do code=#load("shaders/sun_haze.frag.spv")
		sun_f=shader(r,code) or_return
	}
	defer if instance_shader!=0 do vk.DestroyShaderModule(r.device,instance_shader,nil)
	for i in len(l.pipelines)..<len(l.scene.modes) {
		p:vk.Pipeline
		vs_module:=vert
		if l.scene.modes[i].state&ms.INSTANCED!=0 {
			if instance_shader==0 do instance_shader=shader(r,#load("shaders/copies.vert.spv")) or_return
			vs_module=instance_shader
		}
		graphics(r,vs_module,frag,l.scene.modes[i],&p) or_return
		append(&l.pipelines,p)
		if sun_f!=0 {
			m:=l.scene.modes[i]
			lit:vk.Pipeline
			if m.state&(255|sh.DEPTH_OFF|sh.DEPTH_WRITE)==sh.DEPTH_WRITE {
				graphics(r,m.state&ms.INSTANCED!=0 ? sun_c : sun_v,sun_f,m,&lit) or_return
			}
			append(&l.lit,lit)
		}
	}
	return .None
}

blend_factor :: proc(n:u32,src:bool) -> vk.BlendFactor {
	switch n {
	case 1:return .ZERO
	case 3:return src ? .DST_COLOR : .SRC_COLOR
	case 4:return src ? .ONE_MINUS_DST_COLOR : .ONE_MINUS_SRC_COLOR
	case 5:return .SRC_ALPHA
	case 6:return .ONE_MINUS_SRC_ALPHA
	case 7:return .DST_ALPHA
	case 8:return .ONE_MINUS_DST_ALPHA
	case 9:return .SRC_ALPHA_SATURATE
	}
	return .ONE
}

graphics :: proc(r:^Renderer,vert,frag:vk.ShaderModule,m:ms.Mode,dst:^vk.Pipeline,post:=false,casting:=false) -> engine.Kind {
	stages := [2]vk.PipelineShaderStageCreateInfo{
		{sType = .PIPELINE_SHADER_STAGE_CREATE_INFO, stage = {.VERTEX}, module = vert, pName = "main"},
		{sType = .PIPELINE_SHADER_STAGE_CREATE_INFO, stage = {.FRAGMENT}, module = frag, pName = "main"},
	}
	// With no discard, hidden fragments can fail depth before shading.
	alpha_test:=b32((m.state>>28)&7!=0)
	entry:=vk.SpecializationMapEntry{size=size_of(alpha_test)}
	spec:=vk.SpecializationInfo{mapEntryCount=1,pMapEntries=&entry,dataSize=size_of(alpha_test),pData=&alpha_test}
	if !post && r.level.scene!=nil && r.level.scene.air.enabled do stages[1].pSpecializationInfo=&spec
	vertex := vk.PipelineVertexInputStateCreateInfo{sType = .PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO}
	assembly := vk.PipelineInputAssemblyStateCreateInfo{sType = .PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO, topology = .TRIANGLE_LIST}
	viewport := vk.PipelineViewportStateCreateInfo{sType = .PIPELINE_VIEWPORT_STATE_CREATE_INFO, viewportCount = 1, scissorCount = 1}
	dyn := [3]vk.DynamicState{.VIEWPORT, .SCISSOR, .DEPTH_BIAS}
	dynamic_info := vk.PipelineDynamicStateCreateInfo{sType = .PIPELINE_DYNAMIC_STATE_CREATE_INFO, dynamicStateCount = 2, pDynamicStates = &dyn[0]}
	raster := vk.PipelineRasterizationStateCreateInfo{sType = .PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
		polygonMode = .FILL, lineWidth = 1}
	multisample := vk.PipelineMultisampleStateCreateInfo{sType = .PIPELINE_MULTISAMPLE_STATE_CREATE_INFO, rasterizationSamples = {._1}}
	if !post do multisample.rasterizationSamples=r.target.samples
	depth := vk.PipelineDepthStencilStateCreateInfo{sType = .PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,
		depthTestEnable = true, depthWriteEnable = true, depthCompareOp = .LESS}
	attachment := vk.PipelineColorBlendAttachmentState{colorWriteMask = {.R,.G,.B,.A}, blendEnable = true,
		srcColorBlendFactor = .SRC_ALPHA, dstColorBlendFactor = .ONE_MINUS_SRC_ALPHA,
		srcAlphaBlendFactor = .ONE, dstAlphaBlendFactor = .ONE_MINUS_SRC_ALPHA}
	blend := vk.PipelineColorBlendStateCreateInfo{sType = .PIPELINE_COLOR_BLEND_STATE_CREATE_INFO, attachmentCount = 1, pAttachments = &attachment}
	bindings:=[2]vk.VertexInputBindingDescription{
		{stride=size_of(ms.Draw_Vertex),inputRate=.VERTEX},
		{binding=1,stride=size_of(ms.Pose),inputRate=.INSTANCE},
	}
	attrs := [11]vk.VertexInputAttributeDescription{
		0 = {0, 0, .R32G32B32_SFLOAT, 0}, 1 = {1, 0, .R32G32_SFLOAT, 12},
		2 = {2, 0, .R8G8B8A8_UNORM, 20},
	}
	if post {
		depth.depthTestEnable,depth.depthWriteEnable=false,false
		attachment.blendEnable=false
	} else if r.level.scene != nil {
		vertex.vertexBindingDescriptionCount, vertex.pVertexBindingDescriptions = 1, &bindings[0]
		vertex.vertexAttributeDescriptionCount, vertex.pVertexAttributeDescriptions = 3, &attrs[0]
		if m.state&ms.INSTANCED!=0 {
			#assert(size_of(ms.Copy_Vertex)==40 && size_of(ms.Pose)==84)
			bindings[0].stride=size_of(ms.Copy_Vertex)
			attrs[3]={3,0,.R32G32B32A32_SFLOAT,24}
			for i in 0..<7 do attrs[4+i]={u32(4+i),1,.R32G32B32_SFLOAT,u32(i*12)}
			vertex.vertexBindingDescriptionCount=len(bindings)
			vertex.vertexAttributeDescriptionCount=len(attrs)
		}
		depth.depthCompareOp = m.state&sh.EQUAL!=0 ? .EQUAL : (r.level.scene.reverse_depth ? .GREATER_OR_EQUAL : .LESS_OR_EQUAL)
		depth.depthWriteEnable = m.state&sh.DEPTH_WRITE!=0
		depth.depthTestEnable = m.state&sh.DEPTH_OFF==0
		if m.state&ms.LINES!=0 do assembly.topology=.LINE_LIST
		raster.frontFace=.CLOCKWISE
		if m.cull==.Front do raster.cullMode={.BACK}
		if m.cull==.Back do raster.cullMode={.FRONT}
		raster.depthBiasEnable=b32(m.offset)
		if m.offset do dynamic_info.dynamicStateCount=3
		// GL1 requests an RGB framebuffer. Destination alpha reads as one
		// on every pass, including after a translucent texture layer.
		attachment.colorWriteMask={.R,.G,.B}
		attachment.blendEnable=m.state&255!=0
		attachment.srcColorBlendFactor=blend_factor(m.state&15,true)
		attachment.dstColorBlendFactor=blend_factor((m.state>>4)&15,false)
		attachment.srcAlphaBlendFactor=attachment.srcColorBlendFactor
		attachment.dstAlphaBlendFactor=attachment.dstColorBlendFactor
		if r.target.measure {
			depth.stencilTestEnable=true
			st:=vk.StencilOpState{compareOp=.ALWAYS,compareMask=255,writeMask=255,passOp=.INCREMENT_AND_CLAMP,depthFailOp=.INCREMENT_AND_CLAMP}
			depth.front,depth.back=st,st
		} else if m.state&(ms.STENCIL_ADD|ms.STENCIL_SUB|ms.STENCIL_SHADE)!=0 {
			if !has_stencil(r) {attachment.colorWriteMask={}}
			else {
				depth.stencilTestEnable=true
				st:=vk.StencilOpState{compareOp=.ALWAYS,compareMask=255,writeMask=255}
				if m.state&ms.STENCIL_SHADE!=0 {st.compareOp=.NOT_EQUAL}
				else {
					attachment.colorWriteMask={}
					st.passOp=m.state&ms.STENCIL_ADD!=0 ? .INCREMENT_AND_CLAMP : .DECREMENT_AND_CLAMP
				}
				depth.front,depth.back=st,st
			}
		}
	}
	info := vk.GraphicsPipelineCreateInfo{sType = .GRAPHICS_PIPELINE_CREATE_INFO, stageCount = 2, pStages = &stages[0],
		pVertexInputState = &vertex, pInputAssemblyState = &assembly, pViewportState = &viewport, pRasterizationState = &raster,
		pMultisampleState = &multisample, pDepthStencilState = &depth, pColorBlendState = &blend, pDynamicState = &dynamic_info,
		layout = r.layout, renderPass = post ? r.target.gamma.pass : r.target.pass, basePipelineIndex = -1}
	if casting {
		info.stageCount=1;info.renderPass=r.level.sun.pass
		blend.attachmentCount=0
		multisample.rasterizationSamples={._1}
		depth={sType=.PIPELINE_DEPTH_STENCIL_STATE_CREATE_INFO,depthTestEnable=true,depthWriteEnable=true,depthCompareOp=.LESS}
		raster.depthBiasEnable=true;raster.depthBiasSlopeFactor=1.25;raster.depthBiasConstantFactor=1
		for i in 1..<5 do attrs[i]=attrs[i+3]
		vertex.vertexAttributeDescriptionCount=5
	}
	return check(r, vk.CreateGraphicsPipelines(r.device, r.cache, 1, &info, nil, dst), "CreateGraphicsPipelines")
}

has_stencil :: proc(r:^Renderer) -> bool {
	return r.depth_format==.D32_SFLOAT_S8_UINT || r.depth_format==.D24_UNORM_S8_UINT
}
