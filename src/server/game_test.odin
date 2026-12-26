// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import "core:time"
import "core:os"
import "core:strings"
import c "../console"
import "../files"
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
    settings: c.Variables
    s.console.variables = &settings
    g := new(Game)
    defer free(g)
    s.engine,s.game = &e,g
    g.runtime.engine = &e
    backing: [1024]i32
    memory := (cast([^]byte)&backing)[:size_of(backing)]
    m := vm.Module{runtime=&g.runtime,memory=memory,mask=len(memory)-1,user=s}
    set_config(s,612,"old")
    game_trap(&m,trap_args(18,612,0))
    testing.expect(t,e.errors.pending==.None && s.level.config[612]=="")
    memory[4095] = 'x'
    invalid := [?][16]i32{
        trap_args(18,612,4095),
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
        ent.state.number = i32(i)
        link_entity(g,&ent)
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

@(test)
log_reopen :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","log-*",context.allocator)
    if err!=nil { testing.expect(t,false); return }
    defer delete(root)
    defer os.remove_all(root)
    e:core.Engine
    fs:files.System
    files.init(&fs,&e.errors,root)
    defer files.destroy(&fs)
    g:=new(Game)
    defer free(g)
    g.runtime.engine=&e
    words:[256]i32
    mem:=(cast([^]byte)&words)[:size_of(words)]
    m:=vm.Module{runtime=&g.runtime,memory=mem,mask=len(mem)-1}
    copy(mem[64:],"games.log")
    copy(mem[128:],"abc")
    for mode in 2..=3 {
        _,open_err:=vm_files(&fs,"",g.handles[:],&m,trap_args(10,64,4,i32(mode)))
        testing.expect(t,open_err==.None && words[1]==1)
        if words[1]==0 do return
        _,write_err:=vm_files(&fs,"",g.handles[:],&m,trap_args(12,128,3,1))
        testing.expect(t,write_err==.None && len(g.handles[1].data)==0)
        close_file(&g.handles[1])
    }
    path:=strings.concatenate({root,"/baseq3/games.log"})
    defer delete(path)
    data,read_err:=os.read_entire_file(path,context.allocator)
    defer delete(data)
    testing.expect(t,read_err==nil && string(data)=="abcabc")

    // A full log queue is nonfatal. Warn only once through subsequent
    // writes and shutdown, even when the worker reports failure at close.
    s:=new(Server)
    defer free(s)
    init(s,&e,&fs,1)
    defer destroy(s)
    warnings:int
    s.host=&warnings
    s.log=proc(host:rawptr,text:string) {
        if strings.contains(text,"games.log") do (cast(^int)host)^+=1
    }
    file_service(s,g,&m,trap_args(10,64,4,2))
    stream:=g.handles[1].stream
    testing.expect(t,stream!=nil)
    if stream==nil do return
    big:=make([]byte,256*1024+1)
    defer delete(big)
    testing.expect(t,!files.append_bytes(stream,big))
    for _ in 0..<2 do file_service(s,g,&m,trap_args(12,128,3,1))
    close_file(&g.handles[1])
    testing.expect(t,warnings==1 && e.errors.pending==.None)
}

@(test)
module_clock :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    m:=vm.Module{user=s}
    s.now=12345
    first:=game_trap(&m,trap_args(2))
    time.sleep(5*time.Millisecond)
    testing.expect(t,game_trap(&m,trap_args(2))>first && s.now==12345)
    s.milliseconds=proc()->i32 { return 987 }
    testing.expect(t,game_trap(&m,trap_args(2))==987)
}

@(test)
link_reserved_slot :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    settings: c.Variables
    s.console.variables = &settings
    g:=new(Game)
    defer free(g)
    s.engine,s.game=&e,g
    g.runtime.engine=&e
    memory:=make([]byte,1<<20)
    defer delete(memory)
    m:=vm.Module{runtime=&g.runtime,memory=memory,mask=len(memory)-1,user=s}
    // Western Quake 3 links the last slot with s.number zero after pickups.
    BASE :: 4
    STRIDE :: 896
    LAST :: BASE+1023*STRIDE
    game_trap(&m,trap_args(15,BASE,252,STRIDE,BASE+1024*STRIDE,1024))
    ent:=cast(^Shared)&memory[LAST]
    game_trap(&m,trap_args(30,LAST))
    testing.expect(t,e.errors.pending==.None && ent.linked==1 && ent.links==1)
    testing.expect(t,g.links[0].last == -1 && g.links[1023].last == 0)
    testing.expect(t,g.count==252 && shared(g,0).linked==0)
    game_trap(&m,trap_args(31,LAST))
    testing.expect(t,e.errors.pending==.None && ent.linked==0)
    for number in ([2]i32{-1,1024}) {
        e.errors={}
        ent.state.number=number
        game_trap(&m,trap_args(30,LAST))
        testing.expect(t,e.errors.pending==.Drop && ent.linked==0)
    }
    ent.state.number=0
    for addr in ([3]i32{LAST+4,LAST+STRIDE,i32(len(memory))-4}) {
        e.errors={}
        game_trap(&m,trap_args(30,addr))
        testing.expect(t,e.errors.pending==.Drop)
    }
}

@(test)
quiet_restart :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    init(s,&e,nil,1)
    defer destroy(s)
    commands:int
    s.game=&commands
    defer s.game=nil
    s.event=proc(s:^Server,kind:Event,n:int)->(i32,core.Kind) {
        if kind==.Command do (cast(^int)s.game)^+=1
        return 0,.None
    }
    s.clients[0].bot=true
    s.level.loading,s.level.restarting=false,true
    bot_command(s,0,"say goodbye")
    s.level.loading,s.level.restarting=true,false
    bot_command(s,0,"say hello")
    testing.expect_value(t,commands,0)
    s.level.loading=false
    bot_command(s,0,"say hello")
    testing.expect_value(t,commands,1)
}

