// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:testing"
import vk "vendor:vulkan"
import ms "mapscene"

@(test)
air_rays :: proc(t:^testing.T) {
	s:=ms.Scene{air={true,0}}
	c:=ms.camera({eye={3,4,512}},2)
	vp:=vk.Viewport{x=10,y=20,width=800,height=400}
	day:=air_for_view(&s,&c,vp,true)
	testing.expect(t,day.dusk==0 && day.altitude==512 && day.scale==1)
	testing.expect(t,day.right==[4]f32{0,-1,0,1} && day.forward==[4]f32{1,0,0,0})
	testing.expect(t,abs(day.ray.x*410+day.ray.z)<0.00001 && abs(day.ray.y*220+day.ray.w)<0.00001)
	testing.expect(t,abs(day.ray.x*10+day.ray.z+1)<0.00001 && abs(day.ray.y*20+day.ray.w-0.5)<0.00001)
	s.air.dusk=1
	s.settings.overbright=1
	dusk:=air_for_view(&s,&c,vp,true)
	testing.expect(t,dusk.scale==0.5 && dusk.dusk==1)
	s.air.dusk=0.5
	middle:=air_for_view(&s,&c,vp,true)
	testing.expect(t,middle.dusk==0.5 && middle.ray==day.ray)
	testing.expect(t,air_for_view(&s,&c,vp,false).dusk<0)
}

@(test)
mist_push_and_blends :: proc(t:^testing.T) {
	s:=ms.Scene{air={true,0},mist={1024,4096,2048,1}}
	c:=ms.camera({eye={0,0,512}},1)
	c.mist_strength=0.5
	vp:=vk.Viewport{width=640,height=720}
	a:=air_for_view(&s,&c,vp,true)
	testing.expect(t,a.forward.w==0.5 && a.altitude==512)
	testing.expect(t,air_for_view(&s,&c,vp,false).dusk<0)
	testing.expect(t,mist_blend(0)==1 && mist_blend(0x65)==1)
	testing.expect(t,mist_blend(0x22)==2 && mist_blend(0x25)==2)
	testing.expect(t,mist_blend(0x13)==3 && mist_blend(0x31)==3)
}
