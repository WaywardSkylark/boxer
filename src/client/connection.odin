// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package client

import p "../protocol"
import net "../net"
import "../files"
import c "../console"
import "core:fmt"
import "core:mem"
import "core:strings"

State :: enum { Offline, Challenging, Connecting, Connected, Primed, Active }
Send :: #type proc(host:rawptr, to:net.Address, data:[]byte)
Line :: struct { bytes:[1024]byte, n:int }
text :: proc(l:^Line)->string { return string(l.bytes[:l.n]) }
set :: proc(l:^Line,s:string) { l.n=copy(l.bytes[:],s) }

// Allocate once at a stable address. All receive buffers and histories belong
// to the connection. The sender must consume each datagram before returning.
Client :: struct {
    state:State,
    download:Download,
    generation:int,
    host:rawptr,
    send:Send,
    fs:^files.System,
    voice:^Voice,
    peer:net.Address,
    info,reason:Line,
    channel:p.Channel,
    fragments:[p.MAX_MESSAGE]byte,
    retry,last,timeout:int,
    strikes:int,
    nonce,protocol,legacy_protocol:i32,
    gamename:Line,
    seq,ack,message,server_seq:i32,
    outgoing,incoming:[64]Line,
    id,feed,number:i32,
    defer_config:bool, // cgame consumes config changes in reliable command order
    config:[1024]string,
    storage:[2][16000]byte,
    bank,used:int,
    big:[8192]byte,
    big_index,big_len:int,
    baseline:[1024]p.Entity,
    snapshots:[32]Snapshot,
    latest:^Snapshot,
    parsed:i64,
    cmds:[64]p.Command,
    cmd_num:int,
    sent:[32]int,
    waiting,playback:bool,
    recording:^Recorder,
    demo_status:Demo_Status,
}

begin :: proc(cl:^Client,peer:net.Address,info:string,qport:u16,nonce:i32,now:int,protocol:i32=71,gamename:string="Quake3Arena",legacy_protocol:i32=68)->bool {
    if len(gamename)>128 || strings.contains_any(gamename," \n\r\x00") do return false
    if len(info)>930 || strings.contains_any(info,"\";\n\r\x00") do return false
    // The peer and info may point into the previous connection during reconnect.
    if cl.recording!=nil do stop_recording(cl)
    saved,game:Line
    set(&game,gamename)
    set(&saved,info)
    send,host,fs,voice,address:=cl.send,cl.host,cl.fs,cl.voice,peer
    cancel_download(cl)
    mem.zero(cl,size_of(Client))
    cl.send,cl.host,cl.fs,cl.voice=send,host,fs,voice
    cl.protocol,cl.gamename,cl.legacy_protocol=protocol,game,legacy_protocol
    cl.state,cl.peer,cl.info,cl.nonce=.Challenging,address,saved,nonce
    cl.channel=p.Channel{client=true,legacy=protocol==68,qport=qport,outgoing=1,storage=cl.fragments[:]}
    cl.retry,cl.last,cl.timeout=now,now,200000
    return true
}

reconnect :: proc(cl:^Client,nonce:i32,now:int)->bool {
    return begin(cl,cl.peer,text(&cl.info),cl.channel.qport,nonce,now,cl.protocol,text(&cl.gamename),cl.legacy_protocol)
}

emit :: proc(cl:^Client,data:[]byte) {
    if cl.send!=nil && len(data)>0 do cl.send(cl.host,cl.peer,data)
}

tick :: proc(cl:^Client,now:int) {
    if cl.state==.Offline || cl.playback do return
    if cl.state>=.Connected {
        if now-cl.last>cl.timeout {
            cl.strikes+=1
            if cl.strikes>5 do disconnect(cl,"Server connection timed out.")
        } else { cl.strikes=0 }
        return
    }
    if now<cl.retry do return
    cl.retry=now+3000
    buf:[p.MAX_PACKET]byte
    line:[1024]byte
    if cl.state==.Challenging {
        emit(cl,net.packet(buf[:],fmt.bprintf(line[:],"getchallenge %d %s",cl.nonce,text(&cl.gamename))))
        return
    }
    info:=fmt.bprintf(line[:],"connect \"\\challenge\\%d\\qport\\%d\\protocol\\%d%s\"",cl.channel.challenge,cl.channel.qport,cl.channel.legacy ? 68 : cl.protocol,text(&cl.info))
    net.packet(buf[:],"connect ")
    tree:p.Adaptive
    tail,ok:=p.compress(&tree,transmute([]byte)info[8:],buf[12:])
    // Very short userinfo can exceed the original adaptive encoder's
    // bit budget. A trailing run of spaces outside the closing quote is
    // ignored by the server tokenizer and allows the prefix to fit.
    if !ok {
        n:=len(info)
        for n<len(line) && !ok {
            for _ in 0..<min(32,len(line)-n) { line[n]=' '; n+=1 }
            tail,ok=p.compress(&tree,line[8:n],buf[12:])
        }
    }
    if ok { emit(cl,buf[:12+len(tail)]) }
    else { disconnect(cl,"Cannot encode userinfo") }
}

queue :: proc(cl:^Client,line:string)->bool {
    if cl.seq-cl.ack>=64 || cl.seq==0x7fffffff || len(line)>=1024 do return false
    cl.seq+=1
    set(&cl.outgoing[cl.seq&63],line)
    return true
}

// Call after the game and UI have referenced their files.
send_pure :: proc(cl:^Client)->bool {
    if cl.fs==nil || cl.state<.Primed || cl.playback do return false
    sums:=files.pak_list(cl.fs,.Referenced_Pure)
    defer delete(sums)
    buf:[8256]byte
    return queue(cl,fmt.bprintf(buf[:],"cp %d %s",cl.id,sums))
}

