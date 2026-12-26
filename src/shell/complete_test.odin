// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:testing"
import "core:os"
import "../client"
import "../files"
import "../core"
import c "../console"

@(test)
complete_demo :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","complete-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    errors:core.Errors
    fs:files.System
    files.init(&fs,&errors,root)
    defer files.destroy(&fs)
    for name in ([]string{"baseq3/demos/walk.dm_67","baseq3/demos/walk.dm_71","baseq3/demos/race.dm_68","baseq3/demos/no.cfg"}) {
        testing.expect(t,files.write_home(&fs,name,[]byte{1})==.None)
    }
    testing.expect(t,files.add_game(&fs,root,"baseq3")==.None)
    s:=new(Shell)
    defer free(s)
    s.connection=new(client.Client)
    defer free(s.connection)
    s.connection.fs=&fs
    c.init(&s.console,&errors)
    defer c.destroy(&s.console)
    s.console.host=s
    for pair in ([][2]string{{"demo RA","demo race.dm_68 "},{"demo wa","demo walk.dm_"},{"demo no","demo no"}}) {
        f:=Field{width=80}
        f.length=copy(f.data[:],pair[0])
        complete(&s.console,&f,false)
        testing.expect(t,text(&f)==pair[1],text(&f))
    }
}
