// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:mem"
import vk "vendor:vulkan"
import ms "mapscene"
import "api"
import "../world"
import "../core"

// Call on the rendering thread between frames. Mesh storage stays immutable
// and caller-owned until ready or removal. Handles are local to this level.
// Cells draw in the main world view only. Mirrors and portals omit them,
// and projected dynamic lights currently affect only the base scene.
Cell_Handle :: distinct u64
Cell_Result :: enum { Ok, No_Room, Invalid }
Cell_Part :: struct { first,count:u32, material:api.Handle }
Cell_Mesh :: struct {
	vertices:[]ms.Draw_Vertex,
	indices:[]u32,
	parts:[]Cell_Part,
}
MAX_CELLS :: 4096
CELL_BYTES :: 256<<20
CELL_PARTS :: 64
CELL_PAGE :: 8<<20
CELL_UPLOAD :: 2<<20

Cell_Draw :: struct { first,count:u32, mode,picture:int, finish:u64 }
Cell_Slot :: struct {
	id:Cell_Handle,
	mesh:Cell_Mesh,
	box:world.Bounds,
	draws:[]Cell_Draw,
	page,offset,size,uploaded,index_at:int,
	visible:bool,
	busy:[FRAME_COUNT]bool,
}
Cell_Page :: struct { buffer:Buffer, size:int }
Cell_Store :: struct {
	pages:[dynamic]Cell_Page,
	slots:[dynamic]^Cell_Slot, // ordered by page, offset
	serial:u64,
	stage:[FRAME_COUNT]Buffer,
	budget:int,
	last_bytes:int,
}

cell_ready :: proc(r:^Renderer,h:Cell_Handle)->bool {
	if h==0 {return false}
	for slot in r.level.cells.slots do if slot.id==h {return slot.uploaded==slot.size}
	return false
}

remove_cell :: proc(r:^Renderer,h:Cell_Handle)->bool {
	if h==0 {return false}
	for slot in r.level.cells.slots {
		if slot.id!=h {continue}
		slot.mesh={}
		slot.visible=false
		slot.id=0
		return true
	}
	return false
}

free_cells :: proc(r:^Renderer) {
	store:=&r.level.cells
	for slot in store.slots {
		delete(slot.draws)
		free(slot)
	}
	delete(store.slots)
	for &page in store.pages do free_buffer(r.device,&page.buffer)
	delete(store.pages)
	for &stage in store.stage do free_buffer(r.device,&stage)
	store^={}
}

// Reuse a gap only after the fences of every command that touched it.
// Negative frame means collect cancellations before a new add.
collect_cells :: proc(store:^Cell_Store,frame:int) {
	n:=0
	for slot in store.slots {
		if frame>=0 do slot.busy[frame]=false
		if slot.id==0 && slot.busy=={} {
			delete(slot.draws)
			free(slot)
			continue
		}
		store.slots[n]=slot
		n+=1
	}
	for len(store.slots)>n do pop(&store.slots)
}

cell_space :: proc(store:^Cell_Store,n:int)->(page,at,insert:int,ok:bool) {
	total:=0
	for &p,i in store.pages {
		total+=p.size
		page=i
		at=0
		for insert<len(store.slots) && store.slots[insert].page==i {
			slot:=store.slots[insert]
			if slot.offset-at>=n do return page,at,insert,true
			at=slot.offset+slot.size
			insert+=1
		}
		if p.size-at>=n do return page,at,insert,true
	}
	size:=max(n,CELL_PAGE)
	if size>CELL_BYTES-total {return}
	page=len(store.pages)
	append(&store.pages,Cell_Page{size=size})
	return page,0,insert,true
}

// Opaque, with one stage that never changes.
cell_group :: proc(g:^ms.Group)->bool {
	p:=&g.program
	return !p.offset && p.count==1 && p.sort==3 && p.deform_count==0 && ms.fixed_stage(&p.stages[0])
}

add_cell :: proc(r:^Renderer,mesh:Cell_Mesh)->(Cell_Handle,Cell_Result) {
	scene:=r.level.scene
	if scene==nil || scene.owner==nil || len(mesh.vertices)==0 || len(mesh.parts)==0 || len(mesh.indices)==0 {return 0,.Invalid}
	store:=&r.level.cells
	collect_cells(store,-1)
	if len(store.slots)>=MAX_CELLS || len(mesh.parts)>CELL_PARTS || len(mesh.vertices)>CELL_BYTES/24 || len(mesh.indices)>CELL_BYTES/4 {return 0,.No_Room}
	index_at:=len(mesh.vertices)*size_of(ms.Draw_Vertex)
	size:=index_at+4*len(mesh.indices)
	if size>CELL_BYTES {return 0,.No_Room}
	for i in mesh.indices do if int(i)>=len(mesh.vertices) {return 0,.Invalid}
	box:=world.Bounds{mesh.vertices[0].pos,mesh.vertices[0].pos}
	for &v in mesh.vertices {
		for x,j in v.pos {
			if !(abs(x)<=1e7) {return 0,.Invalid}
			box[0][j]=min(box[0][j],x)
			box[1][j]=max(box[1][j],x)
		}
	}
	draws:[CELL_PARTS]Cell_Draw
	for part,i in mesh.parts {
		if part.count==0 || part.count%3!=0 || int(part.first)+int(part.count)>len(mesh.indices) {return 0,.Invalid}
		m:=ms.material(scene.owner,part.material)
		if m==nil {return 0,.Invalid}
		g:=&m.group
		if !cell_group(g) {return 0,.Invalid}
		draws[i]={part.first,part.count,g.passes[0].mode,g.passes[0].pictures[0],g.passes[0].finish}
	}
	count:=len(mesh.parts)
	page,offset,at,ok:=cell_space(store,size)
	if !ok {return 0,.No_Room}
	store.serial+=1
	slot:=new(Cell_Slot)
	slot^={id=Cell_Handle(store.serial),mesh=mesh,box=box,draws=make([]Cell_Draw,count),
		page=page,offset=offset,size=size,index_at=index_at}
	copy(slot.draws,draws[:count])
	append(&store.slots,slot)
	for i:=len(store.slots)-1;i>at;i-=1 do store.slots[i]=store.slots[i-1]
	store.slots[at]=slot
	return slot.id,.Ok
}

