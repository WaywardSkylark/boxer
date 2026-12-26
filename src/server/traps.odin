// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:strings"
import "core:time"
import "core:mem"
import "core:c/libc"
import "core:math"
import "../vm"
import "../core"
import "../files"
import c "../console"
import p "../protocol"

guest_string :: proc(m: ^vm.Module,address: i32) -> (string,core.Kind) {
    if address != 0 {
        data := m.memory[int(address)&m.mask:]
        if i := strings.index_byte(string(data),0); i >= 0 do return string(data[:i]),.None
    }
    return "",core.raise_error(&m.runtime.engine.errors,.Drop,"invalid guest string")
}

pointer :: proc(m: ^vm.Module,address: i32,$T: typeid, optional := false) -> (answer: ^T, failure: core.Kind) {
    if optional && address == 0 do return nil,.None
    if address == 0 || int(address)%align_of(T) != 0 {
        return nil,core.raise_error(&m.runtime.engine.errors,.Drop,"invalid guest pointer")
    }
    data := vm.span(m,address,size_of(T)) or_return
    return cast(^T)raw_data(data),.None
}

put_text :: proc(m: ^vm.Module,address,size: i32,text: string,pad := false) -> core.Kind {
    if size <= 0 || address == 0 do return core.raise_error(&m.runtime.engine.errors,.Drop,"bad guest text range")
    data := vm.span(m,address,int(size)) or_return
    n := copy(data[:len(data)-1],text)
    // Q_strncpyz pads the entire destination. A later QVM stack frame can
    // reuse these bytes as the incoming direction for BotMoveToGoal.
    if pad do mem.zero(&data[n],len(data)-n)
    else do data[n] = 0
    return .None
}

game_trap :: proc(m: ^vm.Module,a: [16]i32) -> i32 {
    s := cast(^Server)m.user
    if s.engine.errors.pending != .None do return 0
    result,err := service(s,m,a)
    if err != .None do return 0
    return result
}

service :: proc(s: ^Server,m: ^vm.Module,a: [16]i32) -> (answer: i32, failure: core.Kind) {
    g := cast(^Game)s.game
    con := &s.console
    untrusted := con.untrusted
    defer con.untrusted = untrusted
    con.untrusted = true
    op,x,y,z := a[0],a[1],a[2],a[3]
    n := int(x)
    switch op {
    case 0,1:
        text := guest_string(m,x) or_return
        if op == 1 do return 0,bad(s,text)
        output(s,text)
    case 2:
        if s.milliseconds!=nil do return s.milliseconds(),.None
        return i32(time.tick_since(s.started)/time.Millisecond),.None
    case 3:
        dst := pointer(m,x,c.VM_Var,true) or_return
        name := guest_string(m,y) or_return
        initial := guest_string(m,z) or_return
        return 0,c.vm_register(con,dst,name,initial,u32(a[4]))
    case 4:
        dst := pointer(m,x,c.VM_Var) or_return
        return 0,c.vm_update(con,dst)
    case 5:
        name := guest_string(m,x) or_return
        text := guest_string(m,y) or_return
        _,err := c.set(con,name,text,.Restricted)
        return 0,err
    case 6,7:
        name := guest_string(m,x) or_return
        if op == 6 do return i32(number(s,name)),.None
        return 0,put_text(m,y,z,value(s,name))
    case 8: return i32(len(s.args)),.None
    case 9:
        return 0,put_text(m,y,z,n >= 0 && n < len(s.args) ? s.args[n] : "")
    case 10,11,12,13,38,45: return file_service(s,g,m,a)
    case 14:
        text := guest_string(m,y) or_return
        switch x {
        case 0: return 0,c.execute_line(con,text)
        case 1: c.insert(con,text)
        case 2: c.add(con,text)
        case: return 0,bad(s,"bad command mode")
        }
    case 15:
        if x == 0 || a[4] == 0 || x%4 != 0 || a[4]%4 != 0 || y < 0 || y > 1024 ||
           z < size_of(Shared) || z%4 != 0 || a[5] < size_of(p.Player) || a[5]%4 != 0 {
            return 0,bad(s,"invalid shared game layout")
        }
        ents := vm.span(m,x,int(y)*int(z)) or_return
        clients := vm.span(m,a[4],len(s.clients)*int(a[5])) or_return
        g.entities,g.players,g.count,g.stride,g.player_stride = ents,clients,int(y),int(z),int(a[5])
    case 16,17:
        text := guest_string(m,y) or_return
        if op == 17 do return 0,command(s,n,text)
        if n >= 0 && n < len(s.clients) do return 0,drop(s,&s.clients[n],text)
    case 18,19:
        if n < 0 || n >= len(s.level.config) do return 0,bad(s,"bad configstring index")
        if op == 19 do return 0,put_text(m,y,z,s.level.config[n],pad=true)
        // SV_SetConfigstring treats a null value as a request to clear the slot.
        if y == 0 do return 0,set_config(s,n,"")
        text := guest_string(m,y) or_return
        return 0,set_config(s,n,text)
    case 20,21,36:
        if n < 0 || n >= len(s.clients) do return 0,bad(s,"invalid game client index")
        cl := &s.clients[n]
        if op == 20 do return 0,put_text(m,y,z,cl.userinfo)
        if op == 21 {
            text := guest_string(m,y) or_return
            if !userinfo(s,cl,text,false) do return 0,bad(s,"bad game userinfo")
        } else {
            cmd := pointer(m,y,p.Command) or_return
            cmd^ = cl.last
        }
    case 22:
        info := c.info(con,c.SERVERINFO)
        defer delete(info)
        return 0,put_text(m,x,y,info)
    case 23..=33,43,44: return world_service(s,g,m,a)
    case 34: return allocate_bot(s,g),.None
    case 35: free_bot(s,n)
    case 40: return 0,.None
    case 200..=599: return bot_service(s,m,a)
    case 37:
        text,ok := token(&g.tokens)
        return i32(ok),put_text(m,x,y,text)
    case 39:
        if y < 0 do return 0,bad(s,"bad polygon")
        _,err := vm.span(m,z,int(y)*size_of(Vec))
        return 0,err
    case 41,42,100..=102: return vm_builtin(m,a)
    case 103..=111: return math_service(m,a)
    case: return 0,bad(s,"unknown game trap")
    }
    return 0,.None
}

