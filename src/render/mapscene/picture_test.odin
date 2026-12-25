// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:testing"
import world "../../world"
import "../api"
import sh "../script"

@(test)
mirror_billboards :: proc(t:^testing.T) {
	r:=api.Refdef{view_axis={{1,0,0},{0,1,0},{0,0,1}},fov_x=90,fov_y=70}
	panel:=api.Entity{kind=.Portal_Surface,axis=r.view_axis}
	g:Game
	defer shutdown(&g)
	s:=&g.scene
	h,status:=register_shader(&g,"$whiteimage")
	testing.expect(t,status==.None && h>0)
	g.beam=h
	reserve(&s.indices,12)
	reserve(&s.scratch,4)
	reserve(&s.output,8)
	reserve(&s.batches,2)
	for mirror in ([2]bool{true,false}) {
		if !mirror {panel.old_origin.x=50}
		c:=portal_view(&r,&panel,{-1,0,0},0).camera
		e:=api.Entity{kind=.Sprite,radius=4,rotation=90,custom_shader=g.beam}
		effect(&g,&c,&e)
		// A quarter turn puts the horizontal sprite axis along camera up.
		sign:=f32(mirror ? -1 : 1)
		d:=s.scratch[1].pos-s.scratch[0].pos
		testing.expect(t,abs(world.dot(d,c.up)-sign*8)<0.001)
		deform(s.scratch[:],&sh.Deform{kind=.Sprite},&c,0)
		d=s.scratch[1].pos-s.scratch[0].pos
		testing.expect(t,abs(world.dot(d,c.right)-sign*8)<0.001)
	}
}

@(test)
rail_core_gradient :: proc(t:^testing.T) {
	g:Game
	defer shutdown(&g)
	s:=&g.scene
	h,_:=register_shader(&g,"$whiteimage")
	reserve(&s.indices,6)
	reserve(&s.scratch,4)
	reserve(&s.output,4)
	reserve(&s.batches,1)
	c:=camera({},1)
	e:=api.Entity{kind=.Rail_Core,custom_shader=h,old_origin={128,64,0},origin={128,-64,0},shader_rgba=255}
	effect(&g,&c,&e)
	// Only the first triangle contains the dim start corner. Both ends
	// of the shared diagonal must be at full intensity.
	dim:=0
	for index in s.indices {
		if s.scratch[index].color[0]==63 {dim+=1}
	}
	testing.expect(t,len(s.indices)==6 && dim==1)
}
