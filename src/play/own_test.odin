// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:testing"
import "core:fmt"
import c "../console"

@(test)
select_base :: proc(t:^testing.T) {
    dir,err:=os.make_directory_temp("","base-choice-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(dir)
    defer os.remove_all(dir)
    testing.expect(t,os.make_directory_all(fmt.tprintf("%s/base",dir))==nil)
    for name in ([3]string{"","baseq3","custom"}) {
        p:=new(Program)
        defer free(p)
        con:=&p.shell.console
        c.init(con,&p.engine.errors)
        defer c.destroy(con)
        c.set(con,"fs_basepath",dir)
        if name!="" do c.set(con,"com_basegame",name)
        testing.expect(t,choose_base(p)==.None && base_game(p)==(name=="" ? "base" : name))
    }
}
