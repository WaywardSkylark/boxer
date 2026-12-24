// SPDX-License-Identifier: GPL-2.0-or-later
package vm

import "../core"

// Private return records are independent of the guest-writable stack.
@(private)
Frame :: struct {
    pc, sp, base: int,
}

@(private)
operands :: proc(op: Op) -> u8 {
    #partial switch op {
    case .IGNORE, .BREAK, .ENTER, .CONST, .LOCAL, .PUSH: return 0
    case .LEAVE, .CALL, .POP, .JUMP, .LOAD1, .LOAD2, .LOAD4, .ARG,
         .SEX8, .SEX16, .NEGI, .BCOM, .NEGF, .CVIF, .CVFI: return 1
    }
    return 2
}

@(private)
compare :: proc(op: Op, a,b: i32) -> bool {
    x,y := transmute(f32)a, transmute(f32)b
    #partial switch op {
    case .EQ: return a == b
    case .NE: return a != b
    case .LTI: return a < b
    case .LEI: return a <= b
    case .GTI: return a > b
    case .GEI: return a >= b
    case .LTU: return u32(a) < u32(b)
    case .LEU: return u32(a) <= u32(b)
    case .GTU: return u32(a) > u32(b)
    case .GEU: return u32(a) >= u32(b)
    case .EQF: return x == y
    case .NEF: return x != y
    case .LTF: return x < y
    case .LEF: return x <= y
    case .GTF: return x > y
    case .GEF: return x >= y
    }
    return false
}

