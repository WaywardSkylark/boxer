// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:strings"
import "../core"
import c "../console"
import "../vm"
import "../files"

Handle :: struct {
    path: string,
    stream:^files.Append_Stream,
    log_console:^c.Console,
    data: [dynamic]byte,
    pos,guard: int, // the mark of a config file ends at guard
    mode: i32,
    used: bool,
}

log_failure :: proc(h:^Handle) {
    if h.log_console==nil do return
    c.say(h.log_console,"Stopped logging to %s: write failed.\n",h.path)
    h.log_console=nil
}

close_file :: proc(h: ^Handle) {
    if h.stream!=nil && !files.close_append(h.stream) do log_failure(h)
    delete(h.path)
    delete(h.data)
    h^ = {}
}

file_service :: proc(s: ^Server,g: ^Game,m: ^vm.Module,a: [16]i32) -> (answer: i32, failure: core.Kind) {
    return vm_files(s.fs,value(s,"fs_game"),g.handles[:],m,a,&s.console)
}

// Shared by qagame, cgame and UI. Each VM owns its handle table.
vm_files :: proc(fs:^files.System,mod:string,handles:[]Handle,m:^vm.Module,a:[16]i32,log_console:^c.Console=nil) -> (answer:i32,failure:core.Kind) {
    errors:=&m.runtime.engine.errors
    if fs == nil do return 0,core.raise_error(errors,.Drop,"game files unavailable")
    op,x,y,z := a[0],a[1],a[2],a[3]
    if op == 38 {
        dir := guest_string(m,x) or_return
        ext := guest_string(m,y) or_return
        if z==0 do return 0,core.raise_error(errors,.Drop,"null file list")
        dst := vm.span(m,z,int(a[4])) or_return
        return i32(files.file_list(fs,dir,ext,dst)),.None
    }
    if op == 10 {
        name := guest_string(m,x) or_return
        dst := pointer(m,y,i32,true) or_return
        if dst != nil do dst^ = 0
        if z < 0 || z > 3 do return 0,core.raise_error(errors,.Drop,"bad file mode")
        index := 1
        for index < len(handles) && handles[index].used do index += 1
        if index == len(handles) do return -1,.None
        h := &handles[index]
        if z != 0 {
            if dst == nil || fs.home == "" || !files.mutable(name) do return -1,.None
            game := mod
            if game == "" do game = "baseq3"
            if !files.safe_path(game) || len(game)+1+len(name) >= 256 do return -1,.None
            h.path = strings.concatenate({game,"/",name})
        }
        script := z!=0 && files.suffix(name,".cfg")
        if script {
            if z==1 {
                append(&h.data,files.MODULE_MARK)
            } else {
                ok: bool
                h.data,ok = files.marked_script(fs,h.path)
                if !ok { close_file(h); return -1,.None }
            }
            h.guard = len(files.MODULE_MARK)
        } else if z>=2 {
            h.stream=files.open_append(fs,h.path)
            if h.stream==nil { close_file(h); return -1,.None }
            h.log_console=log_console
            h.used,h.mode=true,z
            dst^=i32(index)
            return 0,.None
        }
        if z != 1 && !script {
            f,ok := files.open(fs,name)
            if ok {
                defer files.close(&f)
                if dst == nil do return i32(f.size),.None
                data,err := files.read(fs,&f)
                if err != .None { close_file(h); return 0,err }
                h.data = data
            } else if z == 0 { return -1,.None }
        }
        if z != 0 {
            err := files.write_home(fs,h.path,h.data[:])
            if err != .None { close_file(h); return 0,err }
            h.pos = len(h.data)
        }
        h.used,h.mode = true,min(z,1)
        dst^ = i32(index)
        return z == 0 ? i32(len(h.data)) : 0,.None
    }
    id := int(op == 11 || op == 12 ? z : x)
    buffer: []byte
    if op == 11 || op == 12 {
        if x==0 && y!=0 do return 0,core.raise_error(errors,.Drop,"null file buffer")
        buffer = vm.span(m,x,int(y)) or_return
    }
    if id == 0 do return 0,.None
    if id < 0 || id >= len(handles) || !handles[id].used do return 0,core.raise_error(errors,.Drop,"bad game file handle")
    h := &handles[id]
    switch op {
    case 11:
        if h.mode != 0 do return 0,core.raise_error(errors,.Drop,"file not open for reading")
        h.pos += copy(buffer,h.data[h.pos:])
    case 12:
        // A failed log is nonfatal. Keep its handle until the game closes
        // it so later writes cannot refer to a different file.
        if h.stream!=nil {
            if !files.append_bytes(h.stream,buffer,h.mode==3) {
                log_failure(h)
                return -1,.None
            }
            return 0,.None
        }
        src := buffer
        if h.mode == 0 || len(src) > (64<<20)-h.pos do return 0,core.raise_error(errors,.Drop,"invalid file write")
        if h.pos+len(src) > len(h.data) do resize(&h.data,h.pos+len(src))
        h.pos += copy(h.data[h.pos:],src)
        return 0,files.write_home(fs,h.path,h.data[:])
    case 13: close_file(h)
    case 45:
        if h.stream!=nil do return -1,.None
        pos := int(y)
        switch z {
        case 0: pos += h.pos
        case 1: pos += len(h.data)
        case 2: pos += h.guard
        case: return -1,.None
        }
        if pos < h.guard || pos > len(h.data) do return -1,.None
        h.pos = pos
    }
    return 0,.None
}

