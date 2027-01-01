// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"
import "../core"
import "../files"
import "../lib/cells"
import "../render"
import ms "../render/mapscene"
import "../things"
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
    made:bool, // or none, see maker.odin
    bytes,planes,brushes,vertices,indices:int,
    near:Piece,
    ground,rim,count:int, // triangles of the ground and beyond it, and things
    things:^Cell_Things, // from the loading thread, until the cell goes
    copies:[]Standing, // as long as the cell is there
    why:string, // a constant
    read,took:time.Duration, // from the disk; altogether
    loads:int,
}

Valley :: struct {
    room:^Cell_Things, // regular BSP with a .things list, no streaming
    grid:cells.Grid,
    ground:Cells,
    paint:Paint,
    live:[dynamic]^Area, // those of ground that are there
    most:Entry, // what one cell takes at most, or only whether there is ground for things
    // For a world in areas, see areas.odin.
    wide:cells.Grid,
    maker:^Maker, // the game's, or nil
    step:int, // cells the player may be from the centre before it moves. 0: it stays where it is
    lines:[]Line,
    far_bytes:int, // of the largest far ground
    fs:^files.System,
    name:string, // the session's
    report:cells.Report, // changes are only valid until the next picture
    begun:bool,
    held,stuck:int, // pictures without time since the beginning; without hope
    look:Things_Look,
    kinds:[COPY_KINDS]Copy_Kind, // the models of what stands in the cells
    kind_count:int,
    things:Things, // without a world when the list has no ground for them
    broken:bool, // no memory for things
}

entry_of :: proc(v:^Valley,cell:cells.Cell)->(e:^Entry,world:^^w.World) {
    x,y:=int(cell.x)-v.ground.from.x,int(cell.y)-v.ground.from.y
    a,k:=area_of(&v.ground,x,y)
    if a==nil do return nil,nil
    return &a.entries[k],&a.worlds[k]
}

