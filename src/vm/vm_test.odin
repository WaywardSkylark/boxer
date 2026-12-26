// SPDX-License-Identifier: GPL-2.0-or-later
package vm

import "core:testing"
import "../core"

@(private)
Fixture :: struct {
    bytes: [2048]byte,
    count, length: int,
}

@(private)
emit :: proc(f: ^Fixture, op: Op, arg: i32 = 0) {
    i := 36+f.length
    f.bytes[i] = byte(op)
    f.count += 1
    f.length += 1
    if op == .ARG {
        f.bytes[i+1] = byte(arg)
        f.length += 1
    } else if (op >= .EQ && op <= .GEF) || op == .ENTER || op == .LEAVE ||
              op == .LOCAL || op == .CONST || op == .BLOCK_COPY {
        store(f.bytes[:],i+1,arg)
        f.length += 4
    }
}

@(private)
image :: proc(f: ^Fixture) -> []byte {
    data := 36+f.length
    b := f.bytes[:data+12]
    fields := [9]i32{MAGIC_V2,i32(f.count),36,i32(f.length),i32(data),4,4,MIN_STACK,4}
    for v,i in fields do store(b,4*i,v)
    store(b,data,0x12345678)
    store(b,data+4,0x61626364)
    store(b,data+8,1)
    return b
}

@(test)
file_bounds :: proc(t: ^testing.T) {
    check_file_bounds(t,false)
    when supported do check_file_bounds(t,true)
}

@(private)
check_file_bounds :: proc(t:^testing.T,native:bool) {
    e: core.Engine
    testing.expect(t, core.start(&e,1<<20) == .None)
    defer core.destroy(&e)
    rt := Runtime{engine=&e}
    m: Module
    f: Fixture
    emit(&f,.ENTER,16)
    emit(&f,.CONST,0)
    emit(&f,.LOAD4)
    emit(&f,.LEAVE,16)
    b := image(&f)
    for n in 0..<len(b) {
        e.errors = {}
        testing.expect(t, load(&rt,&m,b[:n],nil) == .Drop)
    }
    for i in 0..<9 {
        e.errors = {}
        b = image(&f)
        store(b,i*4,-1)
        testing.expect(t, load(&rt,&m,b,nil) == .Drop)
    }
    for offset in ([?]int{4,8,12,16,20,24,28,32}) {
        e.errors = {}
        b = image(&f)
        store(b,offset,0x7fffffff)
        testing.expect(t, load(&rt,&m,b,nil) == .Drop)
    }
    b = image(&f)
    store(b,len(b)-4,i32(f.count))
    e.errors = {}
    testing.expect(t, load(&rt,&m,b,nil) == .Drop)
    b = image(&f)
    store(b,12,i32(f.length-1))
    e.errors = {}
    testing.expect(t, load(&rt,&m,b,nil) == .Drop)
    for op in ([?]byte{0,255}) {
        b = image(&f)
        b[41] = op
        e.errors = {}
        testing.expect(t, load(&rt,&m,b,nil) == .Drop)
    }
    b[41] = byte(Op.CONST)
    testing.expect(t, e.hunk.ends[0].permanent == 0 && e.hunk.ends[1].permanent == 0)
    e.errors = {}
    testing.expect(t, load(&rt,&m,image(&f),nil) == .None)
    if native do testing.expect(t,compile(&m))
    defer release(&m)
    f = {}
    v,err := call(&m,{})
    testing.expect(t, err == .None && v == 0x12345678 && word(m.memory,4) == 0x61626364)
    testing.expect(t, m.mask == 131071 && m.memory[8] == 0 && m.targets[0] == 1)
    wrapped,ok := span(&m,-131072,4)
    testing.expect(t,ok == .None && word(wrapped,0) == 0x12345678)
    _,err = span(&m,-1,2)
    testing.expect(t, err == .Drop)
}

@(test)
bad_instructions :: proc(t: ^testing.T) {
    check_bad_instructions(t,false)
    when supported do check_bad_instructions(t,true)
}