entity_record :: proc(s: ^Server,g: ^Game,m: ^vm.Module,addr: i32,limit: int) -> (ent: ^Shared, failure: core.Kind) {
    if addr == 0 || g.stride == 0 do return nil,bad(s,"missing entity")
    ent = pointer(m,addr,Shared) or_return
    offset := int(uintptr(ent)-uintptr(raw_data(g.entities)))
    if offset < 0 || offset%g.stride != 0 || offset/g.stride >= limit do return nil,bad(s,"invalid entity")
    return ent,.None
}

world_service :: proc(s: ^Server,g: ^Game,m: ^vm.Module,a: [16]i32) -> (answer: i32, failure: core.Kind) {
    w := &g.world
    op,x,y,z := a[0],a[1],a[2],a[3]
    switch op {
    case 23,28,30,31:
        // SV_SvEntityForGentity uses s.number for the server link, but
        // updates the supplied record. A reserved slot can lie past the
        // active count. Never extend the active slice to reach it.
        limit := op == 30 || op == 31 ? len(g.links) : g.count
        ent := entity_record(s,g,m,x,limit) or_return
        n := int(ent.state.number)
        if n < 0 || n >= len(g.links) do return 0,bad(s,"invalid entity number")
        if op == 23 {
            name := guest_string(m,y) or_return
            return 0,set_model(s,g,ent,name)
        } else if op == 28 {
            areas := g.links[n].areas
            if w.adjust_portal != nil && areas[1] >= 0 {
                return 0,w.adjust_portal(w.data,int(areas[0]),int(areas[1]),y != 0,&s.engine.errors)
            }
        } else if op == 30 { link_entity(g,ent) }
        else {
            unlink_sector(g,&g.links[n])
            ent.linked = 0
        }
    case 24,43:
        dst := pointer(m,x,Trace) or_return
        start := pointer(m,y,Vec) or_return
        mins := pointer(m,z,Vec,true) or_return
        maxs := pointer(m,a[4],Vec,true) or_return
        end := pointer(m,a[5],Vec) or_return
        lo,hi: Vec
        if mins != nil do lo = mins^
        if maxs != nil do hi = maxs^
        dst^ = trace(s,g,start^,end^,{lo,hi},a[6],a[7],op == 43) or_return
    case 25:
        v := pointer(m,x,Vec) or_return
        return point_contents(s,g,v^,y)
    case 26,27:
        u := pointer(m,x,Vec) or_return
        v := pointer(m,y,Vec) or_return
        ok := in_pvs(s,w,u^,v^,op == 27) or_return
        return i32(ok),.None
    case 29:
        ok := connected(s,w,x,y) or_return
        return i32(ok),.None
    case 32:
        mins := pointer(m,x,Vec) or_return
        maxs := pointer(m,y,Vec) or_return
        if z%4 != 0 || a[4] < 0 do return 0,bad(s,"bad entity list")
        dst := vm.span(m,z,4*int(a[4])) or_return
        out := (cast([^]i32)raw_data(dst))[:int(a[4])]
        return i32(area_entities(g,mins^,maxs^,out)),.None
    case 33,44:
        mins := pointer(m,x,Vec) or_return
        maxs := pointer(m,y,Vec) or_return
        ent := entity_record(s,g,m,z,g.count) or_return
        if w.transformed_trace == nil do return 0,.None
        model := clip_model(s,w,ent) or_return
        hit := w.transformed_trace(w.data,{},{},{mins^,maxs^},model,-1,ent.origin,ent.angles,op == 44)
        return hit.startsolid,.None
    }
    return 0,.None
}
