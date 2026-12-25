// SPDX-License-Identifier: GPL-2.0-or-later
package vm

// A block can only be entered through a compiler-created offset. Guest
// addresses (including indirect jumps and returns) never become code pointers.
Native :: struct {
    pages: []byte,
    offsets: []i32,
    entry: proc "c" (s:^Registers) -> i32,
}

Registers :: struct {
    target, top, base, last, image: rawptr,
    remaining, sp: int,
}

supported :: ODIN_ARCH==.amd64 && (ODIN_OS==.Linux || ODIN_OS==.Windows)

// Displacements in the native entry, guards and exit below.
when supported {
    #assert(offset_of(Registers,target)==0 && offset_of(Registers,top)==8)
    #assert(offset_of(Registers,base)==16 && offset_of(Registers,last)==24)
    #assert(offset_of(Registers,image)==32 && offset_of(Registers,remaining)==40)
    #assert(offset_of(Registers,sp)==48)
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
        table:=(n*4+15)&~15
        tmp:=allocate_pages(table)
        if tmp==nil do return false
        defer free_pages(tmp)
        offsets:=(cast([^]i32)raw_data(tmp))[:n]
        for ins in m.code {
            if ins.op>=.EQ && ins.op<=.GEF do offsets[ins.arg]=-1
        }
        a:=Assembler{offsets=offsets}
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
        m.native.offsets=(cast([^]i32)raw_data(pages))[:n]
        m.native.entry=cast(proc "c" (^Registers)->i32)rawptr(raw_data(a.text))
        return true
    } else {
        return false
    }
}

Assembler :: struct {
    offsets: []i32,
    text: []byte,
    pos, exit: int,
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

barrier :: proc(op:Op) -> bool {
    #partial switch op {
    case .UNDEF,.ENTER,.LEAVE,.CALL,.JUMP,.BREAK,.BLOCK_COPY,.DIVI,.DIVU,.MODI,.MODU:
        return true
    }
    return false
}