@(private)
check_bad_instructions :: proc(t:^testing.T,native:bool) {
    e: core.Engine
    testing.expect(t, core.start(&e,1<<20) == .None)
    defer core.destroy(&e)
    rt := Runtime{engine=&e}
    for k in 0..<21 {
        e.errors = {}
        core.clear_hunk(&e.hunk)
        m: Module
        f: Fixture
        emit(&f,.ENTER,16)
        switch k {
        case 0: emit(&f,.POP)
        case 1: for _ in 0..<256 do emit(&f,.PUSH)
        case 2: emit(&f,.CONST,999); emit(&f,.JUMP)
        case 3: emit(&f,.CONST,-1); emit(&f,.JUMP)
        case 4: emit(&f,.CONST,999); emit(&f,.CALL)
        case 5: emit(&f,.CONST,1); emit(&f,.CALL)
        case 6: emit(&f,.CONST,0); emit(&f,.CONST,0); emit(&f,.EQ,6)
        case 7: emit(&f,.CONST,-1); emit(&f,.CONST,4); emit(&f,.BLOCK_COPY,1)
        case 8: emit(&f,.CONST,0); emit(&f,.CONST,-1); emit(&f,.BLOCK_COPY,1)
        case 9: emit(&f,.CONST,131071); emit(&f,.CONST,4); emit(&f,.BLOCK_COPY,1)
        case 10: emit(&f,.CONST,0); emit(&f,.CONST,0); emit(&f,.DIVU)
        case 11: emit(&f,.CONST,0); emit(&f,.CONST,131070); emit(&f,.BLOCK_COPY,4)
        case 12: emit(&f,.CONST,1); emit(&f,.CONST,0); emit(&f,.MODU)
        case 13: emit(&f,.CONST,1); emit(&f,.CONST,0); emit(&f,.DIVI)
        case 14: emit(&f,.CONST,-2147483648); emit(&f,.CONST,-1); emit(&f,.MODI)
        case 15: emit(&f,.CONST,1); emit(&f,.JUMP)
        case 16: emit(&f,.LOCAL,16); emit(&f,.CONST,7); emit(&f,.STORE4)
        case 17: emit(&f,.PUSH); emit(&f,.LEAVE,20)
        case 18: emit(&f,.CONST,0); emit(&f,.CALL)
        case 19: emit(&f,.CONST,-1); emit(&f,.CALL)
        case 20: emit(&f,.CONST,0); emit(&f,.CONST,0); emit(&f,.EQ,-1)
        }
        emit(&f,.CONST,1)
        emit(&f,.LEAVE,16)
        err := load(&rt,&m,image(&f),nil)
        if k == 6 || k == 20 {
            testing.expect(t,err == .Drop)
            continue
        }
        testing.expect(t,err == .None)
        if err != .None do continue
        if native do testing.expect(t,compile(&m))
        defer release(&m)
        _,err = call(&m,{},10000)
        testing.expect(t,err == .Drop && !e.errors.recursive)
        testing.expect(t,m.active == 0 && rt.current == nil && m.stack == len(m.memory))
        for bank in e.hunk.ends do testing.expect(t, bank.temp == bank.permanent)
    }
}

@(private)
Probe :: struct {
    calls: int,
    fail: bool,
    nested: ^Module,
    restored: bool,
}

@(private)
callback :: proc(m: ^Module, args: [16]i32) -> i32 {
    p := cast(^Probe)m.user
    p.calls += 1
    if p.calls == 1 {
        saved := m.stack
        v,err := call(p.nested,{})
        p.restored = m.runtime.current == m && saved == m.stack
        if err != .None do return 0
        return v+1
    }
    if p.fail {
        core.raise_error(&m.runtime.engine.errors,.Drop,"nested syscall")
        return 0
    }
    return args[0]+args[1]
}

@(test)
reentrant_syscalls :: proc(t: ^testing.T) {
    check_reentrant_syscalls(t,false)
    when supported do check_reentrant_syscalls(t,true)
}

