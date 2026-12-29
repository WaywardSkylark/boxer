// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:strings"
import cl "../client"
import c "../console"
import "../core"
import "../files"
import net "../net"
import sv "../server"
import sh "../shell"
import "../world"
import "../sound"

// Stable address for VM callbacks, file systems and loopback endpoints.
Program :: struct {
    own:Local,
    game:Game,
    monitor:Monitor,
    display:^Display,
    overlay:Overlay,
    search:Search,
    downloads:Downloads,
    audio:Audio,
    voice:Voice,
    movies:[16]^Movie,
    fullscreen:int,
    upload:proc(^Program,int,string,int,int,[]byte)->(i32,core.Kind),
    engine,local:core.Engine,
    fs,mounts:files.System,
    server:sv.Server,
    shell:sh.Shell,
    modules:sh.Modules,
    client:cl.Client,
    socket:net.Socket,
    rcon_peer:net.Address,
    rcon_until:int,
    to_client,to_server:net.Loopback,
    clock:Clock,
    real,wall,last_send:int,
    sent:[32]struct{time,command:i32},
    quit,ready,initialized,restarting,need_cd:bool,
    safe_start:bool,
    mounted:string,
    script,address:string,
    key:[16]byte,
    demo:[dynamic]byte,
    remaining:[]byte,
    recorder:cl.Recorder,
    demo_stream:^files.Append_Stream,
    frames,played,packets:int,
    benchmark:Demo_Timing,
    events,draw:proc(^Program)->core.Kind,
    trace:proc(^Program,[]byte),
    log:proc(string),
}

owner :: proc(host:rawptr)->^Program { return cast(^Program)(cast(^sh.Shell)host).owner }
get :: proc(p:^Program,name:string)->string {
    if v:=c.find(&p.shell.console,name); v!=nil do return v.value
    return ""
}
number :: proc(p:^Program,name:string)->int { return int(c.integer(get(p,name))) }
print :: proc(host:rawptr,text:string) {
    s:=cast(^sh.Shell)host
    if !sh.enabled(s,"cl_noprint") do sh.print_text(&s.screen,text,s.realtime)
    if log:=owner(host).log; log!=nil do log(text)
}
read :: proc(p:^Program,path:string)->(data:[dynamic]byte,found:bool,err:core.Kind) {
    f,ok:=files.open(&p.fs,path)
    if !ok do return nil,false,.None
    defer files.close(&f)
    data=files.read(&p.fs,&f) or_return
    return data,true,.None
}
script :: proc(host:rawptr,name:string)->(text:string,untrusted,ok:bool) {
    p:=owner(host)
    data,found,err:=read(p,name)
    defer delete(data)
    if !found || err!=.None do return
    c.replace(&p.script,string(data[:]))
    return p.script,files.foreign_script(&p.fs,name,p.script),true
}

settings :: proc(con:^c.Console,args:[]string,commands:bool)->core.Kind {
    for i:=0;i<len(args); {
        first:=i
        i+=1
        for i<len(args) && !strings.has_prefix(args[i],"+") do i+=1
        if safe_arg(args[first]) do continue
        if c.same(args[first],"+set") && i-first>=3 {
            name:=args[first+1]
            if v:=c.find(con,name); v!=nil && v.flags&c.ROM!=0 do continue
            val:=strings.join(args[first+2:i]," ")
            defer delete(val)
            if c.find(con,name)==nil {
                c.get(con,name,val,c.USER_CREATED) or_return
            } else {
                c.set(con,name,val,.Engine) or_return
            }
        } else if commands && strings.has_prefix(args[first],"+") {
            line:=strings.join(args[first:i]," ")
            defer delete(line)
            c.add(con,line[1:])
            c.add(con,"\n")
        }
    }
    return .None
}

