// SPDX-License-Identifier: GPL-2.0-or-later
package bots

import "core:testing"

ai_fixture :: proc(host: rawptr,path: string) -> (string,bool) {
    switch path {
    case "character": return `skill 1 { 0 "example" 1 0.25 } skill 4 { 0 "other" 1 1.0 }`,true
    case "weights": return `weight "test" switch(1) { case 2: return 2; case 8: return 14; default: return 1; }
        weight "test" return balance(3,2,5);`,true
    case "invalid": return `weight "bad" switch(256) {}`,true
    case "match.c": return `1 { 0, " has "|" owns ", 1 = (12, 3); }`,true
    case "syn.c": return `1 { [("tool", 1), ("kit", 0)] }`,true
    case "rnd.c": return `A = { "Hi ", 0; } B = { B; }`,true
    case "rchat.c": return `[&female, "help"] = 2 { "OK"; }`,true
    case "chat": return `chat "test" { type "greet" { A, "~!"; } type "cycle" { B; } }`,true
    case "truncated": return `chat "test" { type "greet" { 0,`,true
    }
    return "",false
}

@(test)
decisions :: proc(t: ^testing.T) {
    lib := Library{read=ai_fixture}
    defer shutdown(&lib)
    seed(&lib,1)
    when ODIN_OS==.Windows {
        testing.expect(t,random_bits(&lib)==41)
    } else {
        testing.expect(t,random_bits(&lib)==1804289383)
        testing.expect(t,random_bits(&lib)==846930886)
    }
    id := load_character(&lib,"character",2)
    testing.expect(t,id==1 && characteristic(&lib,id,1).number==0.5 && characteristic(&lib,id,0).text=="example")
    testing.expect(t,load_character(&lib,"character",2)==id)
    pool := &lib.ai.fights
    h := allocate(pool)
    w := lookup(pool,h)
    if !testing.expect(t,w!=nil && load_weights(&lib,w,"weights")) do return
    testing.expect(t,!load_weights(&lib,w,"invalid"))
    inv: Inventory
    inv[1] = 5
    testing.expect(t,len(w.indices)==2 && weight(&lib,w,&inv,w.roots["test"])==8)
    testing.expect(t,weight(&lib,w,&inv,w.indices[1])==3)
    release(pool,h)
    testing.expect(t,lookup(pool,h)==nil && allocate(pool)==h)
    bi := input(&lib,0)
    action(bi,JUMP)
    reset_input(bi)
    action(bi,JUMP)
    action(bi,GESTURE)
    testing.expect(t,bi.actions==JUMPED|GESTURE)
    reset_input(bi)
    action(bi,JUMP)
    testing.expect(t,bi.actions==JUMP)
}

@(test)
dialog :: proc(t: ^testing.T) {
    lib := Library{read=ai_fixture}
    defer shutdown(&lib)
    cs := lookup(&lib.ai.chats,allocate(&lib.ai.chats))
    if !testing.expect(t,load_dialog(&lib) && load_chat(&lib,cs,"chat","test")) do return
    testing.expect(t,!load_chat(&lib,cs,"truncated","test"))
    testing.expect(t,initial_chat(&lib,cs,"greet",0,{0="agent"}))
    buf: [256]byte
    testing.expect(t,take_chat(cs,buf[:])=="Hi agent!")
    testing.expect(t,!initial_chat(&lib,cs,"cycle",0))
    m,ok := find_match(&lib,"someone OWNS kit\n",1)
    testing.expect(t,ok && m.kind==12 && m.vars[0]=="someone" && m.vars[1]=="kit")
    n := copy(buf[:],"kit!")
    testing.expect(t,synonyms(&lib,buf[:],n,1)=="tool!")
    testing.expect(t,word("a! tool","tool")==-1)
    testing.expect(t,!reply_chat(&lib,cs,"help",0,0))
    cs.gender = 1
    testing.expect(t,reply_chat(&lib,cs,"help",0,0) && take_chat(cs,buf[:])=="OK")
    queue_message(&lib,cs,1,"first")
    queue_message(&lib,cs,2,"second")
    remove_message(cs,1)
    testing.expect(t,len(cs.queue)==1 && cs.queue[0].id==2)
}

