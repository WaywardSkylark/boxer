// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:mem"
import "core:time"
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
	pieces:[]u8, // none, or for each part which of the up to 64 pieces it belongs to, see show_piece
}
MAX_CELLS :: 4096
CELL_BYTES :: 256<<20
CELL_PARTS :: 64 // of each piece
CELL_PIECES :: 64
CELL_PAGE :: 8<<20
CELL_UPLOAD :: 2<<20
CELL_STEP :: 256 // units, as in map.vert

Cell_Draw :: struct { first,count:u32, mode,picture:int, finish:u64, piece:u8 }
Cell_Slot :: struct {
	id:Cell_Handle,
	mesh:Cell_Mesh,
	corner:[2]int, // its vertices count from here, in units
	box:world.Bounds, // from there too
	draws:[]Cell_Draw,
	page,offset,size,uploaded,index_at:int,
	boxes:[]world.Bounds, // of the pieces, when there are several
	shown:u64, // a bit for each piece
	busy:[FRAME_COUNT]bool,
}
Cell_Page :: struct { buffer:Buffer, size:int }
Cell_Store :: struct {
	pages:[dynamic]Cell_Page,
	slots:[dynamic]^Cell_Slot, // ordered by page, offset
	serial:u64,
	centre:[2]int, // what the view and all else in the scene count from, in multiples of CELL_STEP
	stage:[FRAME_COUNT]Buffer,
	budget:int,
	last_bytes:int,
	took:time.Duration, // the last picture's upload, on the processor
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
		slot.shown=0
		slot.id=0
		return true
	}
	return false
}

free_cells :: proc(r:^Renderer) {
	store:=&r.level.cells
	for slot in store.slots do free_slot(slot)
	delete(store.slots)
	for &page in store.pages do free_buffer(r.device,&page.buffer)
	delete(store.pages)
	for &stage in store.stage do free_buffer(r.device,&stage)
	store^={}
}

free_slot :: proc(slot:^Cell_Slot) {
	delete(slot.draws)
	delete(slot.boxes)
	free(slot)
}

