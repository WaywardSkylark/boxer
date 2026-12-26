// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:strings"
import vk "vendor:vulkan"
import engine "../core"

Filter :: enum { Linear_Nearest, Linear_Linear, Nearest_Nearest, Nearest_Linear, Linear, Nearest }
Texture_Settings :: struct { samples:int, intensity:f32, picmip:int, filter:Filter, anisotropy:f32, weighted_mips:bool }

filter_mode :: proc(name:string)->Filter {
	if strings.equal_fold(name,"GL_LINEAR_MIPMAP_LINEAR") do return .Linear_Linear
	if strings.equal_fold(name,"GL_NEAREST_MIPMAP_NEAREST") do return .Nearest_Nearest
	if strings.equal_fold(name,"GL_NEAREST_MIPMAP_LINEAR") do return .Nearest_Linear
	if strings.equal_fold(name,"GL_LINEAR") do return .Linear
	if strings.equal_fold(name,"GL_NEAREST") do return .Nearest
	return .Linear_Nearest
}

sampler_info :: proc(o:Texture_Settings,limit:f32)->vk.SamplerCreateInfo {
	s:=vk.SamplerCreateInfo{sType=.SAMPLER_CREATE_INFO,minFilter=.LINEAR,magFilter=.LINEAR,maxLod=vk.LOD_CLAMP_NONE}
	if o.filter==.Nearest || o.filter==.Nearest_Nearest || o.filter==.Nearest_Linear {
		s.minFilter,s.magFilter=.NEAREST,.NEAREST
	}
	if o.filter==.Linear_Linear || o.filter==.Nearest_Linear do s.mipmapMode=.LINEAR
	if o.filter==.Linear || o.filter==.Nearest do s.maxLod=0
	if o.anisotropy>1 && limit>1 {
		s.anisotropyEnable=true
		s.maxAnisotropy=min(o.anisotropy,limit)
	}
	return s
}

// Descriptor sets can be in use by either frame. Only a filter change waits.
set_filter :: proc(r:^Renderer,f:Filter)->engine.Kind {
	if r.textures.filter==f do return .None
	check(r,vk.DeviceWaitIdle(r.device),"Change texture mode") or_return
	vk.DestroySampler(r.device,r.sampler,nil)
	vk.DestroySampler(r.device,r.edge,nil)
	r.sampler,r.edge=0,0
	r.textures.filter=f
	create_samplers(r) or_return
	for &t in r.pictures do if t.levels>1 do bind_texture(r,&t)
	return .None
}
