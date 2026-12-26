// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "../core"
import "../files"
import "../lib/cells"
import "../render"
import ms "../render/mapscene"
import w "../world"
import "move"

// A map in cells: maps/NAME.list beside maps/NAME.bsp says which small maps lie in maps/NAME/, see
// tools/valley. They come and go around the player. Distances are in units, 32 to the metre.
NEEDED :: 1024 // a cell this near has to be there, or the player's time stands still
ACTIVE :: 3072
LOADED :: 16384
KEPT :: 20480
AHEAD :: 4 // seconds
MEMORY :: 128<<20 // for all cells together
SHARE :: 1*time.Millisecond // of each picture, for what the main thread does with cells
SPARE :: 32<<10 // in each cell's memory, for small lists and rounding

// One cell of the list. The loading thread writes why and took, and the main thread reads them only
// once the cell is ready or failed.
Entry :: struct {
    pak:^files.Pak,
    entry:files.Entry,
    loose:string, // or a file of its own
    bytes,planes,brushes,vertices,indices:int,
    near,far:Piece,
    why:string, // a constant
    read,took:time.Duration, // from the disk; altogether
    loads:int,
}

Valley :: struct {
    grid:cells.Grid,
    ground:Cells,
    paint:Paint,
    entries:[]Entry,
    report:cells.Report, // changes are only valid until the next picture
    begun:bool,
    held,stuck:int, // pictures without time since the beginning; without hope
}

entry_of :: proc(v:^Valley,cell:cells.Cell)->(e:^Entry,world:^^w.World) {
    x,y:=int(cell.x)-v.ground.from.x,int(cell.y)-v.ground.from.y
    if x<0 || y<0 || x>=v.ground.count.x || y>=v.ground.count.y do return nil,nil
    k:=y*v.ground.count.x+x
    return &v.entries[k],&v.ground.worlds[k]
}

@(private="file")
measure :: proc(data:rawptr,cell:cells.Cell)->cells.Need {
    v:=cast(^Valley)data
    e,_:=entry_of(v,cell)
    if e==nil || e.bytes==0 do return {}
    drawn:=v.paint.gpu!=nil ? e.vertices*size_of(ms.Draw_Vertex)+e.indices*size_of(u32) : 0
    return {block=e.bytes+e.planes*size_of(w.Plane)+e.brushes*size_of(w.Brush)+size_of(w.World)+drawn+SPARE}
}

// What the world's loader would take memory for without asking. The rest it checks itself.
@(private="file")
unfit :: proc(e:^Entry,data:[]byte)->string {
    if len(data)!=e.bytes || len(data)<size_of(w.Header) do return "its size isn't the list's"
    h:w.Header
    mem.copy(&h,raw_data(data),size_of(h))
    if int(h.lumps[2].size)!=e.planes*size_of(w.Disk_Plane) || int(h.lumps[8].size)!=e.brushes*size_of(w.Disk_Brush) ||
        int(h.lumps[10].size)!=e.vertices*size_of(w.Vertex) || int(h.lumps[11].size)!=e.indices*size_of(i32) { return "its counts aren't the list's" }
    if h.lumps[13].size>128*size_of(w.Surface) do return "over 128 surfaces"
    if h.lumps[3].size>1024*size_of(w.Node) || h.lumps[4].size>1024*size_of(w.Leaf) do return "over 1024 leaves"
    for n in ([2]int{4,13}) {
        if h.lumps[n].offset<0 || h.lumps[n].size<0 || int(h.lumps[n].offset)+int(h.lumps[n].size)>len(data) do return "damaged"
    }
    for k in 0..<int(h.lumps[4].size)/size_of(w.Leaf) {
        l:w.Leaf
        mem.copy(&l,&data[int(h.lumps[4].offset)+k*size_of(l)],size_of(l))
        if l.area>0 || l.cluster>1024 do return "it has areas or too many clusters"
    }
    for k in 0..<int(h.lumps[13].size)/size_of(w.Surface) {
        s:w.Surface
        mem.copy(&s,&data[int(h.lumps[13].offset)+k*size_of(s)],size_of(s))
        // shortcut: curves take memory nobody can say beforehand, count it in the list when a cell needs them.
        if s.kind==2 do return "it has curves"
    }
    return ""
}

