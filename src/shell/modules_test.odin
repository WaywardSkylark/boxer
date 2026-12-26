// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:testing"
import "core:time"
import c "../console"
import "../client"
import net "../net"
import p "../protocol"
import "../core"
import "../files"
import "../vm"
import "../render/api"

fake :: proc(h:^Modules,ui:bool,mem:[]byte) -> ^vm.Module {
    m:=ui ? &h.ui.image : &h.cg.image
    m^=vm.Module{runtime=&h.runtime,user=h,mask=len(mem)-1,memory=mem}
    return m
}

@(test)
guest_ranges :: proc(t:^testing.T) {
    e:core.Engine
    h:=new(Modules)
    defer free(h)
    s:=new(Shell)
    defer free(s)
    fs:files.System
    testing.expect(t,init(s,&e.errors)==.None)
    defer destroy(s)
    attach(h,s,&e,&fs,{})
    defer shutdown(h)
    buf:[4096]byte
    buf[4095]='X'
    m:=fake(h,false,buf[:])
    for args in ([][5]i32{
        {0,4095,0,0,0}, // unterminated
        {41,3,0,0,0}, // entity alignment
        {44,4000,0,0,0}, // refdef crosses end
        {87,0,0x7fffffff,4,0x7fffffff},
        {42,0,-1,4,0},
        {28,4092,0,0,0},
        {4,4000,0,0,0},
        {8,0,4000,-1,0},
        {100,4092,0,5,0},
        {101,16,0,1,0},
        {11,4,-1,3,0},
        {62_000,0,0,0,0},
    }) {
        a:[16]i32
        for v,i in args do a[i]=v
        trap(m,a)
        testing.expect(t,e.errors.pending==.Drop)
        e.errors={}
    }
    ui:=fake(h,true,buf[:])
    a:[16]i32
    a[0],a[1],a[2]=42,4095,2
    trap(ui,a)
    testing.expect(t,e.errors.pending==.Drop)
    e.errors={}
}

@(test)
guest_state :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Shell)
    defer free(s)
    h:=new(Modules)
    defer free(h)
    cl:=new(client.Client)
    defer free(cl)
    s.connection=cl
    testing.expect(t,init(s,&e.errors)==.None)
    defer destroy(s)
    attach(h,s,&e,nil,{})
    defer shutdown(h)
    data:=make([]byte,65536)
    defer delete(data)
    m:=fake(h,false,data)
    cl.config[5]="example"
    cl.latest=&cl.snapshots[7]
    cl.latest^={seq=7,valid=true,time=50,command=4,count=1}
    cl.latest.entities[0].number=12
    a:[16]i32
    a[0],a[1]=50,16
    trap(m,a)
    state:=typed(data[16:],Game_State)
    testing.expect(t,state.offsets[5]==1 && state.count==9 && string(state.data[1:8])=="example")
    a[0],a[1],a[2]=52,7,16
    testing.expect(t,trap(m,a)==1)
    snap:=typed(data[16:],Snapshot)
    testing.expect(t,snap.time==50 && snap.sequence==4 && snap.entities[0].number==12)
    cl.parsed=8192
    testing.expect(t,trap(m,a)==0)
    a[0],a[1],a[2]=56,3,transmute(i32)f32(0.5)
    trap(m,a)
    testing.expect(t,s.zoom==0.5 && s.weapon==3)
    h.media.render.register_model=proc(_:rawptr,name:string)->(api.Handle,core.Kind) {
        return name=="asset" ? 9 : 0,.None
    }
    copy(data[16:],"asset\x00")
    a[0],a[1]=37,16
    testing.expect(t,trap(m,a)==9)
    ui:=fake(h,true,data)
    copy(data[32:],"127.0.0.1\x00")
    a[0],a[1],a[2],a[3]=73,3,16,32
    testing.expect(t,trap(ui,a)==1 && trap(ui,a)==0)
    a[0]=65
    testing.expect(t,trap(ui,a)==1)
    a[0],a[2],a[3]=68,0,0
    trap(ui,a)
    a[0]=84
    testing.expect(t,trap(ui,a)==0 && e.errors.pending==.None)
}

@(test)
module_clock :: proc(t:^testing.T) {
    h:=new(Modules)
    defer free(h)
    s:=new(Shell)
    defer free(s)
    h.shell=s
    h.started_at=time.tick_add(time.tick_now(),-time.Second)
    s.realtime=17
    for m in ([2]^vm.Module{&h.ui.image,&h.cg.image}) {
        h.replay_clock=false
        ms,err:=dispatch(h,m,{0=2})
        testing.expect(t,err==.None && ms>=1000)
        h.replay_clock=true
        stamp,kind:=dispatch(h,m,{0=2})
        testing.expect(t,kind==.None && stamp==17)
    }
}

