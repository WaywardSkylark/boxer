// SPDX-License-Identifier: GPL-2.0-or-later
package vm

import "core:testing"
import "../core"

@(test)
compiled_entry :: proc(t:^testing.T) {
    when ODIN_ARCH==.amd64 && (ODIN_OS==.Linux || ODIN_OS==.Windows) {
        e:core.Engine
        testing.expect(t,core.start(&e,1<<20)==.None)
        defer core.destroy(&e)
        rt:=Runtime{engine=&e}
        m:Module
        f:Fixture
        emit(&f,.ENTER,16)
        emit(&f,.CONST,39)
        emit(&f,.CONST,3)
        emit(&f,.ADD)
        emit(&f,.LEAVE,16)
        testing.expect(t,load(&rt,&m,image(&f),nil)==.None)
        testing.expect(t,compile(&m))
        defer release(&m)
        v,err:=call(&m,{},5)
        testing.expect(t,v==42 && err==.None)
        _,err=call(&m,{},4)
        testing.expect(t,err==.Drop)
        release(&m)
        testing.expect(t,m.native.pages==nil)
    }
}

// Exercise every unary and binary instruction, including unordered comparisons,
// wide shift counts, negative division and float conversion outside i32.
@(test)
numeric_equivalence :: proc(t:^testing.T) {
    when supported {
        e:core.Engine
        testing.expect(t,core.start(&e,1<<20)==.None)
        defer core.destroy(&e)
        rt:=Runtime{engine=&e}
        values:=[?]i32{0,1,-1,32,-33,127,255,0x8001,0x7fffffff,-2147483648,
            0x7fc00001,0x7f800000,0x4f800001,0x5f000000,0x3fc00000,i32(-1077936128)}
        for op in Op {
            if op<.EQ || (op>.GEF && op<.SEX8) do continue
            core.clear_hunk(&e.hunk)
            m:Module
            f:Fixture
            emit(&f,.ENTER,16)
            emit(&f,.LOCAL,24)
            emit(&f,.LOAD4)
            if operands(op)==2 {
                emit(&f,.LOCAL,28)
                emit(&f,.LOAD4)
            }
            if op<=.GEF {
                emit(&f,op,8)
                emit(&f,.CONST,0)
                emit(&f,.LEAVE,16)
                emit(&f,.CONST,1)
            } else {
                emit(&f,op)
            }
            emit(&f,.LEAVE,16)
            testing.expect(t,load(&rt,&m,image(&f),nil)==.None)
            interpreted:=m
            if !testing.expect(t,compile(&m)) do return
            defer release(&m)
            for a in values {
                for b in values {
                    args:[13]i32
                    args[0],args[1]=a,b
                    x,xe:=call(&interpreted,args)
                    e.errors={}
                    y,ye:=call(&m,args)
                    testing.expect(t,x==y && xe==ye)
                    e.errors={}
                }
            }
        }
    }
}

@(private)
next_word :: proc(seed:^u32) -> i32 {
    seed^=seed^*1664525+1013904223
    return i32(seed^)
}

@(test)
block_slots :: proc(t:^testing.T) {
    when ODIN_TEST && supported {
        e:core.Engine
        testing.expect(t,core.start(&e,2<<20)==.None)
        defer core.destroy(&e)
        rt:=Runtime{engine=&e}
        seed:=u32(0x261225)
        unary:=[?]Op{.SEX8,.SEX16,.NEGI,.NEGF,.BCOM,.CVIF,.CVFI,.LOAD1,.LOAD2,.LOAD4}
        binary:=[?]Op{.ADD,.SUB,.LSH,.RSHI,.RSHU,.BAND,.BOR,.BXOR,.MULI,.MULU,.ADDF,.SUBF,.MULF,.DIVF}
        stores:=[?]Op{.STORE1,.STORE2,.STORE4}
        for trial in 0..<512 {
            core.clear_hunk(&e.hunk)
            f:Fixture
            emit(&f,.ENTER,64)
            // Nonzero stale slots above a varying entry depth. BREAK starts
            // a fresh block. Both ends of the disp8 range are exercised.
            for _ in 0..<255 do emit(&f,.CONST,next_word(&seed))
            top:=trial%192
            for _ in top..<255 do emit(&f,.POP)
            emit(&f,.BREAK)
            start:=f.count
            for f.count-start<64 {
                left:=64-(f.count-start)
                k:=int(u32(next_word(&seed))%12)
                v:=next_word(&seed)
                if trial==0 || trial==1 { emit(&f,.CONST,v); top+=1; continue }
                if trial==191 { emit(&f,.POP); top-=1; continue }
                if k==0 { emit(&f,.PUSH); top+=1 } else if k<=2 && left>=2 {
                    emit(&f,.LOCAL,v)
                    emit(&f,.LOAD4)
                    top+=1
                } else if k==3 && left>=4 {
                    emit(&f,.CONST,v&1023)
                    emit(&f,.LOCAL,72)
                    emit(&f,.LOAD4)
                    emit(&f,.STORE4)
                } else if k==4 && left>=3 {
                    emit(&f,.CONST,v&1023)
                    emit(&f,.CONST,next_word(&seed))
                    emit(&f,stores[u32(v)%len(stores)])
                } else if top==0 || k==5 {
                    emit(&f,.CONST,v)
                    top+=1
                } else if k==6 && left>=2 {
                    emit(&f,.CONST,v)
                    emit(&f,.ADD)
                } else if k==7 { emit(&f,.POP); top-=1 } else if k==8 { emit(&f,.ARG,8+(v&31)); top-=1 } else if top==1 || k==9 { emit(&f,unary[u32(v)%len(unary)]) } else { emit(&f,binary[u32(v)%len(binary)]); top-=1 }
            }
            emit(&f,.BREAK)
            for _ in 0..<top do emit(&f,.POP)
            emit(&f,.CONST,42)
            emit(&f,.LEAVE,64)
            x,y:Module
            if !testing.expect(t,load(&rt,&x,image(&f),nil)==.None && load(&rt,&y,image(&f),nil)==.None) do return
            if !testing.expect(t,compile(&y)) do return
            defer release(&y)
            a,ae:=call(&x,{})
            expected:=snapshot
            b,be:=call(&y,{})
            if !testing.expect(t,ae==.None && be==.None && a==b && expected==snapshot && snapshot.top==top) do return
            if !testing.expect(t,string(x.memory)==string(y.memory)) do return
        }
    }
}