@(private)
check_reentrant_syscalls :: proc(t:^testing.T,native:bool) {
    e: core.Engine
    testing.expect(t,core.start(&e,2<<20) == .None)
    defer core.destroy(&e)
    rt := Runtime{engine=&e}
    f: Fixture
    emit(&f,.ENTER,16)
    emit(&f,.CONST,40)
    emit(&f,.ARG,8)
    emit(&f,.CONST,-2)
    emit(&f,.CALL)
    emit(&f,.BREAK)
    emit(&f,.LEAVE,16)
    for k in 0..<4 {
        core.clear_hunk(&e.hunk)
        e.errors = {}
        m,n: Module
        p := Probe{fail=k%2==1,nested=k<2 ? &m : &n}
        testing.expect(t,load(&rt,&m,image(&f),callback,&p) == .None)
        if native do testing.expect(t,compile(&m))
        defer release(&m)
        testing.expect(t,load(&rt,&n,image(&f),callback,&p) == .None)
        if native do testing.expect(t,compile(&n))
        defer release(&n)
        v,err := call(&m,{})
        testing.expect(t,p.calls == 2 && p.restored && rt.current == nil && rt.depth == 0 && rt.used == 0)
        testing.expect(t,m.stack == len(m.memory) && n.stack == len(n.memory))
        for bank in e.hunk.ends do testing.expect(t, bank.temp == bank.permanent)
        if p.fail {
            testing.expect(t,err == .Drop && v == 0 && !e.errors.recursive)
            testing.expect(t,m.breaks+n.breaks == 0)
            _,err = call(&m,{})
            testing.expect(t,err == .Drop && p.calls == 2)
        } else {
            testing.expect(t,err == .None && v == 42 && m.breaks+n.breaks == 2)
        }
    }
}

@(test)
masked_access :: proc(t: ^testing.T) {
    check_masked_access(t,false)
    when supported do check_masked_access(t,true)
}

@(private)
check_masked_access :: proc(t:^testing.T,native:bool) {
    e: core.Engine
    testing.expect(t,core.start(&e,1<<20) == .None)
    defer core.destroy(&e)
    rt := Runtime{engine=&e}
    m: Module
    f: Fixture
    emit(&f,.ENTER,16)
    emit(&f,.CONST,-1)
    emit(&f,.LOAD4)
    emit(&f,.ARG,80) // Program stack is 76 bytes below the end.
    emit(&f,.CONST,131071)
    emit(&f,.CONST,0x12345678)
    emit(&f,.STORE4)
    emit(&f,.CONST,-1)
    emit(&f,.LOAD4)
    emit(&f,.LEAVE,16)
    testing.expect(t,load(&rt,&m,image(&f),nil) == .None)
    if native do testing.expect(t,compile(&m))
    defer release(&m)
    v,err := call(&m,{})
    testing.expect(t,err == .None && v == 0x12345678)
    testing.expect(t,word(m.memory,4) == 0 && word(m.memory,0) == 0x12345678)
    testing.expect(t,m.memory[m.mask] == 0x78)
}

@(private)
File_Probe :: struct {
    permanent: [2][]byte,
    records: [2]int,
}

@(private)
file_callback :: proc(m: ^Module, args: [16]i32) -> i32 {
    rt := m.runtime
    e := rt.engine
    p := cast(^File_Probe)m.user
    index := rt.depth-1
    p.records[index] = rt.used
    file,err := core.reserve(e,256<<10,true)
    if err != .None do return 0
    for &b in file do b = 0xff
    // Freeing the last file clears temporary storage before permanent allocation.
    for &bank in e.hunk.ends do bank.temp = bank.permanent
    owned,status := core.reserve(e,256<<10)
    if status != .None do return 0
    for &b in owned do b = byte(index+1)
    p.permanent[index] = owned
    if index == 0 {
        v,kind := call(m,{})
        if kind != .None do return 0
        return v+1
    }
    return 41
}

@(test)
return_stack_lifetime :: proc(t: ^testing.T) {
    check_return_stack_lifetime(t,false)
    when supported do check_return_stack_lifetime(t,true)
}