@(test)
sector_order :: proc(t: ^testing.T) {
    g := new(Game)
    defer free(g)
    ents: [4]Shared
    g.entities = (cast([^]byte)&ents)[:size_of(ents)]
    g.count,g.stride = len(ents),size_of(Shared)
    g.world.model_count = 1
    g.world.model_bounds = proc(w: rawptr,n: int) -> Bounds {
        return {{-128,-128,-128},{128,128,128}}
    }
    // The last two items overlap one pickup range. Whichever links last
    // can fill the player's health and prevent pickup of the other.
    for &e,i in ents {
        e.state.number = i32(i)
        e.contents = 1
        e.mins,e.maxs = {-15,-15,-15},{15,15,15}
    }
    ents[0].origin = {0,-30,0}
    ents[1].origin = {0,30,0}
    ents[2].origin = {-24,0,0}
    ents[3].origin = {24,0,0}
    for &e in ents do link_entity(g,&e)
    lo,hi := Vec{-40,-40,-52},Vec{40,40,52}
    out: [4]i32
    testing.expect(t,area_entities(g,lo,hi,out[:])==4 && out==[4]i32{3,2,1,0})
    link_entity(g,&ents[2])
    testing.expect(t,area_entities(g,lo,hi,out[:1])==1 && out[0]==2)
    unlink_sector(g,&g.links[2])
    unlink_sector(g,&g.links[2])
    testing.expect(t,area_entities(g,lo,hi,out[:])==3 && out[0]==3)
    g.world.trace = proc(w:rawptr,start,end:Vec,b:Bounds,model:int,mask:i32,capsule:bool)->Trace {
        return {fraction=1}
    }
    g.world.temp_model = proc(w:rawptr,b:Bounds,capsule:bool)->int { return 0 }
    g.world.transformed_trace = proc(w:rawptr,start,end:Vec,b:Bounds,model:int,mask:i32,origin,angles:Vec,capsule:bool)->Trace {
        return {fraction=0.5}
    }
    hit,err := trace(nil,g,lo,hi,{},1023,1,false)
    testing.expect(t,err==.None && hit.entity==3)
}

// The game's text and its settings run without the host's rights, and a config
// file it writes says so.
@(test)
game_rights :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","rights-*",context.allocator)
    if err!=nil { testing.expect(t,false); return }
    defer delete(root)
    defer os.remove_all(root)
    e:core.Engine
    s:=new(Server)
    defer free(s)
    fs:files.System
    files.init(&fs,&e.errors,root)
    defer files.destroy(&fs)
    testing.expect(t,files.add_game(&fs,root,"baseq3")==.None)
    testing.expect(t,init(s,&e,&fs,1)==.None)
    defer destroy(s)
    g:=new(Game)
    defer { for &h in g.handles do close_file(&h); free(g) }
    s.game,g.runtime.engine=g,&e
    defer s.game=nil
    words:[256]i32
    mem:=(cast([^]byte)&words)[:size_of(words)]
    m:=vm.Module{runtime=&g.runtime,memory=mem,mask=len(mem)-1,user=s}
    con:=&s.console
    secret,_:=c.get(con,"secret","0",c.PROTECTED)
    download,_:=c.get(con,"cl_allowDownload","0",c.PROTECTED)
    copy(mem[8:],"secret 1\n")
    copy(mem[32:],"cl_allowDownload")
    copy(mem[56:],"1")
    copy(mem[64:],"rules.cfg")
    copy(mem[80:],"rules.CFG")
    for mode in 0..=2 {
        game_trap(&m,trap_args(14,i32(mode),8))
        testing.expect(t,c.execute(con)==.None && secret.value=="0" && !con.untrusted)
    }
    game_trap(&m,trap_args(5,32,56))
    testing.expect(t,e.errors.pending==.Drop && download.value=="0")
    e.errors={}
    path:=strings.concatenate({root,"/baseq3/rules.cfg"})
    defer delete(path)
    // Written, appended to the player's own, and moved back to the start.
    for mode in 1..=3 {
        os.remove(path)
        if mode>1 do testing.expect(t,os.write_entire_file(path,transmute([]byte)string("set own yes\n"))==nil)
        game_trap(&m,trap_args(10,64,4,i32(mode)))
        id:=words[1]
        testing.expect(t,id!=0 && e.errors.pending==.None)
        testing.expect(t,game_trap(&m,trap_args(45,id,-1000,0))== -1)
        if mode==1 do game_trap(&m,trap_args(45,id,0,2))
        game_trap(&m,trap_args(12,8,9,id))
        game_trap(&m,trap_args(13,id))
        testing.expect(t,e.errors.pending==.None)
        data,read_err:=os.read_entire_file(path,context.allocator)
        defer delete(data)
        want:=mode==1 ? files.MODULE_MARK+"secret 1\n" : files.MODULE_MARK+"set own yes\nsecret 1\n"
        testing.expect(t,read_err==nil && string(data)==want)
        c.add(con,"exec rules\n")
        testing.expect(t,c.execute(con)==.None && secret.value=="0")
    }
    testing.expect(t,os.write_entire_file(path,transmute([]byte)string("secret 1\n"))==nil)
    c.add(con,"exec rules\n")
    testing.expect(t,c.execute(con)==.None && secret.value=="1")
}
