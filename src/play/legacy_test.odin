// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:testing"

@(test)
demo_protocol :: proc(t:^testing.T) {
    testing.expect(t,server_setting("com_protocol") && server_setting("com_legacyprotocol"))
    for legacy in ([2]bool{true,false}) {
        path:=demo_path("arena",legacy)
        defer delete(path)
        testing.expect(t,path==(legacy ? "demos/arena.dm_68" : "demos/arena.dm_71"))
        explicit:=demo_path(path[6:],legacy)
        defer delete(explicit)
        testing.expect(t,explicit==path)
    }
}
