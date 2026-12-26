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

@(test)
demo_playback_order :: proc(t:^testing.T) {
    exts,explicit:=demo_extensions("arena",68,71)
    testing.expect(t,!explicit && exts==[4]string{".dm_68",".dm_71",".dm_67",".dm_66"})
    for name,i in ([]string{"arena.DM_67","arena.dm_66"}) {
        options,named:=demo_extensions(name,68,71)
        testing.expect(t,named && options==[4]string{exts[i+2],"","",""})
    }
    exts,explicit=demo_extensions("arena.dm_48",68,71)
    testing.expect(t,explicit && exts==[4]string{})
    exts,_=demo_extensions("arena",0,71)
    testing.expect(t,exts==[4]string{".dm_71",".dm_67",".dm_66",""})
    exts,_=demo_extensions("arena",68,68)
    testing.expect(t,exts==[4]string{".dm_68",".dm_67",".dm_66",""})
}
