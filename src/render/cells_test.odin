// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:testing"
import vk "vendor:vulkan"
import "core:mem"
import "core:bytes"
import ms "mapscene"

@(test)
cell_lifetime :: proc(t:^testing.T) {
	g:=new(ms.Game)
	defer free(g)
	m:ms.Material
	m.group.program.count=1
	m.group.program.sort=3
	append(&g.materials,&m)
	defer delete(g.materials)
	g.scene.owner=g
	r:=new(Renderer)
	defer free(r)
	r.level.scene=&g.scene
	store:=&r.level.cells
	defer delete(store.pages)
	defer delete(store.slots)
	v:=[3]ms.Draw_Vertex{{pos={0,0,1}},{pos={1,0,2}},{pos={0,2,3}}}
	index:=[3]u32{0,1,2}
	mesh:=Cell_Mesh{v[:],index[:],[]Cell_Part{{0,3,1}}}
	id,ok:=add_cell(r,mesh)
	testing.expect(t,ok==.Ok && !cell_ready(r,id) && !show_cell(r,id,true))
	slot:=store.slots[0]
	testing.expect(t,raw_data(slot.mesh.vertices)==raw_data(v[:]) && slot.box[1]=={1,2,3})
	buf:[84]byte
	at:=0
	for at<len(buf) {
		n:=stage_cell(slot,buf[at:min(len(buf),at+21)])
		testing.expect(t,n>0 && n<=21)
		at+=n
	}
	testing.expect(t,bytes.equal(buf[:72],mem.slice_to_bytes(v[:])) && bytes.equal(buf[72:],mem.slice_to_bytes(index[:])))
	testing.expect(t,cell_ready(r,id) && slot.mesh.vertices==nil && !slot.visible && show_cell(r,id,true))
	slot.busy={true,true}
	testing.expect(t,remove_cell(r,id) && !cell_ready(r,id) && !remove_cell(r,id))
	testing.expect(t,!slot.visible)
	draw_cells(r,nil,&ms.Camera{})
	collect_cells(store,0)
	draw_cells(r,nil,&ms.Camera{})
	testing.expect(t,len(store.slots)==1)
	other,_:=add_cell(r,mesh)
	testing.expect(t,store.slots[1].offset==84 && remove_cell(r,other))
	collect_cells(store,1)
	testing.expect(t,len(store.slots)==0)
	again,_:=add_cell(r,mesh)
	testing.expect(t,again!=id && store.slots[0].offset==0 && !show_cell(r,id,true))
	testing.expect(t,remove_cell(r,again))
	collect_cells(store,-1)
	index[0]=3
	_,bad:=add_cell(r,mesh)
	testing.expect(t,bad==.Invalid)
	mesh.parts=make([]Cell_Part,CELL_PARTS+1)
	defer delete(mesh.parts)
	_,full:=add_cell(r,mesh)
	testing.expect(t,full==.No_Room)
}

@(test)
reverse_viewport :: proc(t:^testing.T) {
	vp:=vk.Viewport{maxDepth=1}
	testing.expect(t,set_depth_range(&vp,true,false,true) && vp.minDepth==0 && vp.maxDepth==0)
	testing.expect(t,set_depth_range(&vp,false,true,true) && vp.minDepth==0.7 && vp.maxDepth==1)
	testing.expect(t,set_depth_range(&vp,false,false,true) && vp.minDepth==0 && vp.maxDepth==1)
}
