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
	mesh:=Cell_Mesh{v[:],index[:],[]Cell_Part{{0,3,1}},nil}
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
	testing.expect(t,cell_ready(r,id) && slot.mesh.vertices==nil && slot.shown==0 && show_cell(r,id,true))
	slot.busy={true,true}
	testing.expect(t,remove_cell(r,id) && !cell_ready(r,id) && !remove_cell(r,id))
	testing.expect(t,slot.shown==0)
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

// Two looks, each with a triangle of the pieces 0, 1 and 5, one piece after the other along x.
@(test)
cell_pieces :: proc(t:^testing.T) {
	g:=new(ms.Game)
	defer free(g)
	m:[2]ms.Material
	for &one,k in m {
		one.group.program.count=1
		one.group.program.sort=3
		one.group.passes[0].pictures[0]=k
		append(&g.materials,&one)
	}
	defer delete(g.materials)
	g.scene.owner=g
	r:=new(Renderer)
	defer free(r)
	r.level.scene=&g.scene
	store:=&r.level.cells
	defer delete(store.pages)
	defer delete(store.slots)
	v:[18]ms.Draw_Vertex
	index:[18]u32
	parts:[6]Cell_Part
	pieces:=[6]u8{0,1,5,0,1,5}
	for &p,i in parts {
		p={u32(3*i),3,1+i32(i/3)}
		for k in 0..<3 {
			v[3*i+k].pos={f32(pieces[i])*100+f32(k),f32(k%2),0}
			index[3*i+k]=u32(3*i+k)
		}
	}
	id,ok:=add_cell(r,{v[:],index[:],parts[:],pieces[:]})
	testing.expect(t,ok==.Ok)
	slot:=store.slots[0]
	testing.expect(t,slot.boxes[5]=={{500,0,0},{502,1,0}})
	runs :: proc(slot:^Cell_Slot,seen:u64)->(n:int,triangles:u32) {
		at:=0
		for run in next_run(slot.draws,seen,&at) { n+=1; triangles+=run.count/3 }
		return
	}
	for c in ([][3]u64{{~u64(0),2,6},{1|2,2,4},{1|32,4,4},{2,2,2},{4,0,0}}) {
		n,triangles:=runs(slot,c[0])
		testing.expect(t,n==int(c[1]) && u64(triangles)==c[2])
	}
	// Seen from x 50 along x: piece 0 lies behind, and 5 is hidden.
	slot.uploaded=slot.size
	testing.expect(t,show_pieces(r,id,~u64(32)))
	c:=ms.Camera{eye={50,0,0}}
	for &p in c.planes do p={1,0,0}
	tally:[ms.Culled]ms.Tally
	testing.expect_value(t,seen_pieces(slot,&c,&tally),2)
	testing.expect(t,tally[.Groups]=={1,1} && tally[.Cells]=={2,1})
	c.all=true
	testing.expect_value(t,seen_pieces(slot,&c,&tally),3)
	// 51 steps on lies the cell, and so does the centre.
	slot.corner=51*CELL_STEP
	testing.expect_value(t,seen_pieces(slot,&c,&tally,{51*CELL_STEP,0,0}),3)
	c.all=false
	testing.expect_value(t,seen_pieces(slot,&c,&tally,{51*CELL_STEP,0,0}),3) // both lie ahead now
	testing.expect(t,cell_instance({})==0 && cell_instance({-1,2})==0x2ffff && cell_instance({3,-32768})==0x80000003)
	_,crooked:=add_cell(r,{v[:],index[:],parts[:],pieces[:]},{CELL_STEP,1})
	testing.expect_value(t,crooked,Cell_Result.Invalid)
	pieces[2]=64
	_,bad:=add_cell(r,{v[:],index[:],parts[:],pieces[:]})
	testing.expect(t,bad==.Invalid && len(store.slots)==1)
	free_slot(slot)
}

@(test)
reverse_viewport :: proc(t:^testing.T) {
	vp:=vk.Viewport{maxDepth=1}
	testing.expect(t,set_depth_range(&vp,true,false,true) && vp.minDepth==0 && vp.maxDepth==0)
	testing.expect(t,set_depth_range(&vp,false,true,true) && vp.minDepth==0.7 && vp.maxDepth==1)
	testing.expect(t,set_depth_range(&vp,false,false,true) && vp.minDepth==0 && vp.maxDepth==1)
}
