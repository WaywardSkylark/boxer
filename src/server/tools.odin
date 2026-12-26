// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:fmt"
import "core:strings"
import c "../console"
import "../files"
import "../vm"
import "../core"
import p "../protocol"

tool_names := [?]string{"meminfo","zonelog","hunklog","hunksmalllog","vminfo","vmprofile","fdir","sectorlist","changeVectors"}

dedicated_tool :: proc(con:^c.Console,args:[]string)->core.Kind {
    s:=cast(^Server)con.host
    tools(s,con,args,s.fs)
    return .None
}

sectors :: proc(s:^Server,con:^c.Console) {
    counts:[64]int
    if g:=s.program; g!=nil {
        for link in g.links {
            if link.sector>0 && link.sector<=len(counts) do counts[link.sector-1]+=1
        }
    }
    for n,i in counts do c.say(con,"sector %d: %d entities\n",i,n)
}

changes :: proc(s:^Server,con:^c.Console) {
    counts:[256]int
    for &cl in s.clients {
        if cl.state<.Primed || len(cl.history)!=32 do continue
        for &current in cl.history {
            if current.sequence<=1 do continue
            prior:=&cl.history[(current.sequence-1)&31]
            if prior.sequence!=current.sequence-1 do continue
            j:=0
            for &ent in current.entities[:current.count] {
                for j<prior.count && prior.entities[j].number<ent.number do j+=1
                if j<prior.count && prior.entities[j].number==ent.number do p.count_changes(&prior.entities[j],&ent,&counts)
            }
        }
    }
    for n,i in counts { if n>0 do c.say(con,"%d used %d\n",i,n) }
}

Images :: [3]^vm.Module
NAMES :: [3]string{"qagame","cgame","ui"}

machines :: proc(con:^c.Console,images:Images,profile:bool) {
    names:=NAMES
    if !profile do c.say(con,"Registered virtual machines:\n")
    for m,i in images {
        if m==nil || len(m.code)==0 do continue
        if !profile {
            c.say(con,"%s : %s\n",names[i],m.native.entry!=nil ? "compiled on load" : "interpreted")
            c.say(con,"    code length : %7d\n",len(m.code)*size_of(vm.Instruction))
            c.say(con,"    table length: %7d\n",len(m.native.offsets)*4)
            c.say(con,"    data length : %7d\n",len(m.memory))
            if len(m.native.pages)>0 do c.say(con,"    native bytes: %7d\n",len(m.native.pages))
            continue
        }
        total:u64
        for n in m.profile do total+=n
        if total==0 do continue
        for n,k in m.profile {
            if n!=0 do c.say(con,"%2d%% %9d %s vmMain(%d)\n",100*n/total,n,names[i],k)
        }
        c.say(con,"    %9d total\n",total)
        m.profile={}
    }
}

memory_report :: proc(s:^Server,con:^c.Console,cmd:string,fs:^files.System,images:Images,client:^core.Engine) {
    b:=strings.builder_make()
    defer strings.builder_destroy(&b)
    for e,i in ([2]^core.Engine{s.engine,client}) {
        if e==nil do continue
        h:=&e.hunk
        fmt.sbprintf(&b,"%s arena: %d bytes reserved, %d permanent, %d temporary\n",
            i==0 ? "server" : "client",len(h.data),h.ends[0].permanent+h.ends[1].permanent,
            h.ends[0].temp+h.ends[1].temp-h.ends[0].permanent-h.ends[1].permanent)
        if c.same(cmd,"hunklog") {
            for bank,j in h.ends do fmt.sbprintf(&b,"  bank %d: mark %d peak %d\n",j,bank.mark,bank.peak)
        }
    }
    if !c.same(cmd,"hunksmalllog") {
        fmt.sbprintf(&b,"Server BSP: %d bytes, client slots: %d bytes\n",len(s.bsp.data),len(s.clients)*size_of(Client))
        names:=NAMES
        for m,i in images {
            if m!=nil do fmt.sbprintf(&b,"%s: %d data, %d decoded code, %d native bytes\n",names[i],len(m.memory),len(m.code)*size_of(vm.Instruction),len(m.native.pages))
        }
        if fs!=nil do fmt.sbprintf(&b,"%d mounted paths, %d borrowed files\n",len(fs.mounts),fs.borrows)
    }
    text:=strings.to_string(b)
    c.say(con,"%s",text)
    if c.same(cmd,"meminfo") || fs==nil || fs.home=="" do return
    game:="baseq3"
    if v:=c.find(con,"fs_game"); v!=nil && v.value!="" do game=v.value
    path:=fmt.tprintf("%s/qconsole.log",game)
    writer:=files.open_append(fs,path)
    if writer!=nil {
        written:=files.append_bytes(writer,transmute([]byte)text)
        if files.close_append(writer) && written do return
    }
    c.say(con,"Could not write qconsole.log\n")
}

tools :: proc(s:^Server,con:^c.Console,args:[]string,fs:^files.System,cg:^vm.Module=nil,ui:^vm.Module=nil,client:^core.Engine=nil) {
    cmd:=args[0]
    images:=Images{nil,cg,ui}
    if s.program!=nil do images[0]=&s.program.module
    switch {
    case c.same(cmd,"sectorlist"): sectors(s,con)
    case c.same(cmd,"changeVectors"): changes(s,con)
    case c.same(cmd,"fdir"):
        if len(args)<2 { c.say(con,"usage: fdir <filter>\nexample: fdir *q3dm*.bsp\n"); return }
        if fs==nil do return
        c.say(con,"---------------\n")
        names:=files.filtered(fs,args[1])
        defer files.free_list(names)
        for name in names do c.say(con,"%s\n",name)
        c.say(con,"%d files listed\n",len(names))
    case c.same(cmd,"vminfo"),c.same(cmd,"vmprofile"): machines(con,images,c.same(cmd,"vmprofile"))
    case: memory_report(s,con,cmd,fs,images,client)
    }
}
