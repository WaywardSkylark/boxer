// SPDX-License-Identifier: GPL-2.0-or-later
package render

import vk "vendor:vulkan"
import ms "mapscene"

draw_grass :: proc(r:^Renderer,cmd:vk.CommandBuffer,c:^ms.Camera,width:f32) {
	l:=&r.level
	offset:vk.DeviceSize
	options:u32
	vk.CmdBindPipeline(cmd,.GRAPHICS,surface_pipeline(l,l.grass.mode,true))
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&c.transform)
	vk.CmdPushConstants(cmd,r.layout,{.VERTEX},64,4,&options)
	id:=l.white
	if l.grass.picture>=0 do id=l.pictures[l.grass.picture]
	vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&r.pictures[id].set,0,nil)
	vk.CmdBindVertexBuffers(cmd,0,1,&l.blades.handle,&offset)
	scale:=ms.blade_scale(c,width)
	for patch in l.grass.patches {
		count:=ms.grass_count(c,patch,scale)
		if count>0 do vk.CmdDraw(cmd,count,1,patch.first,0)
	}
}
