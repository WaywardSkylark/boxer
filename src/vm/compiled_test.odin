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
