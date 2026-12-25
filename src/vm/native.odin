// SPDX-License-Identifier: GPL-2.0-or-later
package vm

// A block can only be entered through a compiler-created offset. Guest
// addresses (including indirect jumps) are looked up in the offsets and never
// become code pointers. Offsets of function entries are stored negated, so
// one table tells valid call targets from valid jump targets.
Native :: struct {
    pages: []byte,
    offsets: []i32,
    entry: proc "c" (s:^Registers) -> i32,
}

Registers :: struct {
    target, top, base, last, image: rawptr,
    remaining, sp, frame_sp: int,
    frame, first, limit: rawptr, // next free return record and its bounds
    saved: [4]rawptr, // the host's RBX, RBP, RSI and RDI
}

supported :: ODIN_ARCH==.amd64 && (ODIN_OS==.Linux || ODIN_OS==.Windows)

// Displacements in the native entry, guards and exit below.
when supported {
    #assert(offset_of(Registers,target)==0 && offset_of(Registers,top)==8)
    #assert(offset_of(Registers,base)==16 && offset_of(Registers,last)==24)
    #assert(offset_of(Registers,image)==32 && offset_of(Registers,remaining)==40)
    #assert(offset_of(Registers,sp)==48 && offset_of(Registers,frame_sp)==56)
    #assert(offset_of(Registers,frame)==64 && offset_of(Registers,first)==72)
    #assert(offset_of(Registers,limit)==80 && offset_of(Registers,saved)==88)
    #assert(size_of(Frame)==24)
    #assert(offset_of(Frame,pc)==0 && offset_of(Frame,ret)==4)
    #assert(offset_of(Frame,sp)==8 && offset_of(Frame,base)==16)
}

release :: proc(m:^Module) {
    when supported {
        if m.active==0 && m.native.pages!=nil {
            free_pages(m.native.pages)
            m.native={}
        }
    }
}

compile :: proc(m:^Module) -> bool {
    when supported {
        if m.active!=0 || len(m.code)==0 || len(m.code)>1<<20 do return false
        release(m)
        // The first pass computes exact offsets, including forward branches.
        // Keep offsets and text together so one protection change seals both.
        n:=len(m.code)
        table:=((n+1)*4+15)&~15 // the last entry stays zero
        tmp:=allocate_pages(table)
        if tmp==nil do return false
        defer free_pages(tmp)
        offsets:=(cast([^]i32)raw_data(tmp))[:n]
        for ins in m.code {
            if ins.op>=.EQ && ins.op<=.GEF do offsets[ins.arg]=-1
        }
        for i in 1..<n {
            if m.code[i].op!=.JUMP do continue
            if target:=constant(m,i); target>=0 do offsets[target]=-1
        }
        a:=Assembler{offsets=offsets,table=table}
        translate(&a,m)
        size:=a.pos
        pages:=allocate_pages(table+size)
        if pages==nil do return false
        copy(pages[:table],tmp)
        a.text=pages[table:]
        a.pos=0
        translate(&a,m)
        if a.pos!=size || !seal_pages(pages) {
            free_pages(pages)
            return false
        }
        m.native.pages=pages
        m.native.offsets=(cast([^]i32)raw_data(pages))[:n+1]
        m.native.entry=cast(proc "c" (^Registers)->i32)rawptr(raw_data(a.text))
        return true
    } else {
        return false
    }
}

Assembler :: struct {
    offsets: []i32,
    text: []byte,
    pos, exit, table: int,
}

put :: #force_inline proc(a:^Assembler, bytes:..byte) {
    if a.text!=nil {
        for b,i in bytes do a.text[a.pos+i]=b
    }
    a.pos+=len(bytes)
}

imm :: #force_inline proc(a:^Assembler,x:i32) {
    if a.text!=nil do store(a.text,a.pos,x)
    a.pos+=4
}

branch :: proc(a:^Assembler,condition:byte,target:int) {
    put(a,0x0f,condition)
    imm(a,i32(target-a.pos-4))
}

// Instructions which form a block of their own.
barrier :: proc(op:Op) -> bool {
    #partial switch op {
    case .UNDEF,.ENTER,.LEAVE,.CALL,.JUMP,.BREAK,.BLOCK_COPY,.DIVI,.DIVU,.MODI,.MODU:
        return true
    }
    return false
}

// These always return to the interpreter.
interpreted :: proc(op:Op) -> bool {
    return op==.UNDEF || op==.BREAK || op==.BLOCK_COPY
}

// The valid target pushed right before a call or jump, or -1.
constant :: proc(m:^Module,pc:int) -> int {
    if pc==0 || m.code[pc-1].op!=.CONST do return -1
    target:=int(m.code[pc-1].arg)
    if target<0 || target>=len(m.code) do return -1
    return (m.code[target].op==.ENTER)==(m.code[pc].op==.CALL) ? target : -1
}