@(test)
goals_and_steering :: proc(t: ^testing.T) {
    lib := Library{read=ai_fixture}
    defer shutdown(&lib)
    m := test_map(5)
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    links := [3]Reach{{},m.reaches[1],{1,1,2,{-1,0,0},{1,0,0},2,19}}
    lib.nav.reaches = links[:]
    lib.nav.settings[2].num_reach = 1
    lib.nav.clusters[2].num_reach = 2
    start_frame(&lib,1)
    gs := lookup(&lib.ai.goals,allocate(&lib.ai.goals))
    if !testing.expect(t,load_weights(&lib,&gs.weights,"weights")) do return
    item: Item
    copy(item.classname[:],"test")
    append(&lib.ai.items,item)
    g := Goal{area=2,origin={-10,0,0},number=1,entity=5,flags=1}
    append(&lib.ai.level,Level_Item{goal=g})
    p := Vec{10,0,0}
    inv: Inventory
    testing.expect(t,choose_goal(&lib,gs,p,&inv,TFL_DEFAULT))
    testing.expect(t,!choose_goal(&lib,gs,p,&inv,TFL_DEFAULT))
    top,ok := get_goal(gs)
    testing.expect(t,ok && top.number==1 && avoid_time(&lib,gs,1)==30)
    ms := lookup(&lib.ai.moves,allocate(&lib.ai.moves))
    init_move(ms,{origin=p,flags=2,presence=NORMAL,think=0.1})
    avoid_spot(ms,{{5,0,0},2,1})
    r := move_goal(&lib,ms,g,TFL_DEFAULT)
    testing.expect(t,r.flags&256!=0 && r.failure!=0)
    avoid_spot(ms,{})
    r = move_goal(&lib,ms,g,TFL_DEFAULT)
    testing.expect(t,r.failure==0 && r.travel==3 && input(&lib,0).actions&CROUCH_ACTION!=0)
    view,valid := view_target(&lib.nav,ms,g,TFL_DEFAULT,5)
    testing.expect(t,valid && abs(view.x-5)<0.001)
    target,seen := visible_position(&lib,p,1,g,TFL_DEFAULT)
    testing.expect(t,seen && target.x==1)
    reset_avoid(ms,true)
    testing.expect(t,ms.tries==0)
}

@(test)
map_decisions :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    m := test_map(5)
    text := `{"classname" "func_plat" "model" "*3"} {"classname" "func_bobbing" "model" "*4"}`
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77,text)=="") do return
    testing.expect(t,lib.ai.brushes[3]==.Platform && lib.ai.brushes[4]==.Bob)
    append(&lib.ai.level,Level_Item{})
    testing.expect(t,load_aas(&lib,map_bytes(&m),78)!="")
    testing.expect(t,len(lib.ai.level)==1 && lib.ai.brushes[3]==.Platform)
    testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="")
    testing.expect(t,len(lib.ai.level)==0 && lib.ai.brushes[3]==.Unknown)
}

@(test)
empty_reply_key :: proc(t: ^testing.T) {
    cs: Chat_State
    vars: Variables
    keys := [1]Token{{kind=.String,text="\"\""}}
    testing.expect(t,reply_keys(&cs,keys[:],"first .... next",&vars))
    testing.expect(t,!reply_keys(&cs,keys[:],"first next",&vars))
    testing.expect(t,word("first .... next","")==-1)
}

@(test)
airborne_without_reach_keeps_guest_aim :: proc(t: ^testing.T) {
    lib: Library
    defer shutdown(&lib)
    m := test_map(4)
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    ms: Move_State
    init_move(&ms,{origin={10,0,0},presence=NORMAL,think=0.1})
    out := Move_Result{failure=1,blocked=1,flags=7,weapon=5,dir={15,15,-8},view={3,4,5}}
    out = move_goal(&lib,&ms,Goal{area=2},TFL_DEFAULT,&out)
    testing.expect(t,out==Move_Result{weapon=5,dir={15,15,-8},view={3,4,5}})
}