// New cells are hidden. Change both sides of a detail swap before drawing.
show_cell :: proc(r:^Renderer,h:Cell_Handle,visible:bool)->bool {
	if h==0 {return false}
	for slot in r.level.cells.slots {
		if slot.id!=h || slot.uploaded!=slot.size {continue}
		slot.visible=visible
		return true
	}
	return false
}

// Each frame slot owns its staging memory until the submission fence signals.
// The byte budget includes both vertex and index data. A split may land in
// the middle of a vertex, but all Vulkan copy offsets are multiples of four.
stage_cell :: proc(slot:^Cell_Slot,dst:[]byte)->int {
	at:=slot.uploaded
	n:=min(slot.size-at,len(dst)) &~ 3
	end:=at+n
	if at<slot.index_at {
		next:=min(end,slot.index_at)
		copy(dst,mem.slice_to_bytes(slot.mesh.vertices)[at:next])
		at=next
	}
	if at<end {
		copy(dst[at-slot.uploaded:],mem.slice_to_bytes(slot.mesh.indices)[at-slot.index_at:end-slot.index_at])
	}
	slot.uploaded=end
	if end==slot.size do slot.mesh={}
	return n
}

upload_cells :: proc(r:^Renderer,cmd:vk.CommandBuffer)->core.Kind {
	store:=&r.level.cells
	collect_cells(store,r.next)
	stage:=&store.stage[r.next]
	budget:=store.budget>0 ? clamp(store.budget,4,CELL_UPLOAD) : CELL_UPLOAD
	store.last_bytes=0
	for slot in store.slots {
		if slot.id==0 || slot.size==slot.uploaded {continue}
		buf:=&store.pages[slot.page].buffer
		if buf.handle==0 {
			allocate_buffer(r,buf,vk.DeviceSize(store.pages[slot.page].size),
				{.INDEX_BUFFER,.VERTEX_BUFFER,.TRANSFER_DST},{.DEVICE_LOCAL}) or_return
		}
		if stage.handle==0 do mapped_buffer(r,stage,CELL_UPLOAD,{.TRANSFER_SRC}) or_return
		at:=store.last_bytes
		from:=slot.offset+slot.uploaded
		n:=stage_cell(slot,(cast([^]byte)stage.mapped)[at:budget])
		region:=vk.BufferCopy{srcOffset=vk.DeviceSize(at),dstOffset=vk.DeviceSize(from),size=vk.DeviceSize(n)}
		vk.CmdCopyBuffer(cmd,stage.handle,buf.handle,1,&region)
		slot.busy[r.next]=true
		store.last_bytes+=n
		if budget-store.last_bytes<4 {break}
	}
	if store.last_bytes>0 {
		barrier:=vk.MemoryBarrier{sType=.MEMORY_BARRIER,srcAccessMask={.TRANSFER_WRITE},
			dstAccessMask={.INDEX_READ,.VERTEX_ATTRIBUTE_READ}}
		vk.CmdPipelineBarrier(cmd,{.TRANSFER},{.VERTEX_INPUT},{},1,&barrier,0,nil,0,nil)
	}
	return .None
}

draw_cells :: proc(r:^Renderer,cmd:vk.CommandBuffer,c:^ms.Camera) {
	l:=&r.level
	last,texture:= -1,-1
	for slot in l.cells.slots {
		if !slot.visible || !ms.in_view(c,slot.box) {continue}
		slot.busy[r.next]=true
		buffer:=l.cells.pages[slot.page].buffer.handle
		offset:=vk.DeviceSize(slot.offset)
		vk.CmdBindVertexBuffers(cmd,0,1,&buffer,&offset)
		vk.CmdBindIndexBuffer(cmd,buffer,vk.DeviceSize(slot.offset+slot.index_at),.UINT32)
		for part in slot.draws {
			changed:=last!=part.mode
			if changed {
				last=part.mode
				vk.CmdBindPipeline(cmd,.GRAPHICS,surface_pipeline(l,last,true))
				vk.CmdPushConstants(cmd,r.layout,{.VERTEX},0,64,&c.transform)
			}
			if changed || l.scene.modes[last].state&ms.FINISH!=0 {
				options:=l.scene.modes[last].state>>28
				if l.scene.modes[last].state&ms.FINISH!=0 do options|=bind_finish(r,cmd,part.finish)
				vk.CmdPushConstants(cmd,r.layout,{.VERTEX},64,4,&options)
			}
			id:=l.white
			if part.picture>=0 do id=l.pictures[part.picture]
			if texture!=id {
				vk.CmdBindDescriptorSets(cmd,.GRAPHICS,r.layout,0,1,&r.pictures[id].set,0,nil)
				texture=id
			}
			vk.CmdDrawIndexed(cmd,part.count,1,part.first,0,0)
		}
	}
}
