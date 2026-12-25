// SPDX-License-Identifier: GPL-2.0-or-later
package vm

// Operands of one straight-line block, kept out of memory until its end.
// Slots are numbered from the operand on top when the block starts. Every
// slot the block wrote is stored before it ends, also the popped ones,
// because a later PUSH can expose them again.
Kind :: enum u8 {Slot, Const, Local, Reg, Float}

Value :: struct {
    kind: Kind,
    dirty: bool, // the slot in memory does not hold this value yet
    x: i32, // the constant, offset from sp, or register number
}

BIAS :: 2*64+2 // a block has 64 instructions which pop two at most

Operands :: struct {
    using a: ^Assembler,
    values: [2*BIAS]Value,
    owner, float_owner: [8]int, // slot held in each register, biased, 0 if free
    top, low, high: int, // biased
    mask: i32,
}

CX :: 1 // scratch, never holds an operand
POOL :: [?]int{0,2,3,6,7}
FLOATS :: [?]int{0,1,2,3,4,5}

// Encoders. Operand registers are all below 8.
prefix :: #force_inline proc(a:^Assembler,pre,rex:byte,escape:bool) {
    if pre!=0 do put(a,pre)
    if rex!=0 do put(a,rex)
    if escape do put(a,0x0f)
}

with_register :: proc(a:^Assembler,op:byte,reg,rm:int,pre:byte=0,escape:=false,rex:byte=0) {
    prefix(a,pre,rex,escape)
    put(a,op,byte(0xc0|reg<<3|rm))
}

with_slot :: proc(o:^Operands,op:byte,reg,slot:int,pre:byte=0,escape:=false) {
    prefix(o,pre,0x41,escape)
    d:=4*(slot-BIAS)
    if d>=-128 && d<128 {
        put(o,op,byte(0x43|reg<<3),byte(d))
    } else {
        put(o,op,byte(0x83|reg<<3))
        imm(o,i32(d))
    }
}

// Where a guest access goes: a masked index register or a constant offset.
Place :: struct {index:int, offset:i32}

with_image :: proc(a:^Assembler,op:byte,reg:int,at:Place,pre:byte=0,escape:=false) {
    prefix(a,pre,0x41,escape)
    if at.index<0 {
        put(a,op,byte(0x80|reg<<3))
        imm(a,at.offset)
    } else do put(a,op,byte(0x04|reg<<3),byte(at.index<<3))
}

// Group 1 arithmetic with a 32-bit constant.
with_constant :: proc(a:^Assembler,extension,reg:int,x:i32) {
    put(a,0x81,byte(0xc0|extension<<3|reg))
    imm(a,x)
}

local_address :: proc(a:^Assembler,reg:int,x:i32) {
    put(a,0x8d,byte(0x85|reg<<3))
    imm(a,x)
}

save :: proc(o:^Operands,slot:int) {
    v:=&o.values[slot]
    if !v.dirty do return
    v.dirty=false
    switch v.kind {
    case .Slot:
    case .Const:
        with_slot(o,0xc7,0,slot)
        imm(o,v.x)
    case .Local:
        local_address(o,CX,v.x)
        with_slot(o,0x89,CX,slot)
    case .Reg: with_slot(o,0x89,int(v.x),slot)
    case .Float: with_slot(o,0x11,int(v.x),slot,0xf3,true)
    }
}

drop :: proc(o:^Operands,slot:int) {
    v:=&o.values[slot]
    if v.kind==.Reg do o.owner[v.x]=0
    if v.kind==.Float do o.float_owner[v.x]=0
    v.kind=.Slot
}

set :: proc(o:^Operands,slot:int,kind:Kind,x:i32,dirty:=true) {
    drop(o,slot)
    o.values[slot]={kind,dirty,x}
    if kind==.Reg do o.owner[x]=slot
    if kind==.Float do o.float_owner[x]=slot
    o.low,o.high=min(o.low,slot),max(o.high,slot)
}

// A free register other than keep. Popped operands make room first, then
// the deepest one.
take :: proc(o:^Operands,owners:^[8]int,pool:[]int,keep:int) -> int {
    best:= -1
    for r in pool {
        if r==keep do continue
        if owners[r]==0 do return r
        if best<0 || (owners[r]>o.top && owners[best]<=o.top) ||
           ((owners[r]>o.top)==(owners[best]>o.top) && owners[r]<owners[best]) { best=r }
    }
    slot:=owners[best]
    save(o,slot)
    drop(o,slot)
    return best
}
general :: proc(o:^Operands,keep:= -1) -> int {pool:=POOL; return take(o,&o.owner,pool[:],keep)}
float :: proc(o:^Operands,keep:= -1) -> int {pool:=FLOATS; return take(o,&o.float_owner,pool[:],keep)}

copy_to :: proc(o:^Operands,reg,slot:int) {
    v:=o.values[slot]
    switch v.kind {
    case .Slot: with_slot(o,0x8b,reg,slot)
    case .Const:
        put(o,byte(0xb8+reg))
        imm(o,v.x)
    case .Local: local_address(o,reg,v.x)
    case .Reg: with_register(o,0x8b,reg,int(v.x))
    case .Float: with_register(o,0x7e,int(v.x),reg,0x66,true)
    }
}

