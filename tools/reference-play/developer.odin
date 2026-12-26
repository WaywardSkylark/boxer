// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:os"
import "core:strings"
import "../../src/core"
import c "../../src/console"
import "../../src/play"
import sh "../../src/shell"

report:strings.Builder

developer :: proc(p:^play.Program,media:sh.Media)->core.Kind {
    play.display(p,false) or_return
    args:=[]string{"+set","fs_basepath",os.args[1],"+set","net_port","0","+set","net_ip","127.0.0.1",
        "+set","developer","1","+set","s_initsound","0","+set","g_log","","+devmap","q3dm1"}
    play.init(p,args,os.args[2],media) or_return
    for _ in 0..<100 {
        play.frame(p,16) or_return
        if p.ready && p.client.state==.Active do break
    }
    if !p.ready || p.client.state!=.Active do return play.fail(p,"Developer test did not reach the map")
    report=strings.builder_make()
    defer strings.builder_destroy(&report)
    previous:=p.log
    defer { p.log=previous }
    p.log=proc(msg:string) { strings.write_string(&report,msg) }
    con:=&p.shell.console
    c.add(con,"set fs_debug 1; set cl_shownet 2; set cl_showSend 1; set showpackets 1; set com_speeds 1; set com_showtrace 1; set timegraph 1\n")
    for _ in 0..<6 do play.frame(p,16) or_return
    c.add(con,"meminfo; zonelog; hunklog; hunksmalllog; vminfo; vmprofile; fdir *q3dm1.bsp; sectorlist; imagelist; modellist; shaderlist sorted; skinlist; changeVectors; freeze 0\n")
    c.execute(con) or_return
    text:=strings.to_string(report)
    for marker in ([]string{"server arena:","qagame :","ui :","cgame :","vmMain(","maps/q3dm1.bsp",
        "sector 63:","total images","total shaders","Total models","surfaces)","svc_snapshot","client send",
        "server recv","client recv","traces  (","frame:"}) {
        if !strings.contains(text,marker) do return play.fail(p,marker)
    }
    if strings.contains(text,"Unknown command") || strings.contains(text,"Could not write") do return play.fail(p,"Command or memory log failure")
    return .None
}