// Reuse a gap only after the fences of every command that touched it.
// Negative frame means collect cancellations before a new add.
collect_cells :: proc(store:^Cell_Store,frame:int) {
	n:=0
	for slot in store.slots {
		if frame>=0 do slot.busy[frame]=false
		if slot.id==0 && slot.busy=={} {
			free_slot(slot)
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

// `corner`: where its vertices count from, in multiples of CELL_STEP.
add_cell :: proc(r:^Renderer,mesh:Cell_Mesh,corner:=[2]int{})->(Cell_Handle,Cell_Result) {
	if corner.x%CELL_STEP!=0 || corner.y%CELL_STEP!=0 {return 0,.Invalid}
	scene:=r.level.scene
	if scene==nil || scene.owner==nil || len(mesh.vertices)==0 || len(mesh.parts)==0 || len(mesh.indices)==0 {return 0,.Invalid}
	store:=&r.level.cells
	collect_cells(store,-1)
	most:=len(mesh.pieces)>0 ? CELL_PARTS*CELL_PIECES : CELL_PARTS
	if len(mesh.pieces)>0 && len(mesh.pieces)!=len(mesh.parts) {return 0,.Invalid}
	if len(store.slots)>=MAX_CELLS || len(mesh.parts)>most || len(mesh.vertices)>CELL_BYTES/24 || len(mesh.indices)>CELL_BYTES/4 {return 0,.No_Room}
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
	draws:=make([]Cell_Draw,len(mesh.parts))
	boxes:[]world.Bounds
	kept:=false
	defer if !kept { delete(draws); delete(boxes) }
	if len(mesh.pieces)>0 {
		boxes=make([]world.Bounds,CELL_PIECES)
		for &b in boxes do b={max(f32),min(f32)}
	}
	for part,i in mesh.parts {
		if part.count==0 || part.count%3!=0 || int(part.first)+int(part.count)>len(mesh.indices) {return 0,.Invalid}
		m:=ms.material(scene.owner,part.material)
		if m==nil {return 0,.Invalid}
		g:=&m.group
		if !cell_group(g) {return 0,.Invalid}
		draws[i]={part.first,part.count,g.passes[0].mode,g.passes[0].pictures[0],g.passes[0].finish,0}
		if len(boxes)==0 {continue}
		k:=mesh.pieces[i]
		if k>=CELL_PIECES {return 0,.Invalid}
		draws[i].piece=k
		b:=&boxes[k]
		for n in mesh.indices[part.first:][:part.count] do for x,j in mesh.vertices[n].pos {
			b[0][j]=min(b[0][j],x)
			b[1][j]=max(b[1][j],x)
		}
	}
	page,offset,at,ok:=cell_space(store,size)
	if !ok {return 0,.No_Room}
	store.serial+=1
	slot:=new(Cell_Slot)
	slot^={id=Cell_Handle(store.serial),mesh=mesh,corner=corner,box=box,draws=draws,boxes=boxes,
		page=page,offset=offset,size=size,index_at=index_at}
	kept=true
	append(&store.slots,slot)
	for i:=len(store.slots)-1;i>at;i-=1 do store.slots[i]=store.slots[i-1]
	store.slots[at]=slot
	return slot.id,.Ok
}

// New cells are hidden. Change both sides of a detail swap before drawing.
show_cell :: proc(r:^Renderer,h:Cell_Handle,visible:bool)->bool { return show_pieces(r,h,visible ? ~u64(0) : 0) }

// A bit for each piece, the lowest for piece 0.
show_pieces :: proc(r:^Renderer,h:Cell_Handle,shown:u64)->bool {
	if h==0 {return false}
	for slot in r.level.cells.slots {
		if slot.id!=h || slot.uploaded!=slot.size {continue}
		slot.shown=shown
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
	from_tick:=time.tick_now()
	defer store.took=time.tick_since(from_tick)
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

// The pieces to draw from here, as bits.
seen_pieces :: proc(slot:^Cell_Slot,c:^ms.Camera,tally:^[ms.Culled]ms.Tally,at:=[3]f32{})->(seen:u64) {
	if slot.shown==0 {return 0}
	single:=len(slot.boxes)==0
	all:=&tally[single ? .Cells : .Groups]
	all.tested+=1
	if !ms.in_view(c,{slot.box[0]+at,slot.box[1]+at}) {return 0}
	all.drawn+=1
	if single {return ~u64(0)}
	for &b,k in slot.boxes do if slot.shown>>uint(k)&1!=0 && b[0].x<=b[1].x {
		tally[.Cells].tested+=1
		if ms.in_view(c,{b[0]+at,b[1]+at}) { seen|=1<<uint(k); tally[.Cells].drawn+=1 }
	}
	return
}

// The next parts of a slot that one call draws: neighbours in the buffer with the same look.
next_run :: proc(draws:[]Cell_Draw,seen:u64,at:^int)->(run:Cell_Draw,ok:bool) {
	for at^<len(draws) {
		d:=draws[at^]
		if seen>>uint(d.piece)&1==0 {
			if ok {return}
			at^+=1
			continue
		}
		if !ok { run,ok=d,true }
		else if d.first==run.first+run.count && d.mode==run.mode && d.picture==run.picture && d.finish==run.finish { run.count+=d.count }
		else {return}
		at^+=1
	}
	return
}

// Each draw has a number its instances begin with. It is 0 for all else that map.vert draws, and for a cell map.vert
// reads the way from the centre out of it, in steps: x below, y above.
cell_instance :: proc(way:[2]int)->u32 { return u32(u16(i16(way.x))) | u32(u16(i16(way.y)))<<16 }

draw_cells :: proc(r:^Renderer,cmd:vk.CommandBuffer,c:^ms.Camera) {
	l:=&r.level
	last,texture:= -1,-1
	for slot in l.cells.slots {
		way:=(slot.corner-l.cells.centre)/CELL_STEP
		if max(abs(way.x),abs(way.y))>32767 {continue} // over 250 km
		seen:=seen_pieces(slot,c,&l.scene.tally,{f32(way.x),f32(way.y),0}*CELL_STEP)
		if seen==0 {continue}
		slot.busy[r.next]=true
		buffer:=l.cells.pages[slot.page].buffer.handle
		offset:=vk.DeviceSize(slot.offset)
		vk.CmdBindVertexBuffers(cmd,0,1,&buffer,&offset)
		vk.CmdBindIndexBuffer(cmd,buffer,vk.DeviceSize(slot.offset+slot.index_at),.UINT32)
		at:=0
		for part in next_run(slot.draws,seen,&at) {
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
			vk.CmdDrawIndexed(cmd,part.count,1,part.first,0,cell_instance(way))
		}
	}
}