// On the loading thread. Touches only this cell's entry, never the file system's state.
@(private="file")
load :: proc(data:rawptr,work:^cells.Work)->cells.Answer {
    v:=cast(^Valley)data
    e,_:=entry_of(v,work.cell)
    from:=time.tick_now()
    defer e.took=time.tick_since(from)
    e.loads+=1
    context.allocator=context.temp_allocator
    bytes:[]byte
    if e.pak!=nil {
        read,ok:=files.extract(e.pak,e.entry)
        if !ok { e.why="cannot be read"; return .Failed }
        bytes=read[:]
    } else {
        read,err:=os.read_entire_file(e.loose,context.temp_allocator)
        if err!=nil { e.why="cannot be read"; return .Failed }
        bytes=read
    }
    e.read=time.tick_since(from)
    e.why=unfit(e,bytes)
    if e.why!="" do return .Failed
    context.allocator=work.memory
    world,oops:=new(w.World)
    if oops!=nil { e.why="too large"; return .Failed }
    errors:=new(core.Errors,context.temp_allocator)
    if w.load(world,bytes,errors)!=.None { e.why="damaged"; return .Failed }
    ready:=new(Ready)
    ready.world=world
    if v.paint.gpu!=nil {
        first,count:=world.models[0].first_surface,world.models[0].surfaces
        ids:=make([]i32,count,context.temp_allocator)
        for &id,k in ids do id=first+i32(k)
        ready.mesh,e.why=build(&v.paint,world,ids,make([]ms.Draw_Vertex,e.vertices),make([]u32,e.indices),make([]render.Cell_Part,min(int(count),render.CELL_PARTS)))
        if e.why!="" do return .Failed
    }
    work.user=ready
    return .Done
}

// What the loading thread hands over.
@(private="file")
Ready :: struct { world:^w.World, mesh:render.Cell_Mesh }

// The walk sees a cell from here on, and no longer once free begins. Its picture comes when the
// graphics card has it, see paint: waiting for that here would use up the share.
@(private="file")
finish :: proc(data:rawptr,work:^cells.Work)->cells.Answer {
    e,world:=entry_of(cast(^Valley)data,work.cell)
    ready:=cast(^Ready)work.user
    world^=ready.world
    e.near.mesh=ready.mesh
    return .Done
}

@(private="file")
free_cell :: proc(data:rawptr,work:^cells.Work,reached:cells.Reached)->cells.Answer {
    v:=cast(^Valley)data
    e,world:=entry_of(v,work.cell)
    world^=nil
    take_away(&v.paint,&e.near)
    return .Done
}

@(private="file")
bad_list :: proc(errors:^core.Errors,name:string)->core.Kind {
    return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its list of cells is damaged.",name))
}