push :: proc(cl:^Client,cmd:p.Command) {
    cl.cmd_num+=1
    cl.cmds[cl.cmd_num&63]=cmd
}

write_packet :: proc(cl:^Client,dup:=1,no_delta:=false)->bool {
    if cl.state<.Connected || cl.playback do return false
    data:[p.MAX_MESSAGE]byte
    m:=p.Message{data=data[:]}
    p.write_bits(&m,cl.id,32)
    p.write_bits(&m,cl.message,32)
    p.write_bits(&m,cl.server_seq,32)
    for i in int(cl.ack)+1..=int(cl.seq) {
        p.write_bits(&m,4,8)
        p.write_bits(&m,i32(i),32)
        p.write_string(&m,text(&cl.outgoing[i&63]))
    }
    write_voice(cl,&m)
    seq:=int(cl.channel.outgoing)
    count:=min(32,cl.cmd_num-cl.sent[(seq-1-clamp(dup,0,5))&31])
    if count>0 {
        full:=no_delta || cl.latest==nil || cl.waiting || cl.message!=cl.latest.seq
        p.write_bits(&m,full ? 3 : 2,8)
        p.write_bits(&m,i32(count),8)
        key:=cl.feed ~ cl.message ~ p.hash_key(text(&cl.incoming[cl.server_seq&63]),32)
        last:p.Command
        for i in cl.cmd_num-count+1..=cl.cmd_num {
            cmd:=cl.cmds[i&63]
            p.write_command(&m,key,last,cmd)
            last=cmd
        }
    }
    if !p.write_bits(&m,5,8) do return false
    if cl.channel.legacy {
        p.legacy_message(data[:p.size(&m)],12,cl.channel.challenge~cl.id~cl.message,text(&cl.incoming[cl.server_seq&63]))
    }
    log:=diagnostics(cl)
    if log!=nil && log.debug.send!=0 {
        if count>0 do c.say(log,"(%d)",count)
        c.say(log,"%d ",p.size(&m))
    }
    cl.sent[seq&31]=cl.cmd_num
    buf:[p.MAX_PACKET]byte
    for {
        packet,status:=p.transmit(&cl.channel,data[:p.size(&m)],buf[:])
        if status==.Rejected do return false
        if log!=nil && log.debug.packets!=0 do net.packet_log(log,&cl.channel,packet,true,status,cl.peer)
        emit(cl,packet)
        if status==.Complete do return true
    }
}

disconnect :: proc(cl:^Client,reason:string) {
    if cl.recording!=nil do stop_recording(cl)
    if cl.state>=.Connected && !cl.playback && queue(cl,"disconnect") {
        for _ in 0..<3 do write_packet(cl)
    }
    cancel_download(cl)
    cl.state=.Offline
    set(&cl.reason,reason)
    if cl.fs!=nil do files.set_pure(cl.fs,nil)
}

packet :: proc(cl:^Client,from:net.Address,data:[]byte,now:int)->bool {
    if cl.playback || cl.state==.Offline || from!=cl.peer || len(data)<4 do return false
    if string(data[:4])=="\xff\xff\xff\xff" {
        argv:[8]string
        args:=c.tokenize(string(data[4:]),argv[:])
        if len(args)==0 do return false
        if args[0]=="connectResponse" && cl.state==.Connecting && cl.channel.legacy && len(args)==1 {
            cl.state,cl.last=.Connected,now
            return true
        }
        if len(args)<2 do return false
        value:=c.integer(args[1])
        if args[0]=="challengeResponse" && cl.state==.Challenging {
            // Original servers omit the echo and protocol. The peer was
            // checked above. A modern response must echo our nonce.
            ver:=len(args)>=4 ? c.integer(args[3]) : i32(68)
            legacy:=(ver==68 && cl.legacy_protocol==68) || (cl.protocol==68 && (ver==68 || ver==71))
            if !legacy && (ver!=cl.protocol || len(args)<4) do return false
            if len(args)>=4 && c.integer(args[2])!=cl.nonce do return false
            cl.channel.legacy=legacy
            cl.channel.challenge=value
            cl.state,cl.retry=.Connecting,now
            return true
        }
        if args[0]=="connectResponse" && cl.state==.Connecting && value==cl.channel.challenge {
            cl.state,cl.last=.Connected,now
            return true
        }
        if args[0]=="print" {
            // Drop the command and its separator, preserving the message body.
            set(&cl.reason,strings.trim_left(string(data[9:])," \t\r\n"))
        }
        return false
    }
    if cl.state<.Connected do return false
    payload,status:=p.receive(&cl.channel,data)
    if log:=diagnostics(cl); log!=nil && (log.debug.packets!=0 || log.debug.drop!=0) {
        net.packet_log(log,&cl.channel,data,false,status,from)
    }
    if status!=.Complete do return false
    if cl.channel.legacy {
        m:=p.Message{data=payload}
        ack,ok:=p.read_bits(&m,32)
        if !ok || ack<0 || ack>cl.seq do return false
        p.legacy_message(payload,4,cl.channel.challenge~cl.channel.incoming,text(&cl.outgoing[ack&63]))
    }
    cl.last=now
    if !parse(cl,cl.channel.incoming,payload) {
        disconnect(cl,"Malformed server message")
        return false
    }
    if cl.recording!=nil && !cl.waiting {
        if !record_message(cl.recording,cl.message,payload) do cl.recording=nil
    }
    if cl.recording!=nil && cl.state==.Offline do stop_recording(cl)
    return true
}

diagnostics :: proc(cl:^Client)->^c.Console {
    return cl.fs==nil ? nil : cl.fs.console
}
