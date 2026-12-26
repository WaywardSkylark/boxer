// SPDX-License-Identifier: GPL-2.0-or-later
package console

import "core:os"
import "core:strings"
import "core:time"
import "../core"

// Direct switches avoid lookups, formatting and timers in normal frames.
Debug :: struct {
    developer,fs,packets,drop,loss,network,send,speeds,trace:i32,
    no_curves,no_areas,player_clip:i32,
    keyboard,mouse,move,timegraph,graph,height,scale,shift:i32,
}

debug_settings :: proc(con:^Console,client:bool)->core.Kind {
    d:=&con.debug
    for item in ([]struct{name,value:string,flags:u32,dest:^i32,client:bool}{
        {"developer","0",TEMP,&d.developer,false},{"fs_debug","0",0,&d.fs,false},
        {"showpackets","0",TEMP,&d.packets,false},{"showdrop","0",TEMP,&d.drop,false},
        {"sv_showloss","0",0,&d.loss,false},{"com_speeds","0",0,&d.speeds,false},
        {"com_showtrace","0",CHEAT,&d.trace,false},{"cm_noAreas","0",CHEAT,&d.no_areas,false},
        {"cm_noCurves","0",CHEAT,&d.no_curves,false},{"cm_playerCurveClip","1",ARCHIVE|CHEAT,&d.player_clip,false},
        {"cl_shownet","0",TEMP,&d.network,true},{"cl_showSend","0",TEMP,&d.send,true},
        {"in_keyboardDebug","0",ARCHIVE,&d.keyboard,true},{"cl_showMouseRate","0",0,&d.mouse,true},
        {"cl_debugMove","0",0,&d.move,true},
        {"timegraph","0",CHEAT,&d.timegraph,true},{"debuggraph","0",CHEAT,&d.graph,true},
        {"graphheight","32",CHEAT,&d.height,true},{"graphscale","1",CHEAT,&d.scale,true},
        {"graphshift","0",CHEAT,&d.shift,true},
    }) {
        if item.client && !client do continue
        v:=get(con,item.name,item.value,item.flags) or_return
        v.mirror=item.dest
        item.dest^=v.integer
    }
    register(con,"setenv",environment)
    return .None
}

// Called once after startup +set arguments, before running configuration files.
developer_commands :: proc(con:^Console) {
    if con.debug.developer==0 do return
    register(con,"crash",force_failure)
    register(con,"freeze",force_failure)
}

force_failure :: proc(con:^Console,args:[]string)->core.Kind {
    if same(args[0],"crash") do return core.raise_error(con.errors,.Fatal,"Developer requested crash")
    if len(args)!=2 { say(con,"freeze <seconds>\n"); return .None }
    seconds,ok:=number(args[1])
    if ok && seconds>0 && seconds<9.22e9 do time.sleep(time.Duration(f64(seconds)*1e9))
    return .None
}

environment :: proc(con:^Console,args:[]string)->core.Kind {
    if len(args)<2 do return .None
    key:=args[1]
    if key=="" || strings.contains_any(key,"=\x00") do return .None
    if len(args)>2 {
        value:=strings.join(args[2:]," ")
        defer delete(value)
        if value=="" { os.unset_env(key) } else { os.set_env(key,value) }
    } else {
        value,ok:=os.lookup_env(key,context.allocator)
        defer delete(value)
        if ok { say(con,"%s=%s\n",key,value) } else { say(con,"%s undefined\n",key) }
    }
    return .None
}