math_service :: proc(m: ^vm.Module,a: [16]i32) -> (answer: i32, failure: core.Kind) {
    x := f64(transmute(f32)a[1])
    v: f64
    switch a[0] {
    case 103: v = math.sin(x)
    case 104: v = math.cos(x)
    case 105: v = math.atan2(x,f64(transmute(f32)a[2]))
    case 106: v = math.sqrt(x)
    case 107:
        left := pointer(m,a[1],[3]Vec) or_return
        right := pointer(m,a[2],[3]Vec) or_return
        dst := pointer(m,a[3],[3]Vec) or_return
        out: [3]Vec
        for i in 0..<3 {
            for j in 0..<3 {
                for k in 0..<3 do out[i][j] += left[i][k]*right[k][j]
            }
        }
        dst^ = out
    case 108:
        angles := pointer(m,a[1],Vec) or_return
        f := pointer(m,a[2],Vec,true) or_return
        r := pointer(m,a[3],Vec,true) or_return
        u := pointer(m,a[4],Vec,true) or_return
        rad := angles^ * f32(math.PI/180)
        sp,cp := math.sin(rad[0]),math.cos(rad[0])
        sy,cy := math.sin(rad[1]),math.cos(rad[1])
        sr,cr := math.sin(rad[2]),math.cos(rad[2])
        if f != nil do f^ = {cp*cy,cp*sy,-sp}
        if r != nil do r^ = {-sr*sp*cy+cr*sy,-sr*sp*sy-cr*cy,-sr*cp}
        if u != nil do u^ = {cr*sp*cy+sr*sy,cr*sp*sy-sr*cy,cr*cp}
    case 109:
        dst := pointer(m,a[1],Vec) or_return
        src := pointer(m,a[2],Vec) or_return
        axis := 0
        for i in 1..<3 { if abs(src[i]) < abs(src[axis]) do axis = i }
        d := src[0]*src[0]+src[1]*src[1]+src[2]*src[2]
        if d == 0 do return 0,.None
        out := src^ * (-src[axis]/d)
        out[axis] += 1
        dst^ = out/math.sqrt(out[0]*out[0]+out[1]*out[1]+out[2]*out[2])
    case 110: v = math.floor(x)
    case 111: v = math.ceil(x)
    }
    return transmute(i32)f32(v),.None
}

// Real time, vector snapping and memory operations shared by the VMs.
vm_builtin :: proc(m:^vm.Module,a:[16]i32) -> (answer:i32,failure:core.Kind) {
    op,x,y,z:=a[0],a[1],a[2],a[3]
    switch op {
    case 41:
        now := libc.time(nil)
        if x != 0 {
            dst := pointer(m,x,[9]i32) or_return
            t := libc.localtime(&now)
            if t == nil do return 0,.None
            dst^ = {i32(t.tm_sec),i32(t.tm_min),i32(t.tm_hour),i32(t.tm_mday),i32(t.tm_mon),
                    i32(t.tm_year),i32(t.tm_wday),i32(t.tm_yday),i32(t.tm_isdst)}
        }
        return i32(now),.None
    case 42:
        v := pointer(m,x,Vec) or_return
        for &f in v^ {
            lo := math.floor(f)
            if f-lo == 0.5 { f = lo+f32(i32(lo)&1) }
            else { f = math.round(f) }
        }
    case 100..=102:
        dst := vm.span(m,x,int(z)) or_return
        if op == 100 { for &b in dst do b = byte(y) }
        else if op == 101 {
            src := vm.span(m,y,int(z)) or_return
            copy(dst,src)
        } else {
            src := m.memory[int(y)&m.mask:]
            ncopy := min(len(dst),len(src))
            if end := strings.index_byte(string(src[:ncopy]),0); end >= 0 { ncopy = end }
            else if ncopy < len(dst) { return 0,core.raise_error(&m.runtime.engine.errors,.Drop,"bad strncpy source") }
            copy(dst,src[:ncopy])
            for &b in dst[ncopy:] do b = 0
            return x,.None
        }
    }
    return 0,.None
}