init :: proc(p:^Program,args:[]string,home:string,media:sh.Media)->core.Kind {
    s,h,con:=&p.shell,&p.modules,&p.shell.console
    p.local.dedicated=true
    core.start(&p.engine,64<<20) or_return
    core.start(&p.local,64<<20) or_return
    sh.init(s,&p.engine.errors) or_return
    s.owner,s.connection,s.disconnected=p,&p.client,true
    con.print,con.read=print,script
    c.debug_settings(con,true) or_return
    for name in ([]string{"imagelist","modellist","skinlist","shaderlist"}) do c.register(con,name,resource_list)
    for name in sv.tool_names {
        c.register(con,name,proc(local:^c.Console,args:[]string)->core.Kind {
            p:=owner(local.host)
            sv.tools(&p.server,local,args,&p.fs,&p.modules.cg.image,&p.modules.ui.image,&p.engine)
            return .None
        })
    }
    client_commands(con) or_return
    mode_settings(con) or_return
    c.get(con,"r_availableModes","",c.ROM) or_return
    c.register(con,"modelist",mode_list)
    pad_settings(con) or_return
    c.register(con,"in_restart",restart_input)
    c.register(con,"padsetup",pad_setup)
    for v in ([]struct{name,val:string,bits:u32}{
        {"version",core.BUILD,c.ROM},{"dedicated","0",c.ROM},{"fs_basepath",files.default_base(),c.INIT|c.PROTECTED},{"fs_homepath",home,c.INIT|c.PROTECTED},
        {"net_ip","0.0.0.0",c.LATCH|c.PROTECTED},{"net_port","27960",c.LATCH|c.PROTECTED},
        {"com_introplayed","0",c.ARCHIVE},{"bot_enable","1",c.LATCH},
        {"com_maxfps","85",c.ARCHIVE},{"fixedtime","0",c.CHEAT},{"timescale","1",c.CHEAT|c.SYSTEMINFO},{"timedemo","0",0},
        {"cl_maxpackets","30",c.ARCHIVE},{"cl_packetdup","1",c.ARCHIVE},
        {"cl_lanForcePackets","1",c.ARCHIVE},{"cl_timeNudge","0",c.TEMP},
        {"cl_allowDownload","0",c.ARCHIVE|c.PROTECTED},{"sv_allowDownload","0",c.SERVERINFO},{"sv_dlURL","",c.ARCHIVE|c.SERVERINFO},
        {"cl_downloadName","",c.ROM},{"cl_downloadSize","0",c.ROM},{"cl_downloadCount","0",c.ROM},{"cl_downloadTime","0",c.ROM},
        {"cl_timeout","200",0},{"cl_nodelta","0",0},{"com_errorMessage","",c.ROM|c.NORESTART},
        {"com_protocol","71",c.SERVERINFO|c.INIT},{"com_legacyprotocol","68",c.INIT},
        {"com_gamename","Quake3Arena",c.SERVERINFO|c.INIT},{"protocol","68",c.ROM},{"sv_running","0",c.ROM},
        {"sv_killserver","0",0},
        {"r_fullscreen","1",c.ARCHIVE},{"in_nograb","0",c.ARCHIVE},
        {"r_swapInterval","0",c.ARCHIVE},{"r_validation","0",c.INIT},{"cl_maxPing","800",c.ARCHIVE},{"cl_serverStatusResendTime","750",0},
        {"sv_banFile","serverbans.dat",c.ARCHIVE|c.PROTECTED},
        {"sv_master1","master.quake3arena.com",0},{"s_volume","0.8",c.ARCHIVE},{"s_musicvolume","0.25",c.ARCHIVE},
        {"s_muteWhenMinimized","0",c.ARCHIVE},{"s_muteWhenUnfocused","0",c.ARCHIVE},
        {"s_muted","0",c.ROM},
        {"s_doppler","1",c.ARCHIVE},{"s_initsound","1",0},
        {"cl_guidServerUniq","1",c.ARCHIVE},{"cl_guid","",c.USERINFO|c.ROM},
        {"cl_motd","1",0},{"cl_motdString","",c.ROM},{"activeAction","",c.TEMP},
        {"cl_shownet","0",c.TEMP},{"cl_showSend","0",c.TEMP},{"cl_showTimeDelta","0",c.TEMP},
        {"cl_freezeDemo","0",c.TEMP},{"cl_showmouserate","0",0},{"cl_conXOffset","0",0},
        {"cl_consoleKeys","~ ` 0x7e 0x60",c.ARCHIVE},{"r_inGameVideo","1",c.ARCHIVE},
        {"cg_autoswitch","1",c.ARCHIVE},{"com_blood","1",c.ARCHIVE},
        {"g_redTeam","Stroggs",c.SERVERINFO|c.ARCHIVE},{"g_blueTeam","Pagans",c.SERVERINFO|c.ARCHIVE},
        {"teamtask","0",c.USERINFO},{"cg_predictItems","1",c.USERINFO|c.ARCHIVE},
        {"scr_conspeed","3",c.ARCHIVE},{"sv_paused","0",c.ROM},
        {"cl_running","1",c.ROM},{"com_buildScript","0",0},{"cl_paused","0",c.ROM},
    }) { c.get(con,v.name,v.val,v.bits) or_return }
    for pair in ([][2]string{{"name","UnnamedPlayer"},{"model","sarge"},{"headmodel","sarge"},
        {"team_model","james"},{"team_headmodel","*james"},{"rate","25000"},{"snaps","20"},
        {"handicap","100"},{"color1","4"},{"color2","5"},{"sex","male"},{"cl_anonymous","0"}}) {
        c.get(con,pair[0],pair[1],c.USERINFO|c.ARCHIVE) or_return
    }
    c.get(con,"password","",c.USERINFO) or_return
    settings(con,args,false) or_return
    choose_base(p) or_return
    c.developer_commands(con)
    mount_games(p,get(p,"fs_game")) or_return
    print(s,core.BUILD+"\n")
    if p.own.menu || p.own.missing_game do own_settings(p) or_return
    if !p.own.missing_game do bind_socket(p) or_return
    sv.init(&p.server,&p.local,&p.mounts,8,con) or_return
    sv.dedicated(&p.server) or_return
    p.server.observer=con
    c.register(&p.server.console,"postgame",postgame)
    for name in ([]string{"spWin","spLose","centerview"}) {
        c.register(&p.server.console,name,skirmish_command)
    }
    c.register(&p.server.console,"play",proc(con:^c.Console,args:[]string)->core.Kind {
        program:=cast(^Program)(cast(^sv.Server)con.host).host
        return media_command(&program.shell.console,args)
    })
    c.set(&p.server.console,"dedicated","0",.Engine) or_return
    p.server.host,p.server.send=p,send_server
    p.server.log=proc(host:rawptr,msg:string){ print(&(cast(^Program)host).shell,msg) }
    p.client.host,p.client.send,p.client.fs=p,send_client,&p.fs
    init_voice(p) or_return
    actual:=media
    if actual.sound==nil {
        p.audio.focused=true
        open_audio(&p.audio,false)
        actual.sound=sound_call
    }
    actual.host,actual.cinematic=p,movie_call
    sh.attach(h,s,&p.engine,&p.fs,actual)
    p.own.key=s.module_key
    h.product_key,h.save_product_key,h.check_product_key=product_key,save_product_key,check_product_key
    h.game_command=game_command
    h.browser=sh.Browser{host=p,update=update_pings,status=status,cache=cache}
    for name in ([]string{"localservers","globalservers","ping","serverstatus"}) do c.register(con,name,browse)
    for name in ([]string{"play","music","stopmusic","cinematic"}) do c.register(con,name,media_command)
    for name in ([]string{"map","devmap","spmap","spdevmap","map_restart","killserver","connect","disconnect",
        "reconnect","record","stoprecord","demo","vid_restart","snd_restart","quit"}) { c.register(con,name,command) }
    c.register(con,"writeconfig",write_command)
    c.register(con,"condump",dump_console)
    for name in ([]string{"s_list","s_info","s_stop"}) do c.register(con,name,sound_command)
    c.register(con,"game_restart",command)
    for arg in args do p.safe_start=p.safe_start || safe_arg(arg)
    execute_configs(p,p.safe_start) or_return
    queued:=con.used
    settings(con,args,true) or_return
    if media.sound==nil do set_device(&p.audio,number(p,"s_initsound")!=0)
    proto:=get(p,"com_legacyprotocol")
    if c.integer(proto)<=0 do proto=get(p,"com_protocol")
    c.set(con,"protocol",proto,.Engine) or_return
    voice_settings(p) or_return
    update_guid(p) or_return
    mode_settings(con) or_return
    if p.display!=nil && p.display.interactive do open_window(p) or_return
    restart_input(con,nil) or_return
    con.modified &~= c.ARCHIVE
    // Com_AddStartupCommands excludes +set assignments. An explicit
    // action takes precedence and leaves the first-run flag untouched.
    if !p.own.menu && con.used==queued {
        c.add(con,"cinematic idlogo.RoQ\n")
        if number(p,"com_introplayed")==0 {
            c.set(con,"com_introplayed","1",.Engine) or_return
            c.set(con,"nextmap","cinematic intro.RoQ",.Engine) or_return
        }
    }
    // Let the first frame run startup commands before activating the menu.
    startup_ui(p,false) or_return
    p.initialized=true
    return .None
}