// R10 holds Registers, R11 the top operand address, R8 the image and R9
// the budget. Only volatile registers on both ABIs. No native stack use.
translate :: proc(a:^Assembler,m:^Module) {
    put(a,0xf3,0x0f,0x1e,0xfa) // endbr64
    when ODIN_OS==.Windows {
        put(a,0x49,0x89,0xca) // r10 = rcx
    } else {
        put(a,0x49,0x89,0xfa) // r10 = rdi
    }
    put(a,0x4d,0x8b,0x5a,8, 0x4d,0x8b,0x42,32, 0x4d,0x8b,0x4a,40)
    put(a,0x41,0xff,0x22) // jmp [r10]
    a.exit=a.pos
    put(a,0x4d,0x89,0x5a,8, 0x4d,0x89,0x4a,40, 0xc3)

    for pc:=0; pc<len(m.code); {
        a.offsets[pc]=i32(a.pos)
        put(a,0xf3,0x0f,0x1e,0xfa)
        put(a,0xb8); imm(a,i32(pc)) // resume here if any guard fails
        if barrier(m.code[pc].op) {
            put(a,0xe9); imm(a,i32(a.exit-a.pos-4))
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
        for pc<end {
            operation(a,m.code[pc],i32(m.mask))
            pc+=1
        }
    }
    put(a,0xb8); imm(a,i32(len(m.code)))
    put(a,0xe9); imm(a,i32(a.exit-a.pos-4))
}

// All values occupy four bytes. Popping leaves the old word intact because
// a later PUSH can expose it again. No guest value addresses host memory
// except as a masked byte offset from R8, with the loader's spill padding.
operation :: proc(a:^Assembler,ins:Instruction,mask:i32) {
    op:=ins.op
    if op>=.EQ && op<=.GEF {
        cc:=[?]byte{0x84,0x85,0x8c,0x8e,0x8f,0x8d,0x82,0x86,0x87,0x83,
                    0x84,0x85,0x87,0x83,0x87,0x83}
        target:=int(a.offsets[ins.arg])
        put(a,0x49,0x83,0xeb,8)
        if op<.EQF {
            put(a,0x41,0x8b,0x43,4, 0x41,0x3b,0x43,8) // cmp left,right
        } else {
            x,y:=byte(4),byte(8)
            if op==.LTF || op==.LEF do x,y=y,x
            put(a,0xf3,0x41,0x0f,0x10,0x43,x, 0x41,0x0f,0x2e,0x43,y)
            // UCOMISS sets parity for unordered inputs. Only NEF accepts them.
            if op==.EQF do put(a,0x7a,6)
            if op==.NEF do branch(a,0x8a,target)
        }
        branch(a,cc[int(op)-int(Op.EQ)],target)
        return
    }
    #partial switch op {
    case .IGNORE:
    case .PUSH,.CONST,.LOCAL:
        put(a,0x49,0x83,0xc3,4)
        if op==.CONST {
            put(a,0x41,0xc7,3); imm(a,ins.arg)
        } else if op==.LOCAL {
            put(a,0x41,0x8b,0x42,48,0x05); imm(a,ins.arg)
            put(a,0x41,0x89,3)
        }
    case .POP: put(a,0x49,0x83,0xeb,4)
    case .LOAD1,.LOAD2,.LOAD4:
        put(a,0x41,0x8b,3,0x25); imm(a,mask)
        if op==.LOAD4 {
            put(a,0x41,0x8b,0x04,0x00)
        } else {
            put(a,0x41,0x0f,op==.LOAD1 ? 0xb6 : 0xb7,0x04,0x00)
        }
        put(a,0x41,0x89,3)
    case .STORE1,.STORE2,.STORE4,.ARG:
        if op==.ARG {
            put(a,0x41,0x8b,0x42,48,0x05); imm(a,ins.arg)
        } else {
            put(a,0x41,0x8b,0x43,0xfc)
        }
        put(a,0x25); imm(a,mask)
        put(a,0x41,0x8b,0x0b)
        if op==.STORE2 do put(a,0x66)
        put(a,0x41,op==.STORE1 ? 0x88 : 0x89,0x0c,0x00)
        put(a,0x49,0x83,0xeb,op==.ARG ? 4 : 8)
    case .SEX8,.SEX16:
        put(a,0x41,0x0f,op==.SEX8 ? 0xbe : 0xbf,3, 0x41,0x89,3)
    case .NEGI,.BCOM: put(a,0x41,0xf7,op==.NEGI ? 0x1b : 0x13)
    case .NEGF: put(a,0x41,0x81,0x33); imm(a,-2147483648)
    case .CVIF: put(a,0xf3,0x41,0x0f,0x2a,3, 0xf3,0x41,0x0f,0x11,3)
    case .CVFI:
        // Truncate to i64 first. Indefinite INT64_MIN narrows to zero.
        put(a,0xf3,0x49,0x0f,0x2c,3, 0x41,0x89,3)
    case .ADDF,.SUBF,.DIVF,.MULF:
        codes:=[?]byte{0x58,0x5c,0x5e,0x59}
        put(a,0x49,0x83,0xeb,4, 0xf3,0x41,0x0f,0x10,3)
        put(a,0xf3,0x41,0x0f,codes[int(op)-int(Op.ADDF)],0x43,4)
        put(a,0xf3,0x41,0x0f,0x11,3)
    case .ADD,.SUB,.BAND,.BOR,.BXOR,.MULI,.MULU,.LSH,.RSHI,.RSHU:
        put(a,0x41,0x8b,0x0b, 0x49,0x83,0xeb,4) // ecx = right
        #partial switch op {
        case .ADD:  put(a,0x41,0x01,0x0b)
        case .SUB:  put(a,0x41,0x29,0x0b)
        case .BAND: put(a,0x41,0x21,0x0b)
        case .BOR:  put(a,0x41,0x09,0x0b)
        case .BXOR: put(a,0x41,0x31,0x0b)
        case .MULI,.MULU: put(a,0x41,0x0f,0xaf,0x0b, 0x41,0x89,0x0b)
        case .LSH:  put(a,0x41,0xd3,0x23)
        case .RSHI: put(a,0x41,0xd3,0x3b)
        case .RSHU: put(a,0x41,0xd3,0x2b)
        }
    case: panic("unexpected native opcode")
    }
}
