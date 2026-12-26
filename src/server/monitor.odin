// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:time"
import c "../console"
import cm "../world"

collision_settings :: proc(w:^cm.World,con:^c.Console) {
    d:=&con.debug
    cm.options(w,d.no_areas!=0,d.no_curves!=0,d.player_clip==0,d.trace!=0)
}

report_traces :: proc(con:^c.Console,w:^cm.World,other:^cm.World=nil) {
    n:=w.counters
    w.counters={}
    if other!=nil {
        n.traces+=other.counters.traces
        n.brushes+=other.counters.brushes
        n.patches+=other.counters.patches
        n.points+=other.counters.points
        other.counters={}
    }
    c.say(con,"%4d traces  (%db %dp) %4d points\n",n.traces,n.brushes,n.patches,n.points)
}

report_server :: proc(s:^Server,start:time.Tick,timed:bool) {
    if s.observer.debug.trace!=0 do report_traces(s.observer,&s.bsp)
    if timed {
        ms:=int(time.tick_since(start)/time.Millisecond)
        c.say(s.observer,"frame:%d all:%3d sv:%3d\n",s.frame_number,ms,ms)
    }
}
