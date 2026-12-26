// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strings"
import c "../../src/console"
import "../../src/core"
import "../../src/play"
import sh "../../src/shell"

host_settings :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_ip","127.0.0.1","+set","net_port","0",
        "+set","g_log","","+set","s_initsound","0","+set","pmove_fixed","1","+map","q3dm1"}
    play.init(p,args,os.args[2],media) or_return
    local,server:=&p.shell.console,&p.server.console
    failures:=0
    check :: proc(count:^int,label:string,ok:bool) {
        fmt.println(label,ok)
        if !ok do count^+=1
    }
    for mode in 0..<2 {
        if mode==1 do c.execute_line(local,"devmap q3dm1") or_return
        for _ in 0..<250 {
            play.frame(p,32) or_return
            if p.client.state==.Active do break
        }
        if p.client.state!=.Active do return play.fail(p,"Host did not connect")
        if mode==0 do check(&failures,"before map",c.find(server,"pmove_fixed").integer==1)
        for line in ([]string{"echo BEGIN","sv_cheats","timelimit 7","timelimit","fraglimit 9","fraglimit",
            "g_gravity 700","g_gravity","capturelimit 3","capturelimit","pmove_fixed","pmove_msec 12","pmove_msec",
            "nextmap","g_gametype 3","g_gametype","sv_running 0","timescale 2","echo FINISH"}) {
            c.execute_line(local,line) or_return
        }
        check(&failures,"console",c.find(server,"timelimit").integer==7 && c.find(server,"fraglimit").integer==9 &&
            c.find(server,"g_gravity").integer==700 && c.find(server,"capturelimit").integer==3 &&
            c.find(server,"g_gametype").latched && play.number(p,"sv_running")==1 && play.number(p,"timescale")==mode+1)
        c.execute_line(local,"g_gametype 0") or_return
        c.execute_line(local,"timescale 1") or_return
        c.get(server,"customModSetting","0",0) or_return
        for line in ([]string{"set customModSetting 3","reset customModSetting","toggle customModSetting",
            "seta pmove_msec 10","sets g_gravity 710","set nextmap \"set customModSetting 9\"","vstr nextmap"}) {
            c.execute_line(local,line) or_return
        }
        check(&failures,"reset/toggle",c.find(server,"customModSetting").integer==1)
        c.execute(local) or_return
        f:sh.Field
        f.length=copy(f.data[:],"customModSett")
        sh.complete(local,&f,false)
        check(&failures,"builtins",c.find(server,"customModSetting").integer==9 && sh.text(&f)=="customModSetting " &&
            c.find(server,"g_gravity").flags&c.SERVERINFO!=0 && c.find(server,"pmove_msec").integer==10)
        c.execute_line(local,"set timelimit 11") or_return
        c.execute_line(server,"timelimit 15") or_return
        check(&failures,"server change",play.number(p,"timelimit")==15)
        play.save_config(p) or_return
        path:=strings.concatenate({os.args[2],"/baseq3/q3config.cfg"})
        defer delete(path)
        data,err:=os.read_entire_file(path,context.allocator)
        defer delete(data)
        check(&failures,"archive",err==nil && strings.contains(string(data),`seta timelimit "15"`) &&
            strings.contains(string(data),`seta pmove_msec "10"`))
        c.execute_line(local,"map q3dm1") or_return
        check(&failures,"next map",c.find(server,"timelimit").integer==15)
    }
    if failures>0 do return play.fail(p,"Hosted settings did not agree")
    return .None
}
