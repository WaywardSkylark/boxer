// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "../core"
import "../render/api"

@(test)
ride_uses_machine_part_or_crate :: proc(t:^testing.T) {
    trial,h:=ride_begin(t)
    defer ride_end(trial,h)
    s:=&trial.s
    Seen :: struct { expected:api.Handle, count:int, wrong:bool }
    seen:Seen
    calls:=api.Calls{data=&seen,add_entity=proc(data:rawptr,e:^api.Entity)->core.Kind {
        log:=cast(^Seen)data
        log.count+=1
        if e.model!=log.expected do log.wrong=true
        return .None
    }}
    for pair in ([4][2]api.Handle{{7,2},{7,0},{0,2},{0,0}}) {
        s.valley.look.machine_part,s.valley.look.models[0]=pair[0],pair[1]
        seen={expected=pair[0]!=0 ? pair[0] : pair[1]}
        testing.expect_value(t,draw_ride(s,&calls,false),core.Kind.None)
        testing.expect(t,!seen.wrong && (seen.count>0)==(seen.expected!=0))
    }
}
