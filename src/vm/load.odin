// SPDX-License-Identifier: GPL-2.0-or-later
package vm

import "../core"

MAGIC :: 0x12721444
MAGIC_V2 :: 0x12721445
// Quake III reserves 128 KB. Mods such as Excessive Plus use more than the
// 64 KB their own data segment sets aside.
STACK_SIZE :: 0x20000
MIN_STACK :: 0x10000

Op :: enum u8 {
    UNDEF, IGNORE, BREAK, ENTER, LEAVE, CALL, PUSH, POP, CONST, LOCAL, JUMP,
    EQ, NE, LTI, LEI, GTI, GEI, LTU, LEU, GTU, GEU,
    EQF, NEF, LTF, LEF, GTF, GEF,
    LOAD1, LOAD2, LOAD4, STORE1, STORE2, STORE4, ARG, BLOCK_COPY,
    SEX8, SEX16, NEGI, ADD, SUB, DIVI, DIVU, MODI, MODU, MULI, MULU,
    BAND, BOR, BXOR, BCOM, LSH, RSHI, RSHU, NEGF, ADDF, SUBF, DIVF, MULF, CVIF, CVFI,
}

Instruction :: struct {
    op: Op,
    need: u8,
    extra: u8,
    // CALL has no immediate. Keep its guest return word offset here.
    arg: i32,
}

Runtime :: struct {
    engine: ^core.Engine,
    current: ^Module,
    depth, used: int,
    // One stack for all modules and nested invocations, owned with the runtime.
    frames: [MIN_STACK/8]Frame,
}

Host :: #type proc(m: ^Module, args: [16]i32) -> i32

Module :: struct {
    developer:^i32,
    profile:[64]u64,
    runtime: ^Runtime,
    host: Host,
    user: rawptr,
    code: []Instruction,
    memory: []byte,
    mask, stack, stack_bottom: int,
    targets: []i32,
    breaks: int,
    active: int,
    native: Native,
}

@(private)
word :: proc(b: []byte, i: int) -> i32 {
    return i32(b[i]) | i32(b[i+1])<<8 | i32(b[i+2])<<16 | i32(b[i+3])<<24
}

@(private)
store :: proc(b: []byte, i: int, v: i32) {
    b[i], b[i+1], b[i+2], b[i+3] = byte(v), byte(v>>8), byte(v>>16), byte(v>>24)
}

@(private)
decode :: proc(src: []byte, count: int, dst: []Instruction) -> bool {
    pc := 0
    words: i32
    for i in 0..<count {
        if pc >= len(src) || src[pc] == 0 || src[pc] > u8(Op.CVFI) do return false
        op := Op(src[pc])
        if i == 0 && op != .ENTER do return false
        pc += 1
        words += 1
        arg: i32
        branch := op >= .EQ && op <= .GEF
        if op == .ARG {
            if pc == len(src) do return false
            arg = i32(src[pc])
            pc += 1
            words += 1
        } else if branch || op == .CONST || op == .LOCAL || op == .BLOCK_COPY ||
                  op == .ENTER || op == .LEAVE {
            if len(src)-pc < 4 do return false
            arg = word(src, pc)
            pc += 4
            words += 1
            if branch && (arg < 0 || int(arg) >= count) do return false
            if (op == .ENTER || op == .LEAVE) &&
               (arg < 8 || arg >= STACK_SIZE || arg%4 != 0) { return false }
            if op == .BLOCK_COPY && arg < 0 do return false
        }
        if dst != nil do dst[i] = {op, operands(op), 0, op==.CALL ? words : arg}
    }
    if len(src)-pc > 3 do return false
    for b in src[pc:] {
        if b != 0 do return false
    }
    return true
}

// All resulting slices belong to the permanent hunk. No file bytes are retained.
// Validate before the single reservation so malformed input consumes no hunk space.
load :: proc(rt: ^Runtime, m: ^Module, file: []byte, host: Host, user: rawptr = nil) -> core.Kind {
    e := &rt.engine.errors
    if e.pending != .None do return e.pending
    if m.active != 0 do return core.raise_error(e, .Drop, "cannot replace an active VM")
    if len(file) < 32 do return core.raise_error(e, .Drop, "short VM header")
    magic := word(file, 0)
    header := magic == MAGIC_V2 ? 36 : 32
    if (magic != MAGIC && magic != MAGIC_V2) || len(file) < header {
        return core.raise_error(e, .Drop, "bad VM header")
    }
    count := int(word(file,4))
    co, cl := int(word(file,8)), int(word(file,12))
    data, dl := int(word(file,16)), int(word(file,20))
    lit, bss := int(word(file,24)), int(word(file,28))
    jt := header == 36 ? int(word(file,32)) : 0
    if co < header || count <= 0 || cl < count || co+cl > data || dl < 0 ||
       dl%4 != 0 || lit < 0 || bss < 0 || jt < 0 || jt%4 != 0 ||
       data+dl+lit+jt > len(file) || dl+lit+bss > 1<<30 {
        return core.raise_error(e, .Drop, "bad VM segment sizes")
    }
    size := 1
    for size < dl+lit+bss do size *= 2
    if size-MIN_STACK < dl+lit {
        return core.raise_error(e, .Drop, "VM stack overlaps initialized data")
    }
    src := file[co:co+cl]
    if !decode(src, count, nil) do return core.raise_error(e, .Drop, "invalid VM code")
    table := file[data+dl+lit:][:jt]
    for i := 0; i < jt; i += 4 {
        target := int(word(table,i))
        if target < 0 || target >= count do return core.raise_error(e, .Drop, "invalid VM jump target")
    }
    code_bytes := count*size_of(Instruction)
    buf := core.reserve(rt.engine, code_bytes+jt+size+4) or_return
    code := (cast([^]Instruction)raw_data(buf))[:count]
    targets := (cast([^]i32)raw_data(buf[code_bytes:]))[:jt/4]
    for &target,i in targets do target = word(table,i*4)
    decode(src, count, code)
    // Mark straight-line address calculations without removing any instruction.
    // A branch into the middle still starts at the original guest opcode.
    for &ins,i in code {
        if i+1>=count do break
        if ins.op==.LOCAL && code[i+1].op==.LOAD4 {
            ins.extra = 1
            if i+3<count && code[i+2].op==.CONST && code[i+3].op==.ADD {
                ins.extra = 3
                if i+4<count && code[i+4].op==.LOAD4 do ins.extra = 4
            }
        }
    }
    // Keep the four zeroed spill bytes outside the service-visible image.
    memory := buf[code_bytes+jt:][:size]
    copy(memory, file[data:data+dl+lit])
    release(m)
    m^ = Module{runtime=rt, host=host, user=user, code=code, memory=memory,
                mask=size-1, stack=size, stack_bottom=max(size-STACK_SIZE,dl+lit), targets=targets}
    return .None
}

// Translate a guest range for host services. Each service handles optional nulls.
span :: proc(m: ^Module, offset: i32, length: int) -> ([]byte, core.Kind) {
    e := &m.runtime.engine.errors
    if e.pending != .None do return nil, e.pending
    start := int(offset) & m.mask
    if length < 0 || length > len(m.memory)-start {
        return nil, core.raise_error(e, .Drop, "VM address out of range")
    }
    return m.memory[start:start+length], .None
}
