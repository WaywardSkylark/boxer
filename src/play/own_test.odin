// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:testing"
import "core:fmt"
import c "../console"
import sh "../shell"
import "../own"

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

@(test)
walk_controls :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    h:=&p.shell
    testing.expect(t,sh.init(h,&p.engine.errors)==.None)
    defer sh.destroy(h)
    h.owner=p
    testing.expect(t,display(p,false)==.None)
    defer close_display(p)
    con:=&h.console
    testing.expect(t,pad_settings(con)==.None)
    c.get(con,"r_swapInterval","0",c.ARCHIVE)
    testing.expect(t,own_settings(p)==.None && !sh.enabled(h,"r_swapInterval"))
    p.own.menu,p.own.missing_game,p.own.walking=true,true,true
    testing.expect(t,own_settings(p)==.None && sh.enabled(h,"in_joystick"))
    testing.expect(t,sh.enabled(h,"r_swapInterval"))
    sh.bind_key(h,'w',"+back")
    own_bindings(h)
    testing.expect(t,h.bindings['w']=="+back")
    testing.expect(t,h.bindings[sh.key_number("PAD0_BACK")]=="toggle cg_thirdPerson")
    // An older profile gets the new keys once, where they are free, and nothing else back.
    e,x,f5:=int('e'),sh.key_number("PAD0_X"),sh.key_number("F5")
    for k in ([]int{e,x,f5,int('d')}) do sh.bind_key(h,k,"")
    sh.bind_key(h,f5,"mine")
    testing.expect(t,new_bindings(p)==.None)
    testing.expect(t,h.bindings[e]=="ride" && h.bindings[x]=="ride" && h.bindings[f5]=="mine" && h.bindings['d']=="")
    sh.bind_key(h,e,"")
    testing.expect(t,new_bindings(p)==.None && h.bindings[e]=="")
    // From one version to the next only what came between them.
    y:=sh.key_number("PAD0_Y")
    sh.bind_key(h,y,"")
    c.set(con,"in_knownKeys","1",.Engine)
    testing.expect(t,new_bindings(p)==.None && h.bindings[y]=="callride" && h.bindings[e]=="")
    s:=&p.own.session
    s.page,s.noclip=.Walk,true
    own_input(p)
    testing.expect(t,h.catcher==0)
    pad_state(p,{},{0,-16000,16000,0,0,0})
    own.tick(s,h,16,16)
    half:=abs(s.yaw)
    testing.expect(t,half>0 && s.player.pos.x>0)
    pad_state(p,{},{0,-32767,32767,0,0,0})
    own.tick(s,h,32,16)
    testing.expect(t,abs(s.yaw)>2*half)
    c.set(con,"in_joystick","0")
    testing.expect(t,pad_settings(con)==.None && !sh.enabled(h,"in_joystick"))
}
