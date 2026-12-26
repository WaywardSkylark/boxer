// SPDX-License-Identifier: GPL-2.0-or-later
package own

import c "../console"
import "../core"

Gauge_Mode :: enum i32 { Off, Simple, Full }

gauge_settings :: proc(con:^c.Console)->core.Kind {
    v:=c.get(con,"cg_gauges","1",c.ARCHIVE) or_return
    c.check_range(con,v,0,2,true)
    c.describe(v,"Riding gauges: 0 off, 1 simple, 2 full")
    return .None
}

gauge_mode :: proc(con:^c.Console)->Gauge_Mode {
    v:=c.find(con,"cg_gauges")
    if v==nil do return .Simple
    return Gauge_Mode(v.integer)
}