// Enter vmMain. A host can call back into this module or another on the same
// runtime. Only the outer engine frame handles the latched error.
call :: proc(m: ^Module, args: [13]i32, budget := 100_000_000) -> (i32, core.Kind) {
    rt := m.runtime
    e := &rt.engine.errors
    if e.pending != .None do return 0, e.pending
    entry := m.stack - 8 - 4*len(args)
    if rt.depth >= 32 || entry <= m.stack_bottom {
        return 0, core.raise_error(e, .Drop, "VM reentry overflow")
    }

    h := &rt.engine.hunk
    before := [2]int{h.ends[0].temp, h.ends[1].temp}
    scratch, err := core.reserve(rt.engine, STACK_SIZE/8*size_of(Frame), true)
    if err != .None do return 0, err
    side := 1-h.perm
    frames := (cast([^]Frame)raw_data(scratch))[:STACK_SIZE/8]
    previous, saved := rt.current, m.stack
    rt.current = m
    rt.depth += 1
    m.active += 1
    defer {
        rt.current, m.stack = previous, saved
        rt.depth -= 1
        m.active -= 1
        h.ends[side].temp = before[side]
    }

    mem := m.memory
    store(mem, entry, -1)
    store(mem, entry+4, 0)
    for v,i in args do store(mem, entry+8+4*i, v)
    stack: [256]i32
    sp, pc, top, depth := entry, 0, 0, 0
    frames[0] = {-1,entry,0}
    remaining := budget
    for remaining > 0 {
        remaining -= 1
        if pc < 0 || pc >= len(m.code) do return 0, core.raise_error(e, .Drop, "VM pc out of range")
        ins := m.code[pc]
        pc += 1
        frame := frames[depth]
        if top-frame.base < int(ins.need) do return 0, core.raise_error(e, .Drop, "VM operand underflow")
        arg := int(ins.arg)
        b := stack[top]
        switch ins.op {
        case .UNDEF: return 0, core.raise_error(e, .Drop, "undefined VM opcode")
        case .IGNORE:
        case .BREAK: m.breaks += 1
        case .ENTER:
            if sp != frame.sp || sp-arg <= m.stack_bottom {
                return 0, core.raise_error(e, .Drop, "VM stack overflow or invalid entry")
            }
            sp -= arg
        case .LEAVE:
            if sp+arg != frame.sp || top != frame.base+1 {
                return 0, core.raise_error(e, .Drop, "invalid VM return frame")
            }
            sp = frame.sp
            ret := word(mem,sp)
            if depth == 0 {
                if ret != -1 do return 0, core.raise_error(e, .Drop, "bad vmMain return")
                return b, .None
            }
            if ret != m.code[frame.pc-1].next_word {
                return 0, core.raise_error(e, .Drop, "bad VM return address")
            }
            pc = frame.pc
            depth -= 1
        case .CALL:
            store(mem, sp, ins.next_word)
            if b < 0 {
                if m.host == nil || sp+68 > len(mem) {
                    return 0, core.raise_error(e, .Drop, "invalid VM syscall")
                }
                store(mem,sp+4,-1-b)
                params: [16]i32
                for &v,i in params do v = word(mem,sp+4+i*4)
                m.stack = sp-4
                result := m.host(m,params)
                if e.pending != .None do return 0, e.pending
                if word(mem,sp) != ins.next_word {
                    return 0, core.raise_error(e, .Drop, "bad VM syscall return")
                }
                stack[top] = result
            } else {
                if int(b) >= len(m.code) || m.code[b].op != .ENTER || depth+1 >= len(frames) {
                    return 0, core.raise_error(e, .Drop, "bad VM call target")
                }
                top -= 1
                depth += 1
                frames[depth] = {pc,sp,top}
                pc = int(b)
            }
        case .PUSH, .CONST, .LOCAL:
            if top == len(stack)-1 do return 0, core.raise_error(e, .Drop, "VM operand overflow")
            top += 1
            if ins.op == .CONST do stack[top] = ins.arg
            if ins.op == .LOCAL do stack[top] = i32(sp)+ins.arg
        case .POP: top -= 1
        case .JUMP:
            if b < 0 || int(b) >= len(m.code) || m.code[b].op == .ENTER {
                return 0, core.raise_error(e, .Drop, "bad VM jump target")
            }
            top -= 1
            pc = int(b)
        case .EQ, .NE, .LTI, .LEI, .GTI, .GEI, .LTU, .LEU, .GTU, .GEU,
             .EQF, .NEF, .LTF, .LEF, .GTF, .GEF:
            if compare(ins.op, stack[top-1], b) do pc = arg
            top -= 2
        case .LOAD1, .LOAD2, .LOAD4:
            n := 1 << uint(ins.op-Op.LOAD1)
            i := int(b)
            if i < 0 || i > len(mem)-n do return 0, core.raise_error(e, .Drop, "VM read out of range")
            if n == 4 { stack[top] = word(mem,i) }
            else if n == 2 { stack[top] = i32(mem[i]) | i32(mem[i+1])<<8 }
            else { stack[top] = i32(mem[i]) }
        case .STORE1, .STORE2, .STORE4:
            n := 1 << uint(ins.op-Op.STORE1)
            i := int(stack[top-1])
            if i < 0 || i > len(mem)-n do return 0, core.raise_error(e, .Drop, "VM write out of range")
            if n == 4 { store(mem,i,b) }
            else {
                mem[i] = byte(b)
                if n == 2 do mem[i+1] = byte(b>>8)
            }
            top -= 2
        case .ARG:
            if sp+arg+4 > frame.sp do return 0, core.raise_error(e, .Drop, "VM argument outside frame")
            store(mem,sp+arg,b)
            top -= 1
        case .BLOCK_COPY:
            dst,src := int(stack[top-1]),int(b)
            if dst < 0 || src < 0 || max(dst,src)+arg > m.mask {
                return 0, core.raise_error(e, .Drop, "VM block copy out of range")
            }
            copy(mem[dst:dst+arg],mem[src:src+arg])
            top -= 2
        case .SEX8: stack[top] = i32(i8(b))
        case .SEX16: stack[top] = i32(i16(b))
        case .NEGI: stack[top] = -b
        case .BCOM: stack[top] = ~b
        case .NEGF: stack[top] = transmute(i32)(-transmute(f32)b)
        case .CVIF: stack[top] = transmute(i32)f32(b)
        case .CVFI:
            f := transmute(f32)b
            // The x86-64 reference converts to long before narrowing to int.
            stack[top] = f >= -f32(1<<63) && f < f32(1<<63) ? i32(i64(f)) : 0
        case .ADD, .SUB, .DIVI, .DIVU, .MODI, .MODU, .MULI, .MULU, .BAND, .BOR, .BXOR,
             .LSH, .RSHI, .RSHU, .ADDF, .SUBF, .DIVF, .MULF:
            top -= 1
            a := stack[top]
            x,y := transmute(f32)a, transmute(f32)b
            #partial switch ins.op {
            case .ADD: stack[top] = a+b
            case .SUB: stack[top] = a-b
            case .MULI, .MULU: stack[top] = a*b
            case .DIVI, .MODI, .DIVU, .MODU:
                if b == 0 || ((ins.op == .DIVI || ins.op == .MODI) && a == -2147483648 && b == -1) {
                    return 0, core.raise_error(e, .Drop, "invalid VM division")
                }
                if ins.op == .DIVI do stack[top] = a/b
                if ins.op == .MODI do stack[top] = a%b
                if ins.op == .DIVU do stack[top] = i32(u32(a)/u32(b))
                if ins.op == .MODU do stack[top] = i32(u32(a)%u32(b))
            case .BAND: stack[top] = a & b
            case .BOR: stack[top] = a | b
            case .BXOR: stack[top] = a ~ b
            case .LSH: stack[top] = a << (u32(b)&31)
            case .RSHI: stack[top] = a >> (u32(b)&31)
            case .RSHU: stack[top] = i32(u32(a) >> (u32(b)&31))
            case .ADDF: stack[top] = transmute(i32)(x+y)
            case .SUBF: stack[top] = transmute(i32)(x-y)
            case .DIVF: stack[top] = transmute(i32)(x/y)
            case .MULF: stack[top] = transmute(i32)(x*y)
            }
        }
    }
    return 0, core.raise_error(e, .Drop, "VM instruction budget exhausted")
}