// Calls, returns, jumps and division, stopped at every budget and with each
// fault a damaged program can cause. Both modes must agree on all of it.
@(test)
control_equivalence :: proc(t:^testing.T) {
    when ODIN_TEST && supported {
        Fault :: enum {None,Return_Word,Call_Middle,Call_Far,Jump_Function,Jump_Far,Underflow,Divide,Overflow,Depth,Frame}
        e:core.Engine
        testing.expect(t,core.start(&e,2<<20)==.None)
        defer core.destroy(&e)
        rt:=new(Runtime)
        defer free(rt)
        rt.engine=&e
        for fault in Fault {
            core.clear_hunk(&e.hunk)
            e.errors={}
            f:Fixture
            // Two passes: the first finds the address of the second function.
            second:i32
            for _ in 0..<2 {
                f={}
                emit(&f,.ENTER,32)
                emit(&f,.CONST,fault==.Depth ? 100000 : 20)
                emit(&f,.ARG,8)
                emit(&f,.CONST,fault==.Call_Middle ? second+1 : fault==.Call_Far ? 1<<20 : second)
                emit(&f,.CALL)
                // The same again through memory, so the target is not constant.
                emit(&f,.CONST,20)
                emit(&f,.ADD)
                emit(&f,.ARG,8)
                emit(&f,.CONST,100)
                emit(&f,.CONST,second)
                emit(&f,.STORE4)
                emit(&f,.CONST,100)
                emit(&f,.LOAD4)
                emit(&f,.CALL)
                emit(&f,.LEAVE,32)
                second=i32(f.count)
                // f(n) = n<2 ? n : unsigned (f(n-1) + n/3 + -7%3) / 2
                emit(&f,.ENTER,24)
                emit(&f,.LOCAL,32)
                emit(&f,.LOAD4)
                emit(&f,.CONST,2)
                emit(&f,.GEI,second+9)
                emit(&f,.LOCAL,32)
                emit(&f,.LOAD4)
                emit(&f,.CONST,fault==.Jump_Function ? 0 : fault==.Jump_Far ? -9 : second+29)
                emit(&f,.JUMP)
                emit(&f,.LOCAL,32)
                emit(&f,.LOAD4)
                emit(&f,.CONST,1)
                emit(&f,.SUB)
                emit(&f,.ARG,8)
                emit(&f,.CONST,second)
                emit(&f,.CALL)
                emit(&f,.LOCAL,32)
                emit(&f,.LOAD4)
                emit(&f,.CONST,fault==.Divide ? 0 : 3)
                emit(&f,.DIVI)
                emit(&f,.ADD)
                emit(&f,.CONST,fault==.Overflow ? -2147483648 : -7)
                emit(&f,.CONST,fault==.Overflow ? -1 : 3)
                emit(&f,.MODI)
                emit(&f,.ADD)
                emit(&f,.CONST,2)
                emit(&f,.DIVU)
                if fault==.Underflow {
                    emit(&f,.POP)
                    emit(&f,.POP)
                } else {
                    emit(&f,.CONST,second+29)
                    emit(&f,.JUMP)
                }
                if fault==.Return_Word {
                    emit(&f,.LOCAL,24)
                    emit(&f,.CONST,5)
                    emit(&f,.STORE4)
                }
                emit(&f,.LEAVE,fault==.Frame ? 28 : 24)
            }
            x,y:Module
            if !testing.expect(t,load(rt,&x,image(&f),nil)==.None && load(rt,&y,image(&f),nil)==.None) do return
            if !testing.expect(t,compile(&y)) do return
            defer release(&y)
            for budget in 0..<1300 {
                e.errors={}
                a,ae:=call(&x,{},budget)
                e.errors={}
                b,be:=call(&y,{},budget)
                if !testing.expectf(t,a==b && ae==be && rt.used==0 && rt.depth==0,"%v budget %d: %d %v, %d %v",fault,budget,a,ae,b,be) do return
                if !testing.expectf(t,string(x.memory)==string(y.memory),"%v budget %d: memory",fault,budget) do return
            }
            e.errors={}
            a,ae:=call(&x,{})
            e.errors={}
            steps=0
            b,be:=call(&y,{})
            testing.expectf(t,a==b && ae==be && string(x.memory)==string(y.memory),"%v: %v %v",fault,ae,be)
            testing.expectf(t,steps<=2,"%v: %d interpreted steps",fault,steps)
            testing.expectf(t,(ae==.None && a>1)==(fault==.None),"%v: %d %v",fault,a,ae)
        }
    }
}