@(private)
check_return_stack_lifetime :: proc(t:^testing.T,native:bool) {
    e: core.Engine
    testing.expect(t,core.start(&e,2<<20) == .None)
    defer core.destroy(&e)
    rt := Runtime{engine=&e}
    m: Module
    p: File_Probe
    f: Fixture
    emit(&f,.ENTER,16)
    emit(&f,.CONST,4)
    emit(&f,.CALL)
    emit(&f,.LEAVE,16)
    emit(&f,.ENTER,16)
    emit(&f,.CONST,-1)
    emit(&f,.CALL)
    emit(&f,.LEAVE,16)
    testing.expect(t,load(&rt,&m,image(&f),file_callback,&p) == .None)
    if native do testing.expect(t,compile(&m))
    defer release(&m)
    v,err := call(&m,{})
    testing.expect(t,err == .None && v == 42 && rt.used == 0 && rt.depth == 0)
    testing.expect(t,p.records[0] == 2 && p.records[1] == 4)
    for bank in e.hunk.ends do testing.expect(t,bank.temp == bank.permanent)
    later,status := core.reserve(&e,256<<10,true)
    testing.expect(t,status == .None)
    for &b in later do b = 0xaa
    for owned,i in p.permanent {
        testing.expect(t,len(owned) == 256<<10)
        intact := true
        for b in owned {
            if b != byte(i+1) { intact = false; break }
        }
        testing.expect(t,intact)
    }
    for used in ([?]int{len(rt.frames)-1,len(rt.frames)}) {
        rt.used = used
        e.errors = {}
        _,err = call(&m,{})
        testing.expect(t,err == .Drop && rt.used == used && rt.depth == 0 && rt.current == nil)
    }
}

@(test)
local_address_sequences :: proc(t: ^testing.T) {
    check_local_address_sequences(t,false)
    when supported do check_local_address_sequences(t,true)
}

@(private)
check_local_address_sequences :: proc(t:^testing.T,native:bool) {
    e: core.Engine
    testing.expect(t,core.start(&e,1<<20)==.None)
    defer core.destroy(&e)
    rt := Runtime{engine=&e}
    for jump in ([]bool{false,true}) {
        core.clear_hunk(&e.hunk)
        e.errors = {}
        f: Fixture
        m: Module
        emit(&f,.ENTER,16)
        if jump {
            emit(&f,.CONST,0)
            emit(&f,.CONST,6)
            emit(&f,.JUMP) // Enter at CONST inside the address calculation.
        }
        emit(&f,.LOCAL,24) // First argument, a guest pointer.
        emit(&f,.LOAD4)
        emit(&f,.CONST,4)
        emit(&f,.ADD)
        emit(&f,.LOAD4)
        emit(&f,.PUSH) // Expose the offset left by ADD.
        emit(&f,.ADD)
        emit(&f,.LEAVE,16)
        if !testing.expect(t,load(&rt,&m,image(&f),nil)==.None) do return
        if native do testing.expect(t,compile(&m))
        defer release(&m)
        budget := jump ? f.count-2 : f.count
        v,err := call(&m,{},budget)
        testing.expect(t,err==.None && v==0x61626368)
        for limit in 1..<budget {
            e.errors = {}
            _,err = call(&m,{},limit)
            testing.expect(t,err==.Drop && !e.errors.recursive)
        }
    }
}

@(test)
entry_profile :: proc(t:^testing.T) {
    for native in ([2]bool{false,true}) {
        if native && !supported do continue
        e:core.Engine
        testing.expect(t,core.start(&e,1<<20)==.None)
        defer core.destroy(&e)
        rt:=Runtime{engine=&e}
        m:Module
        f:Fixture
        emit(&f,.ENTER,16)
        emit(&f,.CONST,42)
        emit(&f,.LEAVE,16)
        testing.expect(t,load(&rt,&m,image(&f),nil)==.None)
        if native do testing.expect(t,compile(&m))
        defer release(&m)
        enabled:i32
        m.developer=&enabled
        for i in 0..<2 {
            enabled=i32(i)
            result,err:=call(&m,{0=2})
            testing.expect(t,result==42 && err==.None && m.profile[2]==u64(i*3))
        }
    }
}