unload :: proc(p:^Program,keep_ui:=false) {
    h:=&p.modules
    sh.stop_module(h,false)
    if keep_ui {
        stop_music(&p.audio)
        sound.stop_all(&p.audio.mixer)
    } else {
        release_audio(&p.audio)
        for _,i in p.movies do close_movie(p,i)
    }
    world.destroy(&h.collision)
    h.entities=""
    core.restore(&p.engine.hunk)
    if !keep_ui {
        sh.stop_module(h,true)
        core.clear_hunk(&p.engine.hunk)
    }
    h.ping_history={}
    p.ready=false
}

menu :: proc(p:^Program,activate:=true)->core.Kind {
    p.shell.disconnected=p.client.state==.Offline
    if !p.shell.disconnected do sh.set_catcher(&p.shell,0)
    begin_level(p) or_return
    if p.own.menu do return own_menu(p)
    sh.start_ui(&p.modules,false) or_return
    core.mark(&p.engine.hunk)
    if activate do sh.invoke(&p.modules.ui.image,7,1) or_return
    return end_level(p)
}

leave :: proc(p:^Program,keep_ui:=false)->core.Kind {
    stop_seats(p) or_return
    end_own(p)
    p.shell.console.remote=false
    stop_downloads(p)
    stop_record(p)
    cl.disconnect(&p.client,"")
    if p.initialized do update_guid(p)
    reset_voice(p)
    unload(p,keep_ui)
    sh.restore_settings(&p.shell)
    server_err:=sv.shutdown(&p.server)
    p.to_client,p.to_server={},{}
    delete(p.demo)
    p.demo,p.remaining=nil,nil
    p.client.playback=false
    p.modules.connect_count=0
    p.clock={}
    if server_err!=.None do return server_err
    c.set(&p.shell.console,"sv_running","0",.Engine) or_return
    return p.engine.errors.pending
}

destroy :: proc(p:^Program) {
    if p.modules.shell!=nil do leave(p)
    if p.modules.shell!=nil do sh.shutdown(&p.modules)
    close_display(p)
    close_audio(&p.audio)
    if p.game.destroy!=nil do p.game.destroy(p)
    close_voice(p)
    sv.destroy(&p.server)
    sh.destroy(&p.shell)
    net.close(&p.socket)
    files.destroy(&p.fs)
    files.destroy(&p.mounts)
    core.destroy(&p.engine)
    core.destroy(&p.local)
    delete(p.script)
    delete(p.address)
    delete(p.mounted)
}

fail :: proc(p:^Program,msg:string)->core.Kind {
    return core.raise_error(&p.engine.errors,.Drop,msg)
}

current_game :: proc(p:^Program)->string {
    game:=get(p,"fs_game")
    return game=="" ? base_game(p) : game
}