@(private="file")
measure :: proc(data:rawptr,cell:cells.Cell)->cells.Need {
    v:=cast(^Valley)data
    e,_:=entry_of(v,cell)
    if e==nil || e.bytes==0 do return {}
    drawn:=v.paint.gpu!=nil ? e.vertices*size_of(ms.Draw_Vertex)+e.indices*size_of(u32) : 0
    need:=e.bytes+e.planes*size_of(w.Plane)+e.brushes*size_of(w.Brush)+size_of(w.World)+drawn+SPARE
    if v.things.world!=nil do need+=things_room(e.ground,e.rim,e.count)
    return {block=need}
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
    if work.step==0 do sync.atomic_add(users_of(v,work.cell),1)
    if work.step>0 {
        // The things in a step of their own: the file is no longer in temporary memory.
        defer e.took+=time.tick_since(from)
        // With things the centre never moves.
        corner:=v.ground.apart ? move.Vec{f32(work.cell.x),f32(work.cell.y),0}*v.ground.size : {}
        e.things,e.why=things_load((cast(^Ready)work.user).world,work.cell,v.ground.size,work.memory,lists=v.things.world.def.lists,corner=corner)
        return e.things!=nil ? .Done : .Failed
    }
    defer e.took=time.tick_since(from)
    e.loads+=1
    context.allocator=context.temp_allocator
    bytes:[]byte
    if e.made {
        bytes,e.why=made_cell(v,int(work.cell.x)-v.ground.from.x,int(work.cell.y)-v.ground.from.y)
        if e.why!="" do return .Failed
    } else if e.pak!=nil {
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
    ready.copies,e.why=read_copies(world.entities,v.kind_count,v.ground.apart ? {} : corner_of(&v.ground,int(work.cell.x)-v.ground.from.x,int(work.cell.y)-v.ground.from.y))
    if e.why!="" do return .Failed
    if v.paint.gpu!=nil {
        first,count:=world.models[0].first_surface,world.models[0].surfaces
        ids:=make([]i32,count,context.temp_allocator)
        for &id,k in ids do id=first+i32(k)
        ready.mesh,e.why=build(&v.paint,world,ids,make([]ms.Draw_Vertex,e.vertices),make([]u32,e.indices),make([]render.Cell_Part,min(int(count),render.CELL_PARTS)))
        if e.why!="" do return .Failed
    }
    work.user=ready
    return v.things.world!=nil ? .More : .Done
}

// Begun is counted here and ended in free_cell, whatever becomes of the cell in between.
@(private="file")
users_of :: proc(v:^Valley,cell:cells.Cell)->^int {
    a,_:=area_of(&v.ground,int(cell.x)-v.ground.from.x,int(cell.y)-v.ground.from.y)
    return &a.users
}

// What the loading thread hands over.
@(private="file")
Ready :: struct { world:^w.World, mesh:render.Cell_Mesh, copies:[]Standing }

// The walk sees a cell from here on, and no longer once free begins. Its picture comes when the
// graphics card has it, see paint: waiting for that here would use up the share.
@(private="file")
finish :: proc(data:rawptr,work:^cells.Work)->cells.Answer {
    v:=cast(^Valley)data
    e,world:=entry_of(v,work.cell)
    if v.things.world!=nil {
        err:=things.enter(v.things.world,work.cell,e.things.ground,e.things.starts,e.things.friction)
        if err!=.None {
            e.why=err==.Out_Of_Memory ? "no memory for its things" : "its things can't be used"
            return .Failed
        }
    }
    ready:=cast(^Ready)work.user
    world^=ready.world
    e.near.mesh,e.copies=ready.mesh,ready.copies
    return .Done
}

@(private="file")
free_cell :: proc(data:rawptr,work:^cells.Work,reached:cells.Reached)->cells.Answer {
    v:=cast(^Valley)data
    e,world:=entry_of(v,work.cell)
    // The ground is in the memory that goes now.
    if reached==.Ready && v.things.world!=nil && things.leave(v.things.world,work.cell)!=.None do v.broken=true
    e.things,e.copies,world^=nil,nil,nil
    take_away(&v.paint,&e.near)
    sync.atomic_sub(users_of(v,work.cell),1)
    return .Done
}

@(private="file")
bad_list :: proc(errors:^core.Errors,name:string)->core.Kind {
    return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its list of cells is damaged.",name))
}

// One line of a list. ground, rim and count are missing in a list from before there were things.
@(private)
read_line :: proc(line:string)->(cell:[2]int,e:Entry,with_ground,ok:bool) {
    f:=strings.fields(line,context.temp_allocator)
    if len(f)!=12 && len(f)!=18 do return
    cell.x=strconv.parse_int(f[0],10) or_return
    cell.y=strconv.parse_int(f[1],10) or_return
    read_numbers(f[2:12],{"file","planes","brushes","vertices","indices"},{&e.bytes,&e.planes,&e.brushes,&e.vertices,&e.indices}) or_return
    // No more than a file can hold, so that the sums can't run over.
    if abs(cell.x)>2048 || abs(cell.y)>2048 || e.bytes<=0 || e.bytes>16<<20 do return
    for n in ([4]int{e.planes,e.brushes,e.vertices,e.indices}) do if n<0 || n>e.bytes do return
    if len(f)==12 do return cell,e,false,true
    read_numbers(f[12:],{"ground","rim","things"},{&e.ground,&e.rim,&e.count}) or_return
    for n in ([3]int{e.ground,e.rim,e.count}) do if n<0 || n>e.bytes do return
    return cell,e,true,true
}

// Each a word and its number, in this order.
@(private)
read_numbers :: proc(f,names:[]string,numbers:[]^int)->bool {
    if len(f)!=2*len(names) do return false
    for name,k in names {
        if f[2*k]!=name do return false
        numbers[k]^=strconv.parse_int(f[2*k+1],10) or_return
    }
    return true
}

// Nothing to do for a map without a list. After start, because the base has to be there, and before the
// level is complete, because of the materials. Draws only when given the game and its renderer. `lists`: nil is Boxer's own.
start_cells :: proc(s:^Session,fs:^files.System,errors:^core.Errors,no_loader:=false,game:^ms.Game=nil,gpu:^render.Renderer=nil,lists:^things.Lists=nil,maker:^Maker=nil)->core.Kind {
    path:=fmt.tprintf("maps/%s.list",s.path)
    f,found:=files.open(fs,path)
    if !found do return start_room(s,fs,errors,game,lists)
    data,kind:=files.read(fs,&f)
    files.close(&f)
    defer delete(data)
    if kind!=.None do return kind
    text:=string(data[:])
    head,_:=strings.split_lines_iterator(&text)
    words:=strings.fields(head,context.temp_allocator)
    if len(words)<2 || words[0]!="cells" do return bad_list(errors,s.path)
    size,from,count,total:int // total: the things of all cells
    v:=new(Valley)
    s.valley,v.maker=v,maker
    most:=&v.most
    areas:=words[1]=="2"
    ok:bool
    if areas {
        ok=read_numbers(words[2:],{"size","from","count","step","file","ground","rim","things","all","far"},
            {&size,&from,&count,&v.step,&most.bytes,&most.ground,&most.rim,&most.count,&total,&v.far_bytes})
        // Only then whole cells are exact in 32-bit numbers, and multiples of the graphics card's steps.
        ok&&=size&(size-1)==0 && v.step>=0 && v.step<=64
        ok&&=count<=1024 && abs(from)<=1024 && from%AREA==0 && total>=0 && most.bytes>0 && most.bytes<=16<<20 && v.far_bytes>0 && v.far_bytes<=16<<20
        for n in ([3]int{most.ground,most.rim,most.count}) do ok&&=n>=0 && n<=most.bytes
    } else {
        ok=words[1]=="1" && read_numbers(words[2:],{"size","from","count"},{&size,&from,&count}) && count<=64 && abs(from)<=256
    }
    if !ok || size<1024 || size>65536 || count<1 do return bad_list(errors,s.path)

    wide:=across(count)
    v.ground={base=s.space.world,size=f32(size),from={from,from},count={count,count},apart=areas,areas=make([]^Area,wide*wide)}
    largest:=0
    if areas {
        if !read_areas(v,&text) do return bad_list(errors,s.path)
        largest=max(3*most.bytes,things_temp(most.ground,most.rim,most.count))
    } else {
        for &a,k in v.ground.areas {
            a=new(Area,heap())
            a.first={k%wide,k/wide}*AREA
            append(&v.live,a)
        }
        filled,with_ground:=0,0
        for line in strings.split_lines_iterator(&text) {
            if len(strings.trim_space(line))==0 do continue
            cell,one,ground,fine:=read_line(line)
            if !fine do return bad_list(errors,s.path)
            e,_:=entry_of(v,{i32(cell.x),i32(cell.y)})
            if e==nil || e.bytes!=0 do return bad_list(errors,s.path)
            name:=fmt.tprintf("maps/%s/%d_%d.bsp",s.path,cell.x,cell.y)
            file,there:=files.open(fs,name)
            if !there do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its cell %d_%d is missing.",s.path,cell.x,cell.y))
            packed:=0
            if file.pak!=nil { one.pak,one.entry,packed=file.pak,file.entry,file.entry.packed }
            else { one.loose=fmt.aprintf("%s/%s",files.which(fs,name),name,allocator=heap()) }
            files.close(&file)
            e^=one
            if ground {
                with_ground+=1
                total+=e.count
                most.ground=max(most.ground,1)
                largest=max(largest,things_temp(e.ground,e.rim,e.count))
            }
            filled+=1
            // Unpacking may take twice the size while it grows.
            largest=max(largest,packed+2*e.bytes)
        }
        if with_ground>0 && with_ground!=filled do return bad_list(errors,s.path)
    }
    // shortcut: things can't go along when the centre moves, teach the physics to shift when such a world needs them.
    if most.ground>0 && v.step>0 do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: a world whose centre moves can't have things.",s.path))
    if most.ground>0 {
        v.things.world=new(things.World)
        low,high:=cells.Cell{i32(from),i32(from)},cells.Cell{i32(from+count-1),i32(from+count-1)}
        floor:=s.space.world.models[0].bounds[0].z-1024
        if err:=things.init(v.things.world,{size=f32(size),low=low,high=high,floor=floor,room=min(total,10000)+128,lists=lists});err!=.None {
            return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: things, %v.",s.path,err))
        }
        s.space.things=&v.things
        if game!=nil do start_look(&v.look,game,v.things.world.def.lists) or_return
    }
    start_copies(v,s.space.world,game,errors,s.path) or_return
    if gpu!=nil {
        v.paint.game,v.paint.gpu=game,gpu
        start_paint(&v.paint,s.space.world) or_return
        if !areas do load_far(s,fs,errors) or_return
    }
    def:=cells.Def{size=f32(size),must=NEEDED,active=ACTIVE,load=LOADED,free=KEPT,ahead=AHEAD,budget=MEMORY,temp=largest+64<<10+(maker!=nil ? maker.temp : 0),no_loader=no_loader}
    err:=cells.init(&v.grid,def,{v,measure,load,finish,free_cell})
    if err==.None && areas do err=start_areas(v,fs,s.path,no_loader)
    if err!=.None do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: cells, %v.",s.path,err))
    s.space.cells=&v.ground
    return .None
}

stop_cells :: proc(s:^Session) {
    v:=s.valley
    if v==nil do return
    if v.room==nil do cells.destroy(&v.grid)
    cells.destroy(&v.wide)
    stop_paint(v)
    delete(v.look.places)
    delete(v.look.groups)
    let_go(&v.things) // after the cells, which lent it their ground
    if v.room!=nil do free_room(v.room)
    for a in v.live do drop_area(a)
    delete(v.live)
    delete(v.ground.areas)
    for l in v.lines do delete(l.path)
    delete(v.lines)
    free(v)
    s.valley,s.space.cells,s.space.things=nil,nil,nil
}

// Once for each picture, before tick, also while a menu is open.
move_cells :: proc(s:^Session,errors:^core.Errors,share:=SHARE)->core.Kind {
    _=centre_on(s,s.player.pos)
    return follow_cells(s,errors,s.player.pos,s.player.velocity,share)
}

// The same around any place, for a game with a player of its own.
follow_cells :: proc(s:^Session,errors:^core.Errors,at,speed:move.Vec,share:=SHARE)->core.Kind {
    v:=s.valley
    if v==nil do return .None
    if v.room!=nil && !v.broken do return .None
    if v.room!=nil do return core.raise_error(errors,.Drop,"No memory for the room objects.")
    err:cells.Error
    failed:string
    if v.wide.impl!=nil do failed,err=update_areas(v,at,speed,share)
    else do v.report,err=cells.update(&v.grid,cells.from_world(middle_of(v),at,v.ground.size),speed,share)
    if failed!="" do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: %s.",s.path,failed))
    if err!=.None do return core.raise_error(errors,.Drop,fmt.tprintf("Cells: %v.",err))
    for c in v.report.changes {
        e,_:=entry_of(v,c.cell)
        if (c.now==.Active || c.now==.Slow) && e!=nil && e.bytes>0 && v.things.world!=nil {
            things.set_active(v.things.world,c.cell,c.now==.Active)
        }
        if c.now!=.Failed do continue
        return core.raise_error(errors,.Drop,fmt.tprintf("Cannot load %.28s: its cell %d_%d: %s.",s.path,c.cell.x,c.cell.y,e.why))
    }
    if v.broken do return core.raise_error(errors,.Drop,fmt.tprintf("Cannot go on with %.28s: no memory for its things.",s.path))
    paint(v,at)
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
