// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import "../core"
import "../vm"

@(private)
trap_args :: proc(values: ..i32) -> [16]i32 {
    args: [16]i32
    copy(args[:],values)
    return args
}

@(test)
guest_ranges :: proc(t: ^testing.T) {
    e: core.Engine
    s := new(Server)
    defer free(s)
    g := new(Game)
    defer free(g)
    s.engine,s.game = &e,g
    g.runtime.engine = &e
    backing: [1024]i32
    memory := (cast([^]byte)&backing)[:size_of(backing)]
    m := vm.Module{runtime=&g.runtime,memory=memory,mask=len(memory)-1,user=s}
    memory[4095] = 'x'
    invalid := [?][16]i32{
        trap_args(0,4095), trap_args(9,0,4095,2), trap_args(15,4,1024,516,100,1000),
        trap_args(15,4,1,515,100,1000), trap_args(24,4092,4,0,0,8), trap_args(30,12),
        trap_args(32,4,8,12,0x7fffffff), trap_args(39,1,-1,4), trap_args(42,5),
        trap_args(100,4,1,-1), trap_args(101,4,4095,2), trap_args(102,4,4095,2), trap_args(108,4092),
    }
    for args in invalid {
        e.errors = {}
        testing.expect(t,game_trap(&m,args) == 0 && e.errors.pending == .Drop)
        game_trap(&m,trap_args(100,4,42,1))
        testing.expect(t,memory[4] == 0)
    }
    e.errors = {}
    game_trap(&m,trap_args(15,4,2,516,1040,1024))
    game_trap(&m,trap_args(30,520))
    testing.expect(t,e.errors.pending == .None && shared(g,1).linked == 1)
    game_trap(&m,trap_args(31,520))
    testing.expect(t,shared(g,1).linked == 0)
    game_trap(&m,trap_args(30,524))
    testing.expect(t,e.errors.pending == .Drop)
}

@(test)
portal_views :: proc(t: ^testing.T) {
    s := new(Server)
    defer free(s)
    g := new(Game)
    defer free(g)
    e: core.Engine
    s.engine = &e
    ents: [5]Shared
    g.entities = (cast([^]byte)&ents)[:size_of(ents)]
    g.stride,g.count = size_of(Shared),len(ents)
    masks := [2]byte{1,2}
    g.world = World{
        data=&masks,
        point_leaf=proc(w: rawptr,p: Vec) -> int { return int(p[0]) },
        leaf=proc(w: rawptr,i: int) -> (i32,i32) { return i32(i),i32(i) },
        cluster_pvs=proc(w: rawptr,i: int) -> []byte { return (cast(^[2]byte)w)[i:i+1] },
        box_leafnums=proc(w: rawptr,b: Bounds,out: []i32) -> (int,int,bool) {
            out[0] = i32(b[0][0]+2)
            return 1,int(out[0]),false
        },
        write_area_bits=proc(w: rawptr,bits: []byte,a: int) -> int {
            bits[0] |= 1<<uint(a)
            return 1
        },
    }
    for &ent,i in ents {
        ent.mins,ent.maxs = {-1,-1,-1},{1,1,1}
        ent.contents = 1
        if i != 2 do ent.origin[0] = 1
        link_entity(g,i)
        testing.expect(t,ent.linked == 1 && ent.state.solid == 0x210101)
    }
    ents[2].flags,ents[2].state.origin2[0] = 0x40,1
    ents[3].flags = 1
    ents[4].flags,ents[4].single = 0x100,1
    f: Snapshot
    testing.expect(t,visible_entities(s,g,&f) == .None)
    testing.expect(t,f.count == 2 && f.entities[0].number == 1 && f.entities[1].number == 2)
    testing.expect(t,f.area_count == 1 && f.areas[0] == 0xfc)
}