leave_if :: proc(a:^Assembler,condition:byte) {branch(a,condition,a.exit)}

// Load the address of the offsets or the text into RCX or RDX.
address :: proc(a:^Assembler,reg:byte,offsets:bool) {
    put(a,0x48,0x8d,reg)
    imm(a,i32(-a.pos-4-(offsets ? a.table : 0)))
}
RCX :: 0x0d
RDX :: 0x15

charge :: proc(a:^Assembler) {
    put(a,0x49,0x83,0xf9,1) // one instruction of the budget
    leave_if(a,0x8c)
    put(a,0x49,0x83,0xe9,1)
}

// Every check comes before the first change. If one fails, the interpreter
// executes the same instruction from the same state and reports the fault.
// A known target was pushed by the block which runs into this instruction.
control :: proc(a:^Assembler,m:^Module,pc:int,known:=false) {
    ins:=m.code[pc]
    #partial switch ins.op {
    case .ENTER:
        put(a,0x48,0x89,0xe9, 0x49,0x3b,0x4a,56) // rcx = sp, equal to frame_sp
        leave_if(a,0x85)
        put(a,0x48,0x81,0xe9); imm(a,ins.arg)
        put(a,0x48,0x81,0xf9); imm(a,i32(m.stack_bottom))
        leave_if(a,0x8e)
        charge(a)
        put(a,0x48,0x89,0xcd)
    case .LEAVE:
        put(a,0x48,0x89,0xe9, 0x48,0x81,0xc1); imm(a,ins.arg)
        put(a,0x49,0x3b,0x4a,56) // rcx = sp+arg, equal to frame_sp
        leave_if(a,0x85)
        put(a,0x49,0x8d,0x53,0xfc, 0x49,0x3b,0x52,16) // one result above base
        leave_if(a,0x85)
        put(a,0x49,0x8b,0x52,64, 0x49,0x3b,0x52,72) // rdx = record, not the first
        leave_if(a,0x84)
        put(a,0x41,0x8b,0x0c,0x08, 0x3b,0x4a,0xec) // guest return word
        leave_if(a,0x85)
        charge(a)
        put(a,0x49,0x8b,0x6a,56) // sp = frame_sp
        put(a,0x48,0x8b,0x4a,0xd8, 0x49,0x89,0x4a,56) // the caller's frame_sp
        put(a,0x48,0x8b,0x4a,0xe0, 0x49,0x89,0x4a,16) // and base
        put(a,0x8b,0x42,0xe8) // eax = return pc, also right if we stop here
        put(a,0x48,0x83,0xea,24, 0x49,0x89,0x52,64)
        address(a,RCX,true)
        put(a,0x48,0x63,0x14,0x81, 0x85,0xd2)
        leave_if(a,0x8e)
        address(a,RCX,false)
        put(a,0x48,0x01,0xca, 0xff,0xe2)
    case .CALL,.JUMP:
        target:=constant(m,pc)
        if !known {
            put(a,0x4d,0x3b,0x5a,16) // an operand above base
            leave_if(a,0x86)
        }
        if ins.op==.CALL {
            put(a,0x49,0x8b,0x52,64, 0x49,0x3b,0x52,80) // room for a record
            leave_if(a,0x83)
        }
        if target>=0 {
            // An indirect jump can arrive here with another operand.
            if !known {
                put(a,0x41,0x81,0x3b); imm(a,i32(target))
                leave_if(a,0x85)
            }
            charge(a)
        } else {
            put(a,0x41,0x8b,0x0b, 0x81,0xf9); imm(a,i32(len(m.code)))
            leave_if(a,0x83) // unsigned, so host calls leave too
            address(a,RDX,true)
            put(a,0x83,0x3c,0x8a,0)
            leave_if(a,ins.op==.CALL ? 0x8d : 0x8e)
            charge(a)
            put(a,0x8b,0x04,0x8a)
        }
        put(a,0x49,0x83,0xeb,4)
        if ins.op==.CALL {
            if target<0 do put(a,0xf7,0xd8, 0x49,0x8b,0x52,64) // neg eax, rdx = record
            put(a,0x48,0x89,0xe9, 0x41,0xc7,0x04,0x08); imm(a,ins.arg)
            put(a,0x49,0x89,0x4a,56, 0x4d,0x89,0x5a,16) // frame_sp = sp, base = top
            put(a,0xc7,0x02); imm(a,i32(pc+1))
            put(a,0xc7,0x42,4); imm(a,ins.arg)
            put(a,0x48,0x89,0x4a,8, 0x4c,0x89,0x5a,16)
            put(a,0x48,0x83,0xc2,24, 0x49,0x89,0x52,64)
        }
        if target>=0 {
            put(a,0xe9); imm(a,i32(int(abs(a.offsets[target]))-a.pos-4))
        } else {
            address(a,RCX,false)
            put(a,0x48,0x01,0xc8, 0xff,0xe0)
        }
    case .DIVI,.DIVU,.MODI,.MODU:
        signed:=ins.op==.DIVI || ins.op==.MODI
        put(a,0x49,0x8d,0x4b,0xf8, 0x49,0x3b,0x4a,16)
        leave_if(a,0x82)
        put(a,0x41,0x8b,0x0b, 0x85,0xc9)
        leave_if(a,0x84)
        if signed {
            put(a,0x83,0xf9,0xff) // leaves the overflow case to the interpreter
            leave_if(a,0x84)
        }
        charge(a)
        put(a,0x41,0x8b,0x43,0xfc)
        if signed {put(a,0x99, 0xf7,0xf9)} else {put(a,0x31,0xd2, 0xf7,0xf1)}
        put(a,0x49,0x83,0xeb,4)
        put(a,0x41,0x89,ins.op==.DIVI || ins.op==.DIVU ? 0x03 : 0x13)
    }
}

