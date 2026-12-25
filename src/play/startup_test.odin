// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:strings"
import "core:testing"
import c "../console"
import "../files"

@(test)
repeat_start :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","client-home-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    home:=strings.concatenate({root,"/home"})
    defer delete(home)
    testing.expect(t,prepare_home(home))
    testing.expect(t,prepare_home(home))
    path:=strings.concatenate({root,"/file"})
    defer delete(path)
    f,e:=os.create(path)
    testing.expect(t,e==nil)
    if e!=nil do return
    os.close(f)
    testing.expect(t,!prepare_home(path))
    testing.expect(t,!prepare_home(""))
}

@(test)
loading_dimensions :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    d:=p.display
    m:=&p.modules.media.config
    d.resize_at=200
    set_pixels(d,1280,800)
    sync_dimensions(p)
    testing.expect(t,m.width==1280 && m.height==800 && m.window_aspect==1.6)
    testing.expect(t,p.shell.screen.width==158 && d.resize_at==0)
    // Another configure can arrive while the UI registers its resources.
    d.resize_at=400
    set_pixels(d,1440,960)
    set_pixels(d,0,0)
    sync_dimensions(p)
    testing.expect(t,m.width==1440 && m.height==960 && m.window_aspect==1.5)
    testing.expect(t,p.shell.screen.width==178 && d.resize_at==0)
}

@(test)
failed_autosave :: proc(t:^testing.T) {
    home,err:=os.make_directory_temp("","save-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(home)
    defer os.remove_all(home)
    path:=strings.concatenate({home,"/baseq3/q3config.cfg"})
    defer delete(path)
    testing.expect(t,os.make_directory_all(path)==nil)
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    files.init(&p.fs,&p.engine.errors,home)
    defer files.destroy(&p.fs)
    con.modified|=c.ARCHIVE
    testing.expect(t,save_config(p)==.None && p.engine.errors.pending==.None)
    testing.expect(t,con.modified&c.ARCHIVE==0)
    testing.expect(t,os.remove_all(path)==nil)
    testing.expect(t,save_config(p)==.None && !os.exists(path))
    con.modified|=c.ARCHIVE
    testing.expect(t,save_config(p)==.None && os.exists(path))
}