@(test)
ordered_config_updates :: proc(t:^testing.T) {
    cl:=new(client.Client)
    defer free(cl)
    h:=new(Modules)
    defer free(h)
    s:=new(Shell)
    defer free(s)
    s.connection,h.shell=cl,s
    cl.defer_config=true
    buf:[512]byte
    m:=p.Message{data=buf[:]}
    p.write_bits(&m,0,32)
    for line,i in ([]string{`cs 6 "1"`,`bcs0 6 "a"`,`bcs1 6 "b"`,`bcs2 6 "c"`,`cs 6 "2"`}) {
        p.write_bits(&m,5,8)
        p.write_bits(&m,i32(i+1),32)
        p.write_string(&m,line)
    }
    p.write_bits(&m,8,8)
    testing.expect(t,client.parse(cl,1,buf[:p.size(&m)]) && cl.config[6]=="")
    for value,i in ([]string{"1","1","1","abc","2"}) {
        ok,err:=server_command(h,i32(i+1))
        testing.expect(t,err==.None && cl.config[6]==value)
        testing.expect(t,ok==i32(i!=1 && i!=2))
        if ok!=0 do testing.expect(t,arg(h,2)==value)
    }
}

@(test)
graphics_mode_roundtrip :: proc(t:^testing.T) {
    e:core.Engine
    h:=new(Modules)
    defer free(h)
    s:=new(Shell)
    defer free(s)
    fs:files.System
    testing.expect(t,init(s,&e.errors)==.None)
    defer destroy(s)
    attach(h,s,&e,&fs,{})
    defer shutdown(h)
    buf:[256]byte
    m:=fake(h,true,buf[:])
    copy(buf[8:],transmute([]byte)string("r_mode"))
    con:=&s.console
    c.get(con,"r_mode","-2",c.ARCHIVE|c.LATCH)
    read:=[16]i32{0=4,1=8}
    bits,_:=dispatch(h,m,read)
    testing.expect(t,transmute(f32)bits== -2) // Mod UI sees the engine value.
    h.ui.stock_modes=true
    bits,_=dispatch(h,m,read)
    selected:=transmute(f32)bits
    if selected<0 do selected=3 // GraphicsOptions_SetMenuItems
    dispatch(h,m,{0=6,1=8,2=transmute(i32)selected})
    testing.expect(t,value(s,"r_mode")== -2)
    fixed:f32=3
    dispatch(h,m,{0=6,1=8,2=transmute(i32)fixed})
    testing.expect(t,value(s,"r_mode")==3)
    bits,_=dispatch(h,m,read)
    testing.expect(t,transmute(f32)bits==3)
}

@(test)
stock_pad_slots :: proc(t:^testing.T) {
    e:core.Engine
    h:=new(Modules)
    defer free(h)
    s:=new(Shell)
    defer free(s)
    fs:files.System
    testing.expect(t,init(s,&e.errors)==.None)
    defer destroy(s)
    attach(h,s,&e,&fs,{})
    defer shutdown(h)
    buf:[256]byte
    m:=fake(h,true,buf[:])
    testing.expect(t,key_number("JOY1")==JOY_FIRST && key_number("PAD0_A")==PAD_FIRST)
    rt:=key_number("PAD0_RIGHTTRIGGER")
    bind_key(s,rt,"+attack")
    for i in 0..<31 do bind_key(s,JOY_FIRST+i,"+forward")
    read:=[16]i32{0=34,1=0,2=8,3=64}
    dispatch(h,m,read)
    testing.expect(t,menu_key(h,rt)==rt)
    h.ui.stock_modes=true
    dispatch(h,m,read)
    slot:=menu_key(h,rt)
    testing.expect(t,slot==JOY_FIRST+31 && menu_key(h,PAD_FIRST)==PAD_FIRST)
    for i in 0..<31 do testing.expect(t,engine_key(h,JOY_FIRST+i)==JOY_FIRST+i)
    read[1]=i32(slot)
    dispatch(h,m,read)
    testing.expect(t,c.c_text(string(buf[8:]))=="+attack")
    s.down[rt]=true
    down,_:=dispatch(h,m,{0=36,1=i32(slot)})
    testing.expect(t,down==1)
    h.ui.stock_modes=false
    dispatch(h,m,read)
    testing.expect(t,c.c_text(string(buf[8:]))=="" && menu_key(h,rt)==rt)
    testing.expect(t,engine_key(h,slot)==slot)
    h.ui.stock_modes=true
    bind_key(s,slot,"+back")
    dispatch(h,m,{0=35,1=i32(slot),2=8})
    testing.expect(t,s.bindings[slot]=="+back" && s.bindings[rt]=="+attack")
}

@(test)
local_thumbnail_only :: proc(t:^testing.T) {
    s:=new(Shell)
    defer free(s)
    e:core.Errors
    init(s,&e)
    defer destroy(s)
    h:=new(Modules)
    defer free(h)
    h.shell=s
    cl:=new(client.Client)
    defer free(cl)
    s.connection=cl
    cl.server_seq=1
    client.set(&cl.incoming[1],"clientLevelShot")
    c.set(&s.console,"sv_running","1",.Engine)
    cl.peer,_=net.parse("127.0.0.1")
    ok,err:=server_command(h,1)
    testing.expect(t,ok==0 && err==.None && s.console.used==0)
    cl.peer,cl.playback={},true
    ok,err=server_command(h,1)
    testing.expect(t,ok==0 && err==.None && s.console.used==0)
    cl.playback=false
    ok,err=server_command(h,1)
    testing.expect(t,ok==1 && err==.None && string(s.console.queue[:s.console.used])=="wait ; wait ; wait ; wait ; screenshot levelshot\n")
}
