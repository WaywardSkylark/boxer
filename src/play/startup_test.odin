// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:strings"
import "core:testing"
import c "../console"
import "../files"
import sh "../shell"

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

@(test)
demo_ending :: proc(t:^testing.T) {
    home,err:=os.make_directory_temp("","ending-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(home)
    defer os.remove_all(home)
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    con.host=&p.shell
    p.shell.owner=p
    files.init(&p.fs,&p.engine.errors,home)
    defer files.destroy(&p.fs)
    // One synthetic 16x16 RoQ frame.
    b:[56]byte
    copy(b[:],"\x84\x10\xff\xff\xff\xff\x1e\x00")
    copy(b[8:],"\x01\x10\x08\x00\x00\x00\x00\x00\x10\x00\x10\x00\x08\x00\x04\x00")
    copy(b[24:],"\x02\x10\x0a\x00\x00\x00\x01\x01\x60\x70\x80\x90\x80\x80")
    copy(b[42:],"\x11\x10\x06\x00\x00\x00\x00\x00\x00\xaa")
    testing.expect(t,files.try_write_home(&p.fs,"baseq3/video/demoEnd.RoQ",b[:]))
    testing.expect(t,files.try_write_home(&p.fs,"baseq3/video/end.RoQ",b[:]))
    testing.expect(t,files.add_game(&p.fs,home,"baseq3")==.None)
    defer close_movie(p,p.fullscreen-1)
    testing.expect(t,media_command(con,{"cinematic","demoEnd.RoQ"})==.None)
    p.real+=100
    testing.expect(t,advance_movie(p,0)==0 && p.fullscreen==1)
    testing.expect(t,end_movie(p)==.None && p.fullscreen==0)
    testing.expect(t,media_command(con,{"cinematic","end.RoQ"})==.None)
    p.real+=100
    testing.expect(t,advance_movie(p,0)==2 && p.fullscreen==0)
}

// A menu may ask for the restart that loads the player's own files.
@(test)
own_config_after_a_menu :: proc(t:^testing.T) {
    home,err:=os.make_directory_temp("","own-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(home)
    defer os.remove_all(home)
    dir:=strings.concatenate({home,"/baseq3"})
    defer delete(dir)
    testing.expect(t,os.make_directory(dir)==nil)
    p:=new(Program)
    defer free(p)
    defer delete(p.script)
    p.shell.owner=p
    testing.expect(t,sh.init(&p.shell,&p.engine.errors)==.None)
    defer sh.destroy(&p.shell)
    con:=&p.shell.console
    con.read=script
    files.init(&p.fs,&p.engine.errors,home)
    defer files.destroy(&p.fs)
    testing.expect(t,files.add_game(&p.fs,home,"baseq3")==.None)
    secret,_:=c.get(con,"secret","0",c.PROTECTED)
    path:=strings.concatenate({dir,"/autoexec.cfg"})
    defer delete(path)
    for mark,i in ([]string{"",files.MODULE_MARK}) {
        text:=strings.concatenate({mark,"secret 1\nbind v secret 2\n"})
        defer delete(text)
        testing.expect(t,os.write_entire_file(path,transmute([]byte)text)==nil)
        c.set(con,"secret","0",.Engine)
        con.untrusted=true
        testing.expect(t,execute_configs(p,false)==.None && con.untrusted)
        con.untrusted=false
        testing.expect(t,secret.value==(i==0 ? "1" : "0") && p.shell.untrusted['v']==(i==1))
        sh.bind_key(&p.shell,'v',"")
    }
}

// Full pictures, the sharp filter and smoothing by proof: for a fresh start, once for a profile from before, never over a player's choice.
@(test)
own_graphics_and_profiles :: proc(t:^testing.T) {
    home,err:=os.make_directory_temp("","graphics-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(home)
    defer os.remove_all(home)
    dir:=strings.concatenate({home,"/base"})
    defer delete(dir)
    testing.expect(t,os.make_directory(dir)==nil)
    path:=strings.concatenate({dir,"/q3config.cfg"})
    defer delete(path)
    old:=string("seta r_picmip \"1\"\nseta r_ext_texture_filter_anisotropic \"0\"\nseta r_ext_max_anisotropy \"2\"\nseta r_ext_multisample \"0\"\n")
    first:=strings.concatenate({old,"seta r_knownDefaults \"1\"\n"})
    defer delete(first)
    known:=strings.concatenate({old,"seta r_knownDefaults \"2\"\n"})
    defer delete(known)
    for v in ([]struct{text:string,own:bool,want:[4]string}{
        {"",true,{"0","1","8","-1"}},
        {old,true,{"0","1","8","-1"}},
        {"seta r_picmip \"2\"\nseta r_ext_max_anisotropy \"4\"\nseta r_ext_multisample \"2\"\n",true,{"2","1","4","2"}},
        {first,true,{"1","0","2","-1"}},
        {known,true,{"1","0","2","0"}},
        {old,false,{"1","0","2","0"}},
    }) {
        testing.expect(t,os.write_entire_file(path,transmute([]byte)v.text)==nil)
        p:=new(Program)
        defer free(p)
        defer delete(p.script)
        p.shell.owner=p
        testing.expect(t,sh.init(&p.shell,&p.engine.errors)==.None)
        defer sh.destroy(&p.shell)
        con:=&p.shell.console
        con.read=script
        files.init(&p.fs,&p.engine.errors,home)
        defer files.destroy(&p.fs)
        testing.expect(t,files.add_game(&p.fs,home,"base")==.None)
        c.get(con,"r_swapInterval","0",c.ARCHIVE)
        testing.expect(t,pad_settings(con)==.None && graphics_settings(con)==.None)
        p.own.menu=v.own
        if v.own do testing.expect(t,own_settings(p)==.None)
        testing.expect(t,execute_configs(p,false)==.None && graphics_settings(con)==.None)
        for d,i in OWN_GRAPHICS do testing.expectf(t,get(p,d.name)==v.want[i],"%q: %s is %s",v.text,d.name,get(p,d.name))
    }
}

@(test)
separate_profile :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","profile-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    key:=ODIN_OS==.Windows ? "APPDATA" : "HOME"
    previous,exists:=os.lookup_env(key,context.allocator)
    defer delete(previous)
    defer { if exists { os.set_env(key,previous) } else { os.unset_env(key) } }
    os.set_env(key,root)

    parent:=strings.concatenate({root,ODIN_OS==.Windows ? "/" : "/.local/share/"})
    defer delete(parent)
    legacy:=strings.concatenate({parent,"iodinquake3/baseq3"})
    defer delete(legacy)
    testing.expect(t,prepare_home(legacy))
    sentinel:=strings.concatenate({legacy,"/q3config.cfg"})
    defer delete(sentinel)
    text:=string("seta old_profile 1\n")
    testing.expect(t,os.write_entire_file(sentinel,transmute([]byte)text)==nil)

    home:=home_directory(nil)
    defer delete(home)
    expected:=strings.concatenate({parent,"boxer"})
    defer delete(expected)
    testing.expect(t,home==expected)
    // Never touch a real profile even if setting the test environment failed.
    if home!=expected do return
    game:=strings.concatenate({home,"/baseq3"})
    defer delete(game)
    testing.expect(t,prepare_home(game))
    p:=new(Program)
    defer free(p)
    files.init(&p.fs,&p.engine.errors,home)
    defer files.destroy(&p.fs)
    testing.expect(t,files.add_game(&p.fs,home,"baseq3")==.None)
    f,found:=files.open(&p.fs,files.PROFILE_NAME)
    if found do files.close(&f)
    testing.expect(t,!found)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    con.modified|=c.ARCHIVE
    testing.expect(t,save_config(p)==.None)
    path:=strings.concatenate({game,"/q3config.cfg"})
    defer delete(path)
    testing.expect(t,os.exists(path))
    data,read_err:=os.read_entire_file(sentinel,context.allocator)
    defer delete(data)
    testing.expect(t,read_err==nil && string(data)==text)
}
