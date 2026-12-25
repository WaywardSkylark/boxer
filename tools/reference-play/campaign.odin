// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import cl "../../src/client"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sv "../../src/server"
import sh "../../src/shell"

ui_draws:int

progress :: proc(p:^play.Program,name,prefix:string,index:int)->int {
    buf:[32]byte
    return int(c.integer(cl.field(play.get(p,name),fmt.bprintf(buf[:],"%s%d",prefix,index))))
}

check_progress :: proc(p:^play.Program,total:int)->core.Kind {
    for i in 0..<26 {
        level:=i==0 ? 24 : i==25 ? 25 : i-1
        if progress(p,"g_spScores1","l",level)!=int(i<total) do return play.fail(p,"Incorrect saved rank")
    }
    if progress(p,"g_spAwards","a",5)!=total do return play.fail(p,"Incorrect perfect award count")
    for tier in 1..=8 {
        if progress(p,"g_spVideos","tier",tier)!=int(total>=min(26,1+4*(tier-1))) do return play.fail(p,"Incorrect video unlock")
    }
    return .None
}

podium :: proc(p:^play.Program,bots:int)->bool {
    snap:=p.client.latest
    if snap==nil do return false
    stage,winner:=false,false
    players:=0
    for &e in snap.entities[:snap.count] {
        if e.eType==0 && e.modelindex>0 && e.modelindex<256 &&
           p.client.config[32+e.modelindex]=="models/mapobjects/podium/podium4.md3" { stage=true }
        if e.eType==1 && e.number>=64 {
            players+=1
            if e.clientNum==p.client.number do winner=true
        }
    }
    return stage && winner && players>=min(bots+1,3)
}

arena :: proc(p:^play.Program,index:int)->core.Kind {
    s:=&p.server
    for _ in 0..<100 {
        play.frame(p,50) or_return
        if p.client.state==.Active && s.game!=nil do break
    }
    if p.client.state!=.Active || sv.number(s,"g_gametype")!=2 || sv.number(s,"g_spSkill")!=1 {
        return play.fail(p,"Skill one single player did not start")
    }
    fmt.eprintln("Arena",index,sv.value(s,"mapname"))
    // Keep the real delayed spawns, game scoring, exit rules and podium.
    // Freeze AI and give each opponent one ordinary suicide after spawning.
    c.set(&s.console,"timelimit","1",.Engine) or_return
    c.set(&s.console,"fraglimit","0",.Engine) or_return
    c.set(&s.console,"g_forcerespawn","0",.Engine) or_return
    bots:=0
    retired:[64]bool
    shown:=false
    for _ in 0..<400 {
        ui_draws=0
        play.frame(p,200) or_return
        if s.game==nil && !shown do return play.fail(p,"Match ended without podium")
        // Bot slots exist before the delayed spawn. Wait for health before
        // sending kill, then leave the spawn clear for the next opponent.
        if !shown {
            for &bot,i in s.clients {
                if !bot.bot || bot.state!=.Active || retired[i] do continue
                if sv.player(s.program,i).stats[0]<=0 do continue
                sv.client_command(s,&bot,"kill") or_return
                retired[i]=true
                bots+=1
            }
            if s.level.time>=20000 && bots==0 do return play.fail(p,"No opponents")
        }
        if ui_draws>0 && p.shell.catcher&2!=0 && podium(p,bots) do shown=true
        if shown && (p.fullscreen!=0 || s.level.time>=74000) do break
    }
    if !shown do return play.fail(p,"Missing postgame UI or podium")
    video:=index==0 || index==25 || index%4==0
    if video {
        if p.fullscreen==0 do return play.fail(p,"Missing tier movie")
        buf:[64]byte
        name:=index==25 ? "video/end.RoQ" : fmt.bprintf(buf[:],"video/tier%d.RoQ",index/4+1)
        movie:=p.movies[p.fullscreen-1]
        if !c.same(movie.name,name) || movie.frames==0 do return play.fail(p,"Wrong tier movie")
        fmt.eprintln("Movie",movie.name)
        play.end_movie(p) or_return
        play.frame(p,16) or_return
        if p.shell.catcher&2==0 do return play.fail(p,"No menu after movie")
    }
    check_progress(p,index+1) or_return
    return .None
}

campaign :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","g_log","","+set","s_initsound","0","+set","bot_pause","1","+set","sv_fps","5","+levelselect"}
    recorder:=media
    recorder.observe=proc(_:rawptr,call:^sh.Media_Call)->i32 {
        if call.ui && call.args[0]==27 do ui_draws+=1 // UI_R_DRAWSTRETCHPIC
        return 0
    }
    play.init(p,args,os.args[2],recorder) or_return
    play.frame(p,16) or_return
    if len(os.args)>5 && os.args[5]=="resume" {
        check_progress(p,26) or_return
        fmt.eprintln("All 26 ranks, perfect awards and eight video unlocks survived restart")
        return .None
    }
    check_progress(p,0) or_return
    for i in 0..<26 {
        if i==0 || i%4==1 {
            click(p,580,448) or_return // Fight on the newly opened tier
            click(p,320,180) or_return // I Can Win!
        }
        click(p,580,448) or_return // Fight or postgame Next
        arena(p,i) or_return
        if len(os.args)>5 && os.args[5]=="first" do break
    }
    return play.save_config(p)
}