in_general :: proc(o:^Operands,slot:int,keep:= -1) -> int {
    v:=o.values[slot]
    if v.kind==.Reg do return int(v.x)
    reg:=general(o,keep)
    copy_to(o,reg,slot)
    set(o,slot,.Reg,i32(reg),v.dirty)
    return reg
}

in_float :: proc(o:^Operands,slot:int,keep:= -1) -> int {
    v:=o.values[slot]
    if v.kind==.Float do return int(v.x)
    reg:=float(o,keep)
    if v.kind==.Slot {
        with_slot(o,0x10,reg,slot,0xf3,true)
    } else {
        from:=int(v.x)
        if v.kind!=.Reg {
            from=CX
            copy_to(o,CX,slot)
        }
        with_register(o,0x6e,reg,from,0x66,true)
    }
    set(o,slot,.Float,i32(reg),v.dirty)
    return reg
}

place :: proc(o:^Operands,slot:int) -> Place {
    v:=o.values[slot]
    if v.kind==.Const do return {-1,v.x&o.mask}
    copy_to(o,CX,slot)
    with_constant(o,4,CX,o.mask)
    return {CX,0}
}

write :: proc(o:^Operands,op:Op,slot:int,at:proc(o:^Operands,x:int)->Place,x:int) {
    v:=o.values[slot]
    pre:=byte(op==.STORE2 ? 0x66 : 0)
    if v.kind==.Const {
        with_image(o,op==.STORE1 ? 0xc6 : 0xc7,0,at(o,x),pre)
        if op==.STORE1 {put(o,byte(v.x))} else if op==.STORE2 {put(o,byte(v.x),byte(v.x>>8))} else {imm(o,v.x)}
    } else if v.kind==.Float && op!=.STORE1 && op!=.STORE2 {
        with_image(o,0x11,int(v.x),at(o,x),0xf3,true)
    } else {
        reg:=in_general(o,slot)
        with_image(o,op==.STORE1 ? 0x88 : 0x89,reg,at(o,x),pre)
    }
}

// Which loads only feed float arithmetic, and so belong in a float register.
float_loads :: proc(code:[]Instruction) -> (result:[64]bool) {
    from:[2*BIAS]int
    top:=BIAS
    for ins,i in code {
        #partial switch ins.op {
        case .PUSH,.CONST,.LOCAL: top+=1; from[top]=0
        case .LOAD4: from[top]=i+1
        case .POP,.ARG: top-=1
        case .STORE1,.STORE2,.STORE4: top-=2
        case .ADDF,.SUBF,.DIVF,.MULF,.EQF,.NEF,.LTF,.LEF,.GTF,.GEF:
            for slot in top-1..=top do if from[slot]>0 do result[from[slot]-1]=true
            top-=1
            from[top]=0
        case .CVFI:
            if from[top]>0 do result[from[top]-1]=true
            from[top]=0
        case:
            if ins.need==2 do top-=1
            from[top]=0
        }
    }
    return
}

// No guest value addresses host memory except as a masked byte offset from
// R8, with the loader's spill padding. The guards for this block have passed.
straight :: proc(a:^Assembler,m:^Module,pc,end:int) {
    o:=Operands{a=a,top=BIAS,low=BIAS,high=BIAS,mask=i32(m.mask)}
    floats:=float_loads(m.code[pc:end])
    for ins,i in m.code[pc:end] {
        if ins.op>=.EQ && ins.op<=.GEF {
            compare_branch(&o,ins)
            return
        }
        operation(&o,ins,floats[i])
    }
    finish(&o)
}

finish :: proc(o:^Operands) {
    for slot in o.low..=o.high do save(o,slot)
    if d:=i32(4*(o.top-BIAS)); d!=0 {
        put(o,0x4d,0x8d,0x9b) // lea r11, which leaves the flags alone
        imm(o,d)
    }
}

compare_branch :: proc(o:^Operands,ins:Instruction) {
    cc:=[?]byte{0x84,0x85,0x8c,0x8e,0x8f,0x8d,0x82,0x86,0x87,0x83,
                0x84,0x85,0x87,0x83,0x87,0x83}
    op:=ins.op
    left,right:=o.top-1,o.top
    o.top-=2
    target:=int(abs(o.offsets[ins.arg]))
    if op<.EQF {
        constant:=o.values[right]
        x:=in_general(o,left)
        y:=constant.kind==.Const ? 0 : in_general(o,right,x)
        finish(o)
        if constant.kind==.Const {with_constant(o,7,x,constant.x)} else {with_register(o,0x3b,x,y)}
    } else {
        x:=in_float(o,left)
        y:=in_float(o,right,x)
        finish(o)
        if op==.LTF || op==.LEF do x,y=y,x
        with_register(o,0x2e,x,y,0,true)
        // UCOMISS sets parity for unordered inputs. Only NEF accepts them.
        if op==.EQF do put(o,0x7a,6)
        if op==.NEF do branch(o,0x8a,target)
    }
    branch(o,cc[int(op)-int(Op.EQ)],target)
}