// R10 holds Registers, R11 the top operand address, R8 the image, R9 the
// budget and RBP the guest sp. RAX is the pc to resume at while a guard can
// still fail. RCX is scratch, the others hold operands. The registers which
// the host expects back are kept in Registers, so there is no native stack use.
translate :: proc(a:^Assembler,m:^Module) {
    put(a,0xf3,0x0f,0x1e,0xfa) // endbr64
    when ODIN_OS==.Windows {
        put(a,0x49,0x89,0xca) // r10 = rcx
    } else {
        put(a,0x49,0x89,0xfa) // r10 = rdi
    }
    put(a,0x4d,0x8b,0x5a,8, 0x4d,0x8b,0x42,32, 0x4d,0x8b,0x4a,40)
    put(a,0x49,0x89,0x5a,88, 0x49,0x89,0x6a,96, 0x49,0x89,0x72,104, 0x49,0x89,0x7a,112)
    put(a,0x49,0x8b,0x6a,48)
    put(a,0x41,0xff,0x22) // jmp [r10]
    a.exit=a.pos
    put(a,0x4d,0x89,0x5a,8, 0x4d,0x89,0x4a,40, 0x49,0x89,0x6a,48)
    put(a,0x49,0x8b,0x5a,88, 0x49,0x8b,0x6a,96, 0x49,0x8b,0x72,104, 0x49,0x8b,0x7a,112, 0xc3)

    for pc:=0; pc<len(m.code); {
        a.offsets[pc]=m.code[pc].op==.ENTER ? -i32(a.pos) : i32(a.pos)
        put(a,0xf3,0x0f,0x1e,0xfa)
        put(a,0xb8); imm(a,i32(pc)) // resume here if any guard fails
        if barrier(m.code[pc].op) {
            if interpreted(m.code[pc].op) {
                put(a,0xe9); imm(a,i32(a.exit-a.pos-4))
            } else do control(a,m,pc)
            pc+=1
            continue
        }
        // The entire straight-line path must fit. If it doesn't, let the
        // interpreter execute one instruction and report the exact fault.
        end,delta,low,high:=pc,0,0,0
        for end<len(m.code) && end-pc<64 {
            ins:=m.code[end]
            if barrier(ins.op) || (end>pc && a.offsets[end]!=0) do break
            low=min(low,delta-int(ins.need))
            #partial switch ins.op {
            case .PUSH,.CONST,.LOCAL: delta+=1
            case .POP,.ARG: delta-=1
            case .STORE1,.STORE2,.STORE4: delta-=2
            case:
                if ins.op>=.EQ && ins.op<=.GEF {
                    delta-=2
                } else if ins.need==2 do delta-=1
            }
            high=max(high,delta)
            end+=1
            if ins.op>=.EQ && ins.op<=.GEF do break
        }
        if low<0 {
            put(a,0x49,0x8d,0x8b); imm(a,i32(low*4)) // lea rcx,[r11+low*4]
            put(a,0x49,0x3b,0x4a,16)
            branch(a,0x82,a.exit) // below base
        }
        if high>0 {
            put(a,0x49,0x8d,0x8b); imm(a,i32(high*4))
            put(a,0x49,0x3b,0x4a,24)
            branch(a,0x87,a.exit) // above last
        }
        put(a,0x49,0x83,0xf9,byte(end-pc))
        branch(a,0x8c,a.exit)
        put(a,0x49,0x83,0xe9,byte(end-pc))
        straight(a,m,pc,end)
        pc=end
        if pc<len(m.code) && (m.code[pc].op==.CALL || m.code[pc].op==.JUMP) && constant(m,pc)>=0 {
            put(a,0xb8); imm(a,i32(pc))
            control(a,m,pc,true)
        }
    }
    put(a,0xb8); imm(a,i32(len(m.code)))
    put(a,0xe9); imm(a,i32(a.exit-a.pos-4))
}
