// SPDX-License-Identifier: GPL-2.0-or-later
#+build linux
package damage

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:strings"
import "core:sys/posix"
import "../../src/client"
import c "../../src/console"
import "../../src/play"
import p "../../src/protocol"

// A running local match with the stock modules, plus messages a hostile
// server could send: any encodable field value and any command text.
game:^play.Program

SAYS := [?]string{"cs %d \"%s\"","cs %d \"%s\"","cs 1 \"\\sv_serverid\\%d\\%s\"","cs 0 \"\\mapname\\%s\\sv_maxclients\\%d\"",
    "bcs0 %d \"%s\"","cp \"%s\"","print \"%s\"","chat \"%s\"","tchat \"%s\"","vchat 0 %d %d %s",
    "vtell 0 %d %d %s","scores %d %d %d %d %d %d %d","tinfo %d %d %d %d %d %d","map_restart","remapShader %s textures/base_wall/c_met5_2 %d",
    "loaddefered","%s %d %s","\"%s","postgame %d %d %d","cs 5%d \"n\\%s\\t\\%d\\model\\%s\\hmodel\\%s\\c1\\%d\"",
    "cs 32 \"%s\"","cs 3%d \"models/%s\"","cs 28%d \"sound/%s\"","cs 27 \"%d\"","cs 20 \"%s\""}

setup :: proc()->bool {
    p1:=new(play.Program)
    home:=fmt.aprintf("%s/damage-home-%d",os.get_env("TMPDIR",context.allocator)!="" ? os.get_env("TMPDIR",context.allocator) : "/tmp",posix.getpid())
    dir:=strings.concatenate({home,"/baseq3"})
    if !play.prepare_home(dir) do return false
    if os.write_entire_file(strings.concatenate({dir,"/q3key"}),[]byte{})!=nil do return false
    p1.log=proc(s:string){ if strings.has_prefix(s,"ERROR:") do fmt.eprint(s) }
    if play.display(p1,false)!=.None do return false
    level:=rand.choice([]string{"q3dm1","q3tourney2","q3dm7"})
    args:=[]string{"+set","fs_basepath",os.args[4],"+set","net_ip","127.0.0.1","+set","net_port","0","+set","g_log","",
        "+set","com_introplayed","1","+set","sv_maxclients","8","+devmap",level,"+addbot","sarge","4"}
    if play.init(p1,args,home,{})!=.None do return false
    for _ in 0..<80 {
        if play.frame(p1,50)!=.None do return false
        if p1.client.state==.Active do break
    }
    if p1.client.state!=.Active do return false
    for _ in 0..<20 do play.frame(p1,50)
    game=p1
    return true
}

// Overwrite whole 32-bit fields. The encoder then trims them to wire width.
spoil :: proc(state:rawptr,size,edits:int,first:=0) {
    w:=(cast([^]i32)state)[:size/4]
    for _ in 0..<edits do w[first+rand.int_max(len(w)-first)]=rand.int_max(3)==0 ? transmute(i32)rand.float32_range(-70000,70000) : number()
}

hostile :: proc() {
    cl:=&game.client
    data:[p.MAX_MESSAGE]byte
    m:=p.Message{data=data[:p.MAX_MESSAGE-64]}
    p.write_bits(&m,cl.ack,32)
    for i in 0..<rand.int_max(3) {
        p.write_bits(&m,5,8)
        p.write_bits(&m,cl.server_seq+1+i32(i),32)
        text:=say(SAYS[:])
        // Mostly a valid slot: an invalid one only ends the match.
        if rand.int_max(40)!=0 {
            for op in ([]string{"cs ","bcs0 "}) {
                if !strings.has_prefix(text,op) do continue
                rest:=text[len(op):]
                if j:=strings.index_byte(rest,' ');j>=0 do text=fmt.aprintf("%s%d%s",op,rand.int_max(2)==0 ? rand.int_max(60) : rand.int_max(1024),rest[j:])
            }
        }
        p.write_string(&m,text[:min(len(text),1000)])
    }
    if s:=cl.latest;s!=nil && rand.int_max(4)!=0 {
        p.write_bits(&m,7,8)
        p.write_bits(&m,rand.int_max(40)==0 ? number() : s.time+1,32)
        p.write_bits(&m,0,8)
        p.write_bits(&m,s.flags~(rand.int_max(20)==0 ? 4 : 0),8)
        p.write_bits(&m,32,8)
        for _ in 0..<32 do p.write_bits(&m,rand.int_max(2)==0 ? 0 : i32(rand.uint32()&255),8)
        ps:=s.ps
        if rand.int_max(4)==0 do spoil(&ps,size_of(ps),1+rand.int_max(3))
        p.write_player(&m,nil,&ps)
        many:=rand.int_max(12)==0
        j:=0
        for num in i32(0)..<1023 {
            e:p.Entity
            have:=j<s.count && s.entities[j].number==num
            if have { e=s.entities[j]; j+=1 }
            else if many ? rand.int_max(4)!=0 : rand.int_max(200)!=0 { continue }
            else if s.count>0 { e=s.entities[rand.int_max(s.count)]; e.eType=i32(rand.int_max(14)) }
            if rand.int_max(6)==0 do spoil(&e,size_of(e),1+rand.int_max(3),1)
            e.number=num
            p.write_entity(&m,&cl.baseline[num],&e,true)
        }
        p.write_bits(&m,1023,10)
    }
    p.write_bits(&m,8,8)
    body:=data[:p.size(&m)]
    if len(body)>4 && rand.int_max(10)==0 do body[4+rand.int_max(len(body)-4)]~=byte(1<<uint(rand.int_max(8)))
    if client.parse(cl,cl.message+1,body) do passed^+=1
}

// False once the match has ended. An error that drops to the menu is a
// valid answer to bad data, and the next case starts a fresh match.
engine :: proc()->bool {
    if game==nil && !setup() { fmt.eprintln("no match"); os.exit(3) }
    hostile()
    for _ in 0..<2 {
        if play.frame(game,1+rand.int_max(60))!=.None || game.client.state!=.Active do return false
    }
    if rand.int_max(60)==0 do c.add(&game.shell.console,"vid_restart\n")
    return true
}
