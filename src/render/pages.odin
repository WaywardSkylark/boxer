// SPDX-License-Identifier: GPL-2.0-or-later
package render

import engine "../core"
import ms "mapscene"
import vk "vendor:vulkan"

supports_finish_page :: proc(r:^Renderer)->bool {
	return r.properties.limits.maxBoundDescriptorSets>=5 && r.properties.limits.maxVertexInputBindings>=3
}

Page_Shaders :: struct {
	material_v,material_f:[2]vk.ShaderModule,
	vertex:vk.ShaderModule,
	fragment:[2][2]vk.ShaderModule,
}

free_pages :: proc(r:^Renderer,p:^Page_Shaders) {
	for v in p.material_v do vk.DestroyShaderModule(r.device,v,nil)
	for f in p.material_f do vk.DestroyShaderModule(r.device,f,nil)
	vk.DestroyShaderModule(r.device,p.vertex,nil)
	for row in p.fragment do for f in row do vk.DestroyShaderModule(r.device,f,nil)
}

page_pipeline :: proc(r:^Renderer,p:^Page_Shaders,m:ms.Mode,sun:bool,out:^vk.Pipeline,pulses:=false)->engine.Kind {
	if m.state&ms.FINISH!=0 {
		curved:=m.state&ms.CURVED==ms.CURVED
		v,f:=&p.material_v[int(curved)],&p.material_f[int(sun)]
		if v^==0 {
			code:=#load("shaders/material_page.vert.spv")
			if curved do code=#load("shaders/material_page_curved.vert.spv")
			v^=shader(r,code) or_return
		}
		if f^==0 {
			code:=#load("shaders/material_page.frag.spv")
			if sun do code=#load("shaders/material_page_sun.frag.spv")
			f^=shader(r,code) or_return
		}
		return graphics(r,v^,f^,m,out,pulses=pulses)
	}
	if p.vertex==0 do p.vertex=shader(r,#load("shaders/page.vert.spv")) or_return
	wet:=r.level.shine.baked && m.state&ms.SHINE!=0
	f:=&p.fragment[int(sun)][int(wet)]
	if f^==0 {
		haze:=r.level.scene.air.enabled
		code:=#load("shaders/page.frag.spv")
		if sun {
			code=#load("shaders/sun_page.frag.spv")
			if haze do code=#load("shaders/sun_haze_page.frag.spv")
			if wet do code=#load("shaders/sun_shine_page.frag.spv")
		} else {
			if haze do code=#load("shaders/haze_page.frag.spv")
			if wet do code=#load("shaders/shine_page.frag.spv")
		}
		f^=shader(r,code) or_return
	}
	return graphics(r,p.vertex,f^,m,out,pulses=pulses)
}
