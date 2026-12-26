// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import c "../console"
import "../core"

@(test)
gauge_profile :: proc(t:^testing.T) {
    e:core.Errors
    con:=new(c.Console)
    defer free(con)
    c.init(con,&e)
    defer c.destroy(con)
    testing.expect(t,gauge_settings(con)==.None && gauge_mode(con)==.Simple)
    for mode,i in ([3]Gauge_Mode{.Off,.Simple,.Full}) {
        testing.expect(t,c.set_number(con,"cg_gauges",f32(i))==.None && gauge_mode(con)==mode)
    }
    saved:=c.archive(con)
    defer delete(saved)
    testing.expect(t,saved=="seta cg_gauges \"2\"\n")
    c.reset(con,"cg_gauges")
    testing.expect(t,gauge_mode(con)==.Simple)
    c.add(con,saved)
    testing.expect(t,c.execute(con)==.None && gauge_mode(con)==.Full)
    c.set_number(con,"cg_gauges",-1)
    testing.expect(t,gauge_mode(con)==.Off)
    c.set_number(con,"cg_gauges",8)
    testing.expect(t,gauge_mode(con)==.Full)
}