// Nothing to do for a map without a list. After start, because the base has to be there, and before the
// level is complete, because of the materials. Draws only when given the game and its renderer.
start_cells :: proc(s:^Session,fs:^files.System,errors:^core.Errors,no_loader:=false,game:^ms.Game=nil,gpu:^render.Renderer=nil)->core.Kind {
    path:=fmt.tprintf("maps/%s.list",s.path)
    f,found:=files.open(fs,path)
    if !found do return .None
    data,kind:=files.read(fs,&f)
    files.close(&f)
    defer delete(data)
    if kind!=.None do return kind
    text:=string(data[:])
    head,_:=strings.split_lines_iterator(&text)
    size,from,count:int
    words:=strings.fields(head,context.temp_allocator)
    if len(words)!=8 || words[0]!="cells" || words[1]!="1" do return bad_list(errors,s.path)
    ok:=true
    for x,k in ([3]^int{&size,&from,&count}) {
        fine:bool
        x^,fine=strconv.parse_int(words[3+2*k],10)
        ok&&=fine
    }
    if !ok || size<1024 || size>65536 || count<1 || count>64 || abs(from)>256 do return bad_list(errors,s.path)

    v:=new(Valley)
    s.valley=v
    v.entries=make([]Entry,count*count)
    v.ground={base=s.space.world,size=f32(size),from={from,from},count={count,count},worlds=make([]^w.World,count*count)}
    largest:=0
    for line in strings.split_lines_iterator(&text) {
        f:=strings.fields(line,context.temp_allocator)
        if len(f)==0 do continue
        n:[7]int
        if len(f)<12 || f[2]!="file" || f[4]!="planes" || f[6]!="brushes" || f[8]!="vertices" || f[10]!="indices" do return bad_list(errors,s.path)
        for k,i in ([7]int{0,1,3,5,7,9,11}) {
            fine:bool
            n[i],fine=strconv.parse_int(f[k],10)
            ok&&=fine
        }
        if !ok || abs(n[0])>512 || abs(n[1])>512 do return bad_list(errors,s.path)
        e,_:=entry_of(v,{i32(n[0]),i32(n[1])})
        // No more than a file can hold, so that the sums can't run over.
        if e==nil || e.bytes!=0 || n[2]<=0 || n[2]>16<<20 || n[3]<0 || n[3]>n[2] || n[4]<0 || n[4]>n[2] ||
            n[5]<0 || n[5]>n[2] || n[6]<0 || n[6]>n[2] { return bad_list(errors,s.path) }
        name:=fmt.tprintf("maps/%s/%d_%d.bsp",s.path,n[0],n[1])
        file,there:=files.open(fs,name)
        if !there do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its cell %d_%d is missing.",s.path,n[0],n[1]))
        packed:=0
        if file.pak!=nil { e.pak,e.entry,packed=file.pak,file.entry,file.entry.packed }
        else { e.loose=fmt.aprintf("%s/%s",files.which(fs,name),name) }
        files.close(&file)
        e.bytes,e.planes,e.brushes,e.vertices,e.indices=n[2],n[3],n[4],n[5],n[6]
        // Unpacking may take twice the size while it grows.
        largest=max(largest,packed+2*e.bytes)
    }
    if gpu!=nil {
        v.paint.game,v.paint.gpu=game,gpu
        start_paint(&v.paint,s.space.world) or_return
        load_far(s,fs,errors) or_return
    }
    def:=cells.Def{size=f32(size),must=NEEDED,active=ACTIVE,load=LOADED,free=KEPT,ahead=AHEAD,budget=MEMORY,temp=largest+64<<10,no_loader=no_loader}
    if err:=cells.init(&v.grid,def,{v,measure,load,finish,free_cell});err!=.None {
        return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: cells, %v.",s.path,err))
    }
    s.space.cells=&v.ground
    return .None
}

stop_cells :: proc(s:^Session) {
    v:=s.valley
    if v==nil do return
    cells.destroy(&v.grid)
    stop_paint(v)
    for e in v.entries do delete(e.loose)
    delete(v.entries)
    delete(v.ground.worlds)
    free(v)
    s.valley,s.space.cells=nil,nil
}

// Once for each picture, before tick, also while a menu is open.
move_cells :: proc(s:^Session,errors:^core.Errors,share:=SHARE)->core.Kind {
    v:=s.valley
    if v==nil do return .None
    err:cells.Error
    v.report,err=cells.update(&v.grid,cells.from_world({},s.player.pos,v.ground.size),s.player.velocity,share)
    if err!=.None do return core.raise_error(errors,.Drop,fmt.tprintf("Cells: %v.",err))
    for c in v.report.changes {
        if c.now!=.Failed do continue
        e,_:=entry_of(v,c.cell)
        return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its cell %d_%d: %s.",s.path,c.cell.x,c.cell.y,e.why))
    }
    paint(v,s.player.pos)
    if v.report.missing==0 && v.paint.unseen==0 do v.begun=true
    // Nothing on its way, for longer than a cell takes to go: no room for what is needed.
    v.stuck=v.report.missing>0 && v.report.waiting==0 ? v.stuck+1 : 0
    if v.stuck>120 do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its cells need too much memory.",s.path))
    return .None
}

// Whether the player has to wait for the ground or its picture.
hold :: proc(s:^Session)->bool {
    v:=s.valley
    if v==nil || s.noclip || v.report.missing==0 && v.paint.unseen==0 && v.begun do return false
    if v.begun do v.held+=1
    return true
}

// The question of the walk, put to the map or, for a map in cells, to the cells there.
@(private)
ask :: proc(space:^Space,start,end,mins,maxs:move.Vec,mask:i32)->w.Trace {
    if space.cells!=nil do return trace_cells(space.cells,start,end,mins,maxs,mask)
    return w.trace(space.world,start,end,{mins,maxs},0,mask)
}
