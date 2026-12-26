// SPDX-License-Identifier: GPL-2.0-or-later
package console

import "core:testing"
import "core:os"
import "../core"

@(test)
developer_switches :: proc(t:^testing.T) {
    con:=new(Console)
    defer free(con)
    e:core.Errors
    init(con,&e)
    defer destroy(con)
    testing.expect(t,debug_settings(con,true)==.None)
    developer_commands(con)
    for cmd in con.commands do testing.expect(t,cmd.name!="crash" && cmd.name!="freeze")
    testing.expect(t,con.debug.player_clip==1 && con.debug.height==32 && con.debug.packets==0)
    set(con,"showpackets","1")
    testing.expect(t,con.debug.packets==1 && find(con,"cm_noCurves").flags&CHEAT!=0)
    key:="IODINQUAKE3_TEST_ENV"
    old,exists:=os.lookup_env(key,context.allocator)
    defer delete(old)
    defer { if exists { os.set_env(key,old) } else { os.unset_env(key) } }
    execute_line(con,"setenv IODINQUAKE3_TEST_ENV two words")
    testing.expect(t,os.get_env(key,context.temp_allocator)=="two words")
    set(con,"developer","1")
    developer_commands(con)
    testing.expect(t,execute_line(con,"freeze 0")==.None)
    testing.expect(t,execute_line(con,"crash")==.Fatal && e.pending==.Fatal)
}
