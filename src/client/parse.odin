// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package client

import p "../protocol"
import "../files"
import c "../console"
import "core:strings"

Snapshot :: struct {
    seq,delta,time,flags,command:i32,
    first:i64,
    areas:[32]byte,
    area_count,count:int,
    ps:p.Player,
    entities:[256]p.Entity,
    valid:bool,
}

read :: proc(m:^p.Message,n:int)->i32 {
    x,_:=p.read_bits(m,n)
    return x
}

field :: proc(info,key:string)->string {
    rest:=strings.trim_prefix(info,"\\")
    for len(rest)>0 {
        k,v:=split_pair(rest,"\\")
        value,tail:=split_pair(v,"\\")
        if c.same(k,key) do return value
        rest=tail
    }
    return ""
}

system_info :: proc(cl:^Client,restart:bool) {
    info:=cl.config[1]
    cl.id=c.integer(field(info,"sv_serverid"))
    if cl.fs==nil || cl.playback do return
    sums:[4096]i32
    n:=0
    rest:=field(info,"sv_paks")
    for len(rest)>0 && n<len(sums) {
        v,tail:=split_pair(rest," ")
        if v!="" { sums[n]=c.integer(v); n+=1 }
        rest=tail
    }
    if restart { files.restart(cl.fs,cl.feed,sums[:n]) }
    else { files.set_pure(cl.fs,sums[:n]) }
}

gamestate :: proc(cl:^Client,m:^p.Message)->bool {
    cl.server_seq=read(m,32)
    if cl.server_seq<0 do return false
    cl.config={}
    cl.used=1
    cl.baseline={}
    cl.latest=nil
    cl.parsed,cl.cmd_num,cl.big_len=0,0,0
    cl.sent={}
    for &s in cl.snapshots do s.valid=false
    for !m.failed {
        op:=read(m,8)
        if op==8 do break
        if op==3 {
            i:=read(m,16)
            if i<0 || i>=len(cl.config) || cl.used>=16000 do return false
            dst:=cl.storage[cl.bank][cl.used:]
            v,ok:=p.read_string(m,dst[:min(8191,len(dst)-1)])
            if !ok do return false
            cl.config[i]=v
            cl.used+=len(v)+1
        } else if op==4 {
            i:=read(m,10)
            if i<0 || i>=1023 do return false
            cl.baseline[i],_=p.read_entity(m,nil,i)
        } else { return false }
    }
    cl.number=read(m,32)
    cl.feed=read(m,32)
    if m.failed do return false
    system_info(cl,true)
    cl.generation+=1
    cl.state=.Primed
    return true
}

// Repack into the other bank so a replacement can grow without leaving holes.
change :: proc(cl:^Client,index:int,value:string)->bool {
    n:=1
    for s,i in cl.config {
        v:=i==index ? value : s
        if v!="" do n+=len(v)+1
    }
    if n>16000 do return false
    cl.bank=1-cl.bank
    cl.used=1
    for &s,i in cl.config {
        v:=i==index ? value : s
        if v=="" { s=""; continue }
        dst:=cl.storage[cl.bank][cl.used:cl.used+len(v)]
        copy(dst,v)
        s=string(dst)
        cl.used+=len(v)+1
    }
    if index==1 do system_info(cl,false)
    return true
}

server_command :: proc(cl:^Client,m:^p.Message)->bool {
    seq:=read(m,32)
    buf:[1023]byte
    line,ok:=p.read_string(m,buf[:])
    if !ok || seq<0 do return false
    if seq<=cl.server_seq do return true
    cl.server_seq=seq
    set(&cl.incoming[seq&63],line)
    argv:[8]string
    args:=c.tokenize(line,argv[:])
    if len(args)==0 do return true
    op:=args[0]
    if op=="disconnect" {
        cl.state=.Offline
        set(&cl.reason,len(args)>1 ? args[1] : "Disconnected")
        return true
    }
    if cl.defer_config do return true
    return apply_config(cl,args)
}

