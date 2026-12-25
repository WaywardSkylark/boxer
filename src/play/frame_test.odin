// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"
import net "../net"

@(test)
time_delta :: proc(t:^testing.T) {
    clock:=Clock{delta=100,time=500}
    adjust(&clock,601,0,1)
    testing.expect(t,clock.delta==601 && clock.time==601)
    adjust(&clock,101,0,1)
    testing.expect(t,clock.delta==351 && clock.time==601)
    adjust(&clock,451,0,1)
    testing.expect(t,clock.delta==352)
    clock.extra=true
    adjust(&clock,351,0,2)
    testing.expect(t,clock.delta==352 && clock.extra)
    adjust(&clock,351,0,1)
    testing.expect(t,clock.delta==350 && !clock.extra)
}

@(test)
local_packets :: proc(t:^testing.T) {
    for text,i in ([]string{"localhost","127.0.0.1","10.0.0.1","192.168.2.1","172.31.255.254","172.32.1.3","192.0.2.1"}) {
        a,ok:=net.parse(text)
        testing.expect(t,ok && local_address(a)==(i<5))
    }
}
