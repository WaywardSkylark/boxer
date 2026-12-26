// SPDX-License-Identifier: GPL-2.0-or-later
package server

import "core:testing"
import "core:strings"
import c "../console"
import "../core"
import "../vm"

@(test)
diagnostic_reports :: proc(t:^testing.T) {
    e:core.Engine
    s:=new(Server)
    defer free(s)
    testing.expect(t,init(s,&e,nil,1)==.None && dedicated(s)==.None)
    defer destroy(s)
    con:=&s.console
    output:string
    defer delete(output)
    s.host=&output
    s.log=proc(host:rawptr,msg:string) { c.replace(cast(^string)host,msg) }
    c.execute_line(con,"meminfo")
    testing.expect(t,strings.contains(output,"server arena: 0 bytes"))
    c.execute_line(con,"sectorlist")
    testing.expect(t,output=="sector 63: 0 entities\n")
    c.execute_line(con,"fdir")
    testing.expect(t,strings.contains(output,"usage: fdir"))
    m:=vm.Module{code=make([]vm.Instruction,1)}
    defer delete(m.code)
    m.profile[3]=123
    machines(con,{nil,&m,nil},true)
    testing.expect(t,strings.contains(output,"123 total") && m.profile[3]==0)
    cl:=&s.clients[0]
    cl.state=.Active
    cl.history=make([]Snapshot,32)
    for i in 1..=2 {
        cl.history[i].sequence=i32(i)
        cl.history[i].count=1
        cl.history[i].entities[0].pos.trTime=i32(i)
    }
    c.execute_line(con,"changeVectors")
    testing.expect(t,output=="0 used 1\n")
    c.set(con,"cm_playerCurveClip","0")
    c.set(con,"cm_noAreas","1")
    c.set(con,"cm_noCurves","1")
    collision_settings(&s.bsp,con)
    testing.expect(t,s.bsp.no_areas && s.bsp.no_curves && s.bsp.no_point_curves)
}