// Standalone clients apply changes at receive time. With a game module,
// defer even the partial strings until CG_GETSERVERCOMMAND consumes them.
apply_config :: proc(cl:^Client,args:[]string)->bool {
    if len(args)==0 do return true
    op:=args[0]
    if op!="cs" && op!="bcs0" && op!="bcs1" && op!="bcs2" do return true
    if len(args)<2 do return false
    i:=int(c.integer(args[1]))
    if i<0 || i>=len(cl.config) do return false
    v:=len(args)>2 ? args[2] : ""
    if op=="cs" do return change(cl,i,v)
    if op=="bcs0" { cl.big_index=i; cl.big_len=0 }
    else if cl.big_len==0 || cl.big_index!=i { return false }
    if cl.big_len+len(v)>=len(cl.big) do return false
    cl.big_len+=copy(cl.big[cl.big_len:],v)
    if op!="bcs2" do return true
    n:=cl.big_len
    cl.big_len=0
    return change(cl,i,string(cl.big[:n]))
}

add_entity :: proc(s:^Snapshot,e:p.Entity)->bool {
    if e.number==1023 do return true
    if s.count==len(s.entities) do return false
    s.entities[s.count]=e
    s.count+=1
    return true
}

snapshot :: proc(cl:^Client,m:^p.Message)->bool {
    s:=Snapshot{seq=cl.message,command=cl.server_seq,first=cl.parsed}
    s.time=read(m,32)
    back:=read(m,8)
    s.delta=back==0 ? -1 : s.seq-back
    s.flags=read(m,8)
    s.area_count=int(read(m,8))
    if m.failed || s.area_count>len(s.areas) || !p.read_data(m,s.areas[:s.area_count]) do return false
    old:^Snapshot
    n:=0
    usable:=true
    if s.delta>0 {
        old=&cl.snapshots[s.delta&31]
        usable=old.valid && old.seq==s.delta && cl.parsed-old.first<=31*256
        n=old.count
    }
    s.ps,_=p.read_player(m,old==nil ? nil : &old.ps)
    i:=0
    previous:i32= -1
    for {
        num:=read(m,10)
        if m.failed || num<=previous do return false
        previous=num
        for i<n && old.entities[i].number<num {
            if usable && !add_entity(&s,old.entities[i]) do return false
            i+=1
        }
        if num==1023 do break
        base:=&cl.baseline[num]
        if i<n && old.entities[i].number==num { base=&old.entities[i]; i+=1 }
        e,ok:=p.read_entity(m,base,num)
        if !ok || (usable && !add_entity(&s,e)) do return false
    }
    if !usable do return true
    if s.delta<=0 do cl.waiting=false
    for &v in cl.snapshots {
        if v.valid && s.seq-v.seq>=32 do v.valid=false
    }
    s.valid=true
    if log:=diagnostics(cl); log!=nil && log.debug.network==3 {
        c.say(log,"snapshot:%d delta:%d entities:%d\n",s.seq,s.delta,s.count)
    }
    cl.parsed+=i64(s.count)
    cl.latest=&cl.snapshots[s.seq&31]
    cl.latest^=s
    if s.flags&2==0 do cl.state=.Active
    return true
}

// The caller drops the connection on malformed data. Missing delta bases
// are recoverable and cause the next outgoing move to request a full frame.
parse :: proc(cl:^Client,seq:i32,data:[]byte)->bool {
    if len(data)>p.MAX_MESSAGE || seq<0 do return false
    log:=diagnostics(cl)
    verbose:=log!=nil && log.debug.network>=2
    if verbose { c.say(log,"------------------\n") }
    else if log!=nil && log.debug.network==1 do c.say(log,"%d ",len(data))
    m:=p.Message{data=data}
    ack:=read(&m,32)
    if !cl.playback && ack>cl.seq do return false
    cl.ack=ack<cl.seq-64 ? cl.seq : max(0,ack)
    cl.message=seq
    for !m.failed {
        op:=read(&m,8)
        if verbose {
            names:=[?]string{"svc_bad","svc_nop","svc_gamestate","svc_configstring","svc_baseline","svc_serverCommand","svc_download","svc_snapshot","END OF MESSAGE","svc_voipSpeex","svc_voipOpus"}
            if u32(op)<len(names) do c.say(log,"%3d:%s\n",p.size(&m)-1,names[op])
        }
        switch op {
        case 1: continue
        case 2: if !gamestate(cl,&m) do return false
        case 5: if !server_command(cl,&m) do return false
        case 6: if !download_block(cl,&m) do return false
        case 7: if !snapshot(cl,&m) do return false
        case 8: return !m.failed
        case 9,10: if !voice(cl,&m,op==10) do return false
        case: return false
        }
    }
    return false
}

split_pair :: proc(s,sep:string)->(string,string) {
    i:=strings.index(s,sep)
    if i<0 do return s,""
    return s[:i],s[i+len(sep):]
}
