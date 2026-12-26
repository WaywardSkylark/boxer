// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:fmt"
import c "../console"
import "../client"
import "../core"
import p "../protocol"
import "../vm"

Game_State :: struct {
    offsets:[1024]i32,
    data:[16000]byte,
    count:i32,
}
Snapshot :: struct {
    flags,ping,time:i32,
    areas:[32]byte,
    ps:p.Player,
    count:i32,
    entities:[256]p.Entity,
    commands,sequence:i32,
}
UI_State :: struct {
    state,attempts,number:i32,
    name,update,message:[1024]byte,
}

client_state :: proc(h:^Modules,m:^vm.Module,a:[16]i32) -> (result:i32,err:core.Kind) {
    cl:=h.shell.connection
    if a[0]==45 {
        i:=a[1]
        text:=""
        if cl!=nil && i>=0 && i<len(cl.config) do text=cl.config[i]
        return i32(text!=""),put(m,a[2],a[3],text)
    }
    dst:=ptr(m,a[1],UI_State) or_return
    dst^=UI_State{state=1,attempts=h.connect_count}
    copy(dst.name[:1023],h.server_name)
    if cl!=nil {
        states:=[?]i32{1,3,4,5,7,8}
        dst.state=states[cl.state]
        if cl.latest!=nil do dst.number=cl.latest.ps.clientNum
        copy(dst.message[:1023],client.text(&cl.reason))
    }
    return 0,.None
}

server_command :: proc(h:^Modules,n:i32) -> (result:i32,err:core.Kind) {
    cl:=h.shell.connection
    if n<=cl.server_seq-64 {
        if cl.playback do return 0,.None
        return 0,fault(h,"Server command cycled out")
    }
    if n<0 || n>cl.server_seq do return 0,fault(h,"Invalid server command number")
    h.last_command=n
    tokenize(h,client.text(&cl.incoming[n&63]))
    if cl.defer_config && !client.apply_config(cl,h.args) do return 0,fault(h,"Invalid configstring update")
    switch arg(h,0) {
    case "disconnect": return 0,fault(h,"Server disconnected")
    case "bcs0","bcs1": return 0,.None
    case "clientLevelShot":
        s:=h.shell
        if cl.playback || cl.peer.address!=nil || !enabled(s,"sv_running") do return 0,.None
        s.screen.times={}
        set_catcher(s,s.catcher &~ 1)
        c.add(&s.console,"wait ; wait ; wait ; wait ; screenshot levelshot\n")
        return 1,.None
    case "cs","bcs2":
        index:=c.integer(arg(h,1))
        if index<0 || index>=len(cl.config) do return 0,fault(h,"Bad configstring index")
        if arg(h,0)=="bcs2" {
            // The final fragment now completes this command’s value.
            buf:[16384]byte
            tokenize(h,fmt.bprintf(buf[:],"cs %d \"%s\"",index,cl.config[index]))
        }
        if index==1 do system_info(h.shell,cl,false) or_return
    case "map_restart":
        h.shell.screen.times={}
        cl.cmds={}
    }
    return 1,.None
}

// Report the ping when a snapshot arrives. The cgame may first request
// this snapshot several frames later.
received_snapshot :: proc(h:^Modules,snap:^client.Snapshot,ping:i32) {
    h.ping_history[snap.seq&31]={snap.seq,ping,true}
}

snapshot_call :: proc(h:^Modules,m:^vm.Module,a:[16]i32) -> (result:i32,err:core.Kind) {
    cl:=h.shell.connection
    if cl==nil do return 0,fault(h,"Missing client")
    x,y:=a[1],a[2]
    switch a[0] {
    case 50:
        dst:=ptr(m,x,Game_State) or_return
        dst^=Game_State{count=1}
        for val,i in cl.config {
            if val=="" do continue
            if int(dst.count)+len(val)+1>len(dst.data) do return 0,fault(h,"Gamestate overflow")
            dst.offsets[i]=dst.count
            copy(dst.data[dst.count:],val)
            dst.count+=i32(len(val)+1)
        }
    case 51:
        n:=ptr(m,x,i32) or_return
        time:=ptr(m,y,i32) or_return
        n^,time^=0,0
        if cl.latest!=nil do n^,time^=cl.latest.seq,cl.latest.time
    case 52:
        dst:=ptr(m,y,Snapshot) or_return
        if cl.latest==nil do return 0,.None
        if x>cl.latest.seq do return 0,fault(h,"Future snapshot")
        if x<0 || cl.latest.seq-x>=len(cl.snapshots) do return 0,.None
        snap:=&cl.snapshots[x&31]
        if !snap.valid || snap.seq!=x || cl.parsed-snap.first>=8192 do return 0,.None
        dst.flags,dst.ping,dst.time=snap.flags,h.ping,snap.time
        // Demo playback has no outgoing packet history. C measures from time zero.
        if cl.playback do dst.ping=h.shell.realtime
        if p:=h.ping_history[x&31]; p.valid && p.seq==x do dst.ping=p.ping
        dst.areas,dst.ps,dst.count=snap.areas,snap.ps,i32(snap.count)
        copy(dst.entities[:],snap.entities[:snap.count])
        dst.sequence=snap.command
        return 1,.None
    case 53: return server_command(h,x)
    case 54: return i32(cl.cmd_num),.None
    case 55:
        dst:=ptr(m,y,p.Command) or_return
        if int(x)>cl.cmd_num do return 0,fault(h,"Future user command")
        if int(x)<=cl.cmd_num-64 do return 0,.None
        dst^=cl.cmds[x&63]
        return 1,.None
    case 56: h.shell.weapon,h.shell.zoom=u8(x),transmute(f32)y
    }
    return 0,.None
}

#assert(size_of(Snapshot)==53772 && size_of(UI_State)==3084 && size_of(Game_State)==20100)