@(test)
jump_directions :: proc(t:^testing.T) {
    probe:Vec
    lib:=Library{host=&probe}
    defer shutdown(&lib)
    lib.imports.trace=proc(host:rawptr,start,mins,maxs,end:Vec,entity,pass,mask:int)->Hit {
        (cast(^Vec)host)^=end-start
        return Hit{entity=1}
    }
    ms:Move_State
    ms.presence=NORMAL
    for kind in ([2]i32{18,4}) {
        reach:=Reach{travel=kind,start={32,0,8},end={32,0,24}}
        bi:Input
        result:Move_Result
        probe={}
        travel(&lib,&ms,reach,&bi,&result,kind==4)
        testing.expect(t,probe==Vec{3,0,0})
        testing.expect(t,result.dir==Vec{1,0,0} && bi.dir==result.dir && bi.speed==400)
    }
}

@(test)
first_pad_exit :: proc(t:^testing.T) {
    lib:Library
    defer shutdown(&lib)
    m:=test_map(5)
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    w:=&lib.nav
    // Reverse flight crosses two pads. Skip the non-pad link and take
    // the first pad exit in the first area encountered in reverse.
    links:=[5]Reach{{},{travel=18,area=2},{travel=2,area=1},
                   {travel=18,area=1,end={-10,0,0}},{travel=18,area=2}}
    w.reaches=links[:]
    w.settings[1].contents|=128
    w.settings[2].contents|=128
    w.settings[2].first_reach,w.settings[2].num_reach=2,3
    ms:Move_State
    init_move(&ms,{origin={10,0,0},velocity={100,0,0},think=0.1,presence=NORMAL})
    result:=move_goal(&lib,&ms,Goal{area=1},TFL_DEFAULT)
    testing.expect(t,result.travel==18 && ms.previous==2 && ms.reach==3)
}

@(test)
airborne_movers :: proc(t:^testing.T) {
    lib:Library
    defer shutdown(&lib)
    lib.imports.model_bounds=test_bounds
    m:=test_map(5)
    if !testing.expect(t,load_aas(&lib,map_bytes(&m),77)=="") do return
    mover:=&lib.nav.entities[1]
    mover.kind,mover.model=4,7
    r:=Reach{travel=19,face=(1<<16)|7,edge=0xffc0,end={70,0,40}}
    ms:Move_State
    for x in ([3]f32{10,5,150}) {
        ms.origin={x,0,8}
        bi:Input
        result:Move_Result
        travel(&lib,&ms,r,&bi,&result,true)
        if x==5 {
            testing.expect(t,bi.speed==0 && result.dir==Vec{})
        } else {
            testing.expect(t,bi.speed==min(4*x,400) && bi.dir==Vec{-1,0,0} && result.dir==bi.dir)
        }
    }
    // Signed endpoint -64. At 16 units the bot still aims at the center.
    ms.origin={10,0,8}
    mover.origin.x= -48
    bi:Input
    result:Move_Result
    travel(&lib,&ms,r,&bi,&result,true)
    testing.expect(t,bi.speed==232 && bi.dir.x== -1)
    mover.origin.x= -54
    travel(&lib,&ms,r,&bi,&result,true)
    testing.expect(t,bi.speed==360 && bi.dir==Vec{10,0,0} && result.dir==bi.dir)
    // The elevator chooses whichever endpoint is closer in height.
    r.travel=11
    for z in ([2]f32{0,40}) {
        result={}
        ms.origin.z=z
        travel(&lib,&ms,r,&bi,&result,true)
        testing.expect(t,bi.speed==300 && bi.dir.x==(z==0 ? -1 : 1) && result.dir==Vec{})
    }
}
