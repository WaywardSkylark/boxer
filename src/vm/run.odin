// SPDX-License-Identifier: GPL-2.0-or-later
package vm

import "../core"
import "base:intrinsics"

// Test-only observation at a BREAK boundary, including stale words which
// a future PUSH can reveal. Each test runner thread owns its snapshot.
when ODIN_TEST {
    @(thread_local)
    snapshot: struct { slots: [256]i32, top: int }
    // Instructions the interpreter started, to prove translated code ran.
    @(thread_local)
    steps: int
}

// Private return records are independent of the guest-writable stack.
@(private)
Frame :: struct {
    pc, ret: i32, // where to continue, and the guest word which must match
    sp: int,
    base: uintptr, // operand slot below the callee's first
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
compare :: #force_inline proc(op: Op, a,b: i32) -> bool {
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
call :: proc(m: ^Module, args: [13]i32, budget := 10_000_000_000) -> (i32, core.Kind) {
    rt := m.runtime
    e := &rt.engine.errors
    if e.pending != .None do return 0, e.pending
    entry := m.stack - 8 - 4*len(args)
    if rt.depth >= 32 || entry <= m.stack_bottom {
        return 0, core.raise_error(e, .Drop, "VM reentry overflow")
    }

    first := rt.used
    if first >= len(rt.frames) do return 0, core.raise_error(e, .Drop, "VM return stack full")
    rt.used += 1
    previous, saved := rt.current, m.stack
    rt.current = m
    rt.depth += 1
    m.active += 1
    defer {
        rt.current, m.stack = previous, saved
        rt.depth -= 1
        m.active -= 1
        rt.used = first
    }

    mem := m.memory
    // The loader backs every masked start with at least four contiguous bytes.
    image := raw_data(mem)
    mask := m.mask
    code := raw_data(m.code)
    count := len(m.code)
    store(mem, entry, -1)
    store(mem, entry+4, 0)
    for v,i in args do store(mem, entry+8+4*i, v)
    slots: [256]i32
    // The push guard and each decoded operand count keep all indices in slots.
    stack := raw_data(slots[:])
    rt.frames[first] = {-1, -1, entry, uintptr(stack)}
    sp, pc, top := entry, 0, 0
    frame_sp, base := entry, 0
    remaining := budget
    // The dispatcher already debits the instruction budget in both modes.
    defer {
        if m.developer!=nil && m.developer^!=0 && u32(args[0])<len(m.profile) {
            m.profile[args[0]]+=u64(budget-remaining)
        }
    }
    records:=raw_data(rt.frames[:])
    regs:=Registers{image=image,last=&stack[255],first=&records[first+1],limit=&records[len(rt.frames)]}
    for remaining > 0 {
        // Only compiler-designated block boundaries have offsets. An
        // indirect guest jump into the middle runs normally until the next.
        when supported {
            if m.native.entry!=nil && uint(pc)<uint(count) && !interpreted(code[pc].op) {
                if off:=abs(m.native.offsets[pc]); off!=0 {
                    regs.target=rawptr(uintptr(rawptr(m.native.entry))+uintptr(off))
                    regs.top,regs.base,regs.sp,regs.remaining=&stack[top],&stack[base],sp,remaining
                    regs.frame_sp,regs.frame=frame_sp,&records[rt.used]
                    pc=int(m.native.entry(&regs))
                    top=int(uintptr(regs.top)-uintptr(stack))/4
                    base=int(uintptr(regs.base)-uintptr(stack))/4
                    sp,frame_sp,remaining=regs.sp,regs.frame_sp,regs.remaining
                    rt.used=int(uintptr(regs.frame)-uintptr(records))/size_of(Frame)
                    if remaining==0 do break
                }
            }
        }
        remaining -= 1
        if uint(pc) >= uint(count) do return 0, core.raise_error(e, .Drop, "VM pc out of range")
        when ODIN_TEST do steps += 1
        // The pc guard above covers the fetch, including fall-through.
        ins := code[pc]
        pc += 1
        // Constants usually supply the very next operation (calls, branches,
        // offsets). Push normally, then dispatch its consumer in this iteration.
        if ins.op == .CONST && remaining>0 && pc<count {
            if top == len(slots)-1 do return 0, core.raise_error(e, .Drop, "VM operand overflow")
            top += 1
            stack[top] = ins.arg
            remaining -= 1
            ins = code[pc]
            pc += 1
        }
        if top-base < int(ins.need) do return 0, core.raise_error(e, .Drop, "VM operand underflow")
        arg := int(ins.arg)
        b := stack[top]
        switch ins.op {
        case .UNDEF: return 0, core.raise_error(e, .Drop, "undefined VM opcode")
        case .IGNORE:
        case .BREAK:
            when ODIN_TEST {
                snapshot.slots=slots
                snapshot.top=top
            }
            m.breaks += 1
        case .ENTER:
            if sp != frame_sp || sp-arg <= m.stack_bottom {
                return 0, core.raise_error(e, .Drop, "VM stack overflow or invalid entry")
            }
            sp -= arg
        case .LEAVE:
            if sp+arg != frame_sp || top != base+1 {
                return 0, core.raise_error(e, .Drop, "invalid VM return frame")
            }
            sp = frame_sp
            ret := word(mem,sp)
            if rt.used == first+1 {
                if ret != -1 do return 0, core.raise_error(e, .Drop, "bad vmMain return")
                return b, .None
            }
            pc = int(rt.frames[rt.used-1].pc)
            if ret != rt.frames[rt.used-1].ret {
                return 0, core.raise_error(e, .Drop, "bad VM return address")
            }
            rt.used -= 1
            parent := rt.frames[rt.used-1]
            frame_sp, base = parent.sp, int(parent.base-uintptr(stack))/4
        case .CALL:
            store(mem, sp, ins.arg)
            if b < 0 {
                if m.host == nil || sp+68 > len(mem) {
                    return 0, core.raise_error(e, .Drop, "invalid VM syscall")
                }
                store(mem,sp+4,-1-b)
                params: [16]i32
                // The syscall span check above covers all sixteen words.
                for &v,i in params do v = i32(intrinsics.unaligned_load(cast(^i32le)&image[sp+4+i*4]))
                m.stack = sp-4
                result := m.host(m,params)
                if e.pending != .None do return 0, e.pending
                if word(mem,sp) != ins.arg {
                    return 0, core.raise_error(e, .Drop, "bad VM syscall return")
                }
                stack[top] = result
            } else {
                if int(b) >= len(m.code) || m.code[b].op != .ENTER {
                    return 0, core.raise_error(e, .Drop, "bad VM call target")
                }
                if rt.used >= len(rt.frames) do return 0, core.raise_error(e, .Drop, "VM return stack full")
                top -= 1
                frame_sp, base = sp, top
                rt.frames[rt.used] = {i32(pc),ins.arg,sp,uintptr(&stack[top])}
                rt.used += 1
                pc = int(b)
            }
        case .PUSH, .CONST, .LOCAL:
            if top == len(slots)-1 do return 0, core.raise_error(e, .Drop, "VM operand overflow")
            top += 1
            if ins.op == .CONST do stack[top] = ins.arg
            if ins.op == .LOCAL {
                v := i32(sp)+ins.arg
                // Near the budget or stack limit take the regular path so errors
                // still occur at the same guest instruction.
                extra := int(ins.extra)
                if extra!=0 && remaining>=extra && top<len(slots)-1 {
                    v = i32(intrinsics.unaligned_load(cast(^i32le)&image[int(v)&mask]))
                    if extra>=3 {
                        offset := code[pc+1].arg
                        stack[top+1] = offset // PUSH can expose the popped operand.
                        v += offset
                        if extra==4 do v = i32(intrinsics.unaligned_load(cast(^i32le)&image[int(v)&mask]))
                    }
                    pc += extra
                    remaining -= extra
                }
                stack[top] = v
            }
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
        // Mask the starting byte only. A multibyte access may use the loader's spill bytes.
        case .LOAD1: stack[top] = i32(image[int(b)&mask])
        case .LOAD2: stack[top] = i32(intrinsics.unaligned_load(cast(^u16le)&image[int(b)&mask]))
        case .LOAD4: stack[top] = i32(intrinsics.unaligned_load(cast(^i32le)&image[int(b)&mask]))
        // The same mask and spill space cover stores at the end of the image.
        case .STORE1:
            image[int(stack[top-1])&mask] = byte(b)
            top -= 2
        case .STORE2:
            intrinsics.unaligned_store(cast(^u16le)&image[int(stack[top-1])&mask], u16le(b))
            top -= 2
        case .STORE4:
            intrinsics.unaligned_store(cast(^i32le)&image[int(stack[top-1])&mask], i32le(b))
            top -= 2
        case .ARG:
            // C masks the outgoing argument address even if it crosses the frame.
            addr := &image[(sp+arg)&mask]
            intrinsics.unaligned_store(cast(^i32le)addr, i32le(b))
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
        case .ADD:  top -= 1; stack[top] += b
        case .SUB:  top -= 1; stack[top] -= b
        case .MULI, .MULU: top -= 1; stack[top] *= b
        case .DIVI, .MODI, .DIVU, .MODU:
            top -= 1
            a := stack[top]
            if b == 0 || ((ins.op == .DIVI || ins.op == .MODI) && a == -2147483648 && b == -1) {
                return 0, core.raise_error(e, .Drop, "invalid VM division")
            }
            if ins.op == .DIVI do stack[top] = a/b
            if ins.op == .MODI do stack[top] = a%b
            if ins.op == .DIVU do stack[top] = i32(u32(a)/u32(b))
            if ins.op == .MODU do stack[top] = i32(u32(a)%u32(b))
        case .BAND: top -= 1; stack[top] &= b
        case .BOR:  top -= 1; stack[top] |= b
        case .BXOR: top -= 1; stack[top] ~= b
        case .LSH:  top -= 1; stack[top] <<= (u32(b)&31)
        case .RSHI: top -= 1; stack[top] >>= (u32(b)&31)
        case .RSHU: top -= 1; stack[top] = i32(u32(stack[top]) >> (u32(b)&31))
        case .ADDF, .SUBF, .DIVF, .MULF:
            top -= 1
            x,y := transmute(f32)stack[top], transmute(f32)b
            #partial switch ins.op {
            case .ADDF: stack[top] = transmute(i32)(x+y)
            case .SUBF: stack[top] = transmute(i32)(x-y)
            case .DIVF: stack[top] = transmute(i32)(x/y)
            case .MULF: stack[top] = transmute(i32)(x*y)
            }
        }
    }
    return 0, core.raise_error(e, .Drop, "VM instruction budget exhausted")
}