operation :: proc(o:^Operands,ins:Instruction,float_load:bool) {
    op:=ins.op
    #partial switch op {
    case .IGNORE:
    case .PUSH: o.top+=1
    case .POP: o.top-=1
    case .CONST,.LOCAL:
        o.top+=1
        set(o,o.top,op==.CONST ? .Const : .Local,ins.arg)
    case .LOAD1,.LOAD2,.LOAD4:
        at:Place
        if v:=o.values[o.top]; v.kind==.Reg {
            at.index=int(v.x)
            with_constant(o,4,at.index,o.mask) // overwritten by the result below
        } else do at=place(o,o.top)
        if op==.LOAD4 && float_load {
            reg:=float(o)
            with_image(o,0x10,reg,at,0xf3,true)
            set(o,o.top,.Float,i32(reg))
        } else {
            reg:=o.values[o.top].kind==.Reg ? at.index : general(o)
            if op==.LOAD4 {
                with_image(o,0x8b,reg,at)
            } else do with_image(o,op==.LOAD1 ? 0xb6 : 0xb7,reg,at,0,true)
            set(o,o.top,.Reg,i32(reg))
        }
    case .STORE1,.STORE2,.STORE4:
        write(o,op,o.top,place,o.top-1)
        o.top-=2
    case .ARG:
        // The outgoing argument address is masked like any other.
        write(o,op,o.top,proc(o:^Operands,x:int)->Place {
            local_address(o,CX,i32(x))
            with_constant(o,4,CX,o.mask)
            return {CX,0}
        },int(ins.arg))
        o.top-=1
    case .SEX8,.SEX16,.NEGI,.BCOM,.NEGF:
        reg:=in_general(o,o.top)
        #partial switch op {
        case .SEX8:  with_register(o,0xbe,reg,reg,0,true,0x40)
        case .SEX16: with_register(o,0xbf,reg,reg,0,true)
        case .NEGI:  with_register(o,0xf7,3,reg)
        case .BCOM:  with_register(o,0xf7,2,reg)
        case .NEGF:  with_constant(o,6,reg,-2147483648)
        }
        o.values[o.top].dirty=true
    case .CVIF:
        from:=in_general(o,o.top)
        reg:=float(o)
        with_register(o,0x57,reg,reg,0,true) // no wait for its old value
        with_register(o,0x2a,reg,from,0xf3,true)
        set(o,o.top,.Float,i32(reg))
    case .CVFI:
        // Truncate to i64 first. Indefinite INT64_MIN narrows to zero.
        from:=in_float(o,o.top)
        reg:=general(o)
        with_register(o,0x2c,reg,from,0xf3,true,0x48)
        set(o,o.top,.Reg,i32(reg))
    case .ADDF,.SUBF,.DIVF,.MULF:
        codes:=[?]byte{0x58,0x5c,0x5e,0x59}
        code:=codes[int(op)-int(Op.ADDF)]
        x:=in_float(o,o.top-1)
        if o.values[o.top].kind==.Slot {
            with_slot(o,code,x,o.top,0xf3,true)
        } else do with_register(o,code,x,in_float(o,o.top,x),0xf3,true)
        o.top-=1
        o.values[o.top].dirty=true
    case .LSH,.RSHI,.RSHU:
        extension:=op==.LSH ? 4 : op==.RSHI ? 7 : 5
        reg:=in_general(o,o.top-1)
        if right:=o.values[o.top]; right.kind==.Const {
            with_register(o,0xc1,extension,reg)
            put(o,byte(right.x&31))
        } else {
            copy_to(o,CX,o.top)
            with_register(o,0xd3,extension,reg)
        }
        o.top-=1
        o.values[o.top].dirty=true
    case .ADD,.SUB,.BAND,.BOR,.BXOR,.MULI,.MULU:
        left,right:=o.values[o.top-1],o.values[o.top]
        if op==.ADD && right.kind==.Const && (left.kind==.Const || left.kind==.Local) {
            o.top-=1
            set(o,o.top,left.kind,left.x+right.x)
            return
        }
        code:byte
        extension:int
        #partial switch op {
        case .ADD:  code,extension=0x03,0
        case .SUB:  code,extension=0x2b,5
        case .BAND: code,extension=0x23,4
        case .BOR:  code,extension=0x0b,1
        case .BXOR: code,extension=0x33,6
        case: code=0xaf
        }
        multiply:=op==.MULI || op==.MULU
        reg:=in_general(o,o.top-1)
        #partial switch right.kind {
        case .Const:
            if multiply {
                with_register(o,0x69,reg,reg)
                imm(o,right.x)
            } else do with_constant(o,extension,reg,right.x)
        case .Slot: with_slot(o,code,reg,o.top,0,multiply)
        case: with_register(o,code,reg,in_general(o,o.top,reg),0,multiply)
        }
        o.top-=1
        o.values[o.top].dirty=true
    case: panic("unexpected native opcode")
    }
}
