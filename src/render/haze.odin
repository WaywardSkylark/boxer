// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:math/linalg"
import vk "vendor:vulkan"
import ms "mapscene"

// Fragment push constants occupy bytes 68..127, reused by the brightness pass.
// Send the view axes once per camera. This keeps the existing
// vertex formats and avoids another interpolated attribute on every triangle.
Air :: struct {
	dusk, scale, altitude: f32,
	ray, right, forward: [4]f32,
}
#assert(size_of(Air)==60)

air_for_view :: proc(s:^ms.Scene, c:^ms.Camera, vp:vk.Viewport, world:bool) -> Air {
	if !world || vp.width<=0 || vp.height<=0 do return {dusk= -1}
	x:=ms.Vec{c.sky[0,0],c.sky[0,1],c.sky[0,2]}
	y:=ms.Vec{c.sky[1,0],c.sky[1,1],c.sky[1,2]}
	dx:=2/(vp.width*linalg.length(x))
	dy:= -2/(vp.height*linalg.length(y))
	a:=Air{
		dusk=s.air.dusk, scale=1/f32(u32(1)<<s.settings.overbright), altitude=c.eye.z,
		ray={dx,dy,-(vp.x+vp.width*0.5)*dx,-(vp.y+vp.height*0.5)*dy},
		right={c.right.x,c.right.y,c.right.z,c.up.z},
		forward={c.forward.x,c.forward.y,c.forward.z,0},
	}
	a.forward.w=clamp(c.mist_strength,0,1)
	return a
}

push_air :: proc(r:^Renderer, cmd:vk.CommandBuffer, c:^ms.Camera, vp:vk.Viewport, world:bool) {
	s:=r.level.scene
	if !s.air.enabled && r.level.shine.set==0 do return
	params:=air_for_view(s,c,vp,world)
	if !s.air.enabled || !world {
		params.scale=1/f32(u32(1)<<s.settings.overbright)
		params.dusk= -1
		// No sky rays needed. Send the eye directly to the wet surface.
		params.right={c.eye.x,c.eye.y,c.eye.z,0}
	}
	vk.CmdPushConstants(cmd,r.layout,{.FRAGMENT},68,size_of(params),&params)
}

// At the horizon alpha blends tend to the sky. Extra light must instead
// tend to zero, and the filter stage of a two-pass material to white.
mist_blend :: proc(state:u32) -> u32 {
	src,dst:=state&15,(state>>4)&15
	if (src==3 && dst==1) || (src==1 && dst==3) do return 3
	if dst==2 || dst==4 do return 2
	return 1
}
