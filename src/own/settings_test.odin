// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "../core"
import c "../console"
import sh "../shell"

@(test)
options_navigation :: proc(t:^testing.T) {
    e:core.Errors
    h:=new(sh.Shell)
    defer free(h)
    testing.expect(t,sh.init(h,&e)==.None)
    defer sh.destroy(h)
    con:=&h.console
    a:=[]Action{{"Hop","key_hop",{"w","","PAD0_A",""}},{"Fly","key_fly",{"e","","PAD0_RIGHTTRIGGER",""}}}
    s:=new(Session)
    defer free(s)
    o:=&s.settings
    o.shell=h
    o.spec={actions=a,game=[]Setting{{"Example","example","",0,1,1,{}}}}
    testing.expect(t,register_options(con,o.spec)==.None)
    c.get(con,"s_volume","0.8",c.ARCHIVE)
    c.get(con,"example","0",c.ARCHIVE)
    page(s,.Pause,3)
    press :: proc(s:^Session,keys:..string) {
        for name in keys do key(s,&s.settings.shell.console,sh.key_number(name))
    }
    press(s,"ENTER","PAD0_RIGHTSHOULDER")
    testing.expect(t,s.page==.Settings && o.tab==.Sound)
    pointer(s,775,192)
    press(s,"MOUSE1")
    testing.expect(t,c.find(con,"s_volume").number==0.5 && s.cue==1)
    press(s,"TAB","DOWNARROW","DOWNARROW","RIGHTARROW","ENTER","ESCAPE")
    testing.expect(t,!o.capture && key_pair(con,a[0])==[2]int{'w',0})
    press(s,"ENTER","e")
    testing.expect(t,key_pair(con,a[0])==[2]int{'w','e'} && key_pair(con,a[1])==[2]int{} && o.notice!="")
    press(s,"PAD0_Y")
    testing.expect(t,key_pair(con,a[0])==[2]int{'w',0})
    press(s,"ENTER","MOUSE2")
    testing.expect(t,key_pair(con,a[0])[1]==sh.key_number("MOUSE2"))
    press(s,"DOWNARROW","DOWNARROW","ENTER","PAD0_B")
    testing.expect(t,key_pair(con,a[1])[0]==0)
    press(s,"ENTER","PAD0_A")
    testing.expect(t,key_pair(con,a[1])[0]=='e')
    pointer(s,780,124)
    press(s,"MOUSE1")
    testing.expect(t,o.tab==.Pad)
    pointer(s,1070,137)
    press(s,"MOUSE1")
    testing.expect(t,o.picking && o.choice==2)
    press(s,"PAD0_DPAD_LEFT","PAD0_A")
    testing.expect(t,button_action(con,a,"PAD0_RIGHTTRIGGER")==0 && o.notice!="")
    press(s,"DEL")
    testing.expect(t,button_action(con,a,"PAD0_RIGHTTRIGGER")== -1)
    pointer(s,1120,249)
    press(s,"MOUSE1")
    testing.expect(t,!o.picking)
    press(s,"TAB","ENTER")
    testing.expect(t,o.tab==.Game && c.find(con,"example").integer==1)
    press(s,"PAD0_B")
    testing.expect(t,s.page==.Pause && s.selected==3)
    c.set(con,a[0].name,"-1 4000000",.Engine)
    testing.expect(t,key_pair(con,a[0])==[2]int{'w',0})
}

@(test)
safe_resolution :: proc(t:^testing.T) {
    e:core.Errors
    con:=new(c.Console)
    defer free(con)
    c.init(con,&e)
    defer c.destroy(con)
    c.get(con,"r_mode","-2",c.ARCHIVE|c.LATCH)
    c.get(con,"r_fullscreen","0",c.ARCHIVE)
    c.get(con,"r_availableModes","0x0 junk 1111x777 1111x777 -1024x240",0)
    s:=new(Session)
    defer free(s)
    open_settings(s,con)
    o:=&s.settings
    testing.expect(t,o.count==5 && o.modes[1]==[2]i32{1111,777})
    for keep in ([2]bool{false,true}) {
        s.selected=0
        key(s,con,sh.key_number("RIGHTARROW"))
        key(s,con,sh.key_number("DOWNARROW"))
        key(s,con,13)
        s.selected=len(VIDEO)-1
        key(s,con,13)
        preview_tick(s,con,9999)
        testing.expect(t,o.remaining==1 && c.find(con,"r_mode").integer== -2 && c.find(con,"r_fullscreen").integer==0)
        if keep do key(s,con,13)
        preview_tick(s,con,1)
        testing.expect(t,o.remaining==0 && o.draft==o.screen && o.screen.full==keep)
    }
    testing.expect(t,c.find(con,"r_mode").integer== -1 && c.find(con,"r_customwidth").integer==1111)
}

@(test)
stick_click_before_rim :: proc(t:^testing.T) {
    style:Style
    style.spots[7]={x=205,y=346,w=69,h=69,inner=41}
    style.spots[8]={x=205,y=342,w=40,h=40}
    o:=Settings{spec={style=&style}}
    // The upper part of the click overlaps the ring's inner edge.
    testing.expect(t,pad_at(&o,525,424)==len(PAD)+8)
    testing.expect(t,pad_at(&o,470,467)==len(PAD)+7)
}

@(test)
game_sound_rows :: proc(t:^testing.T) {
    o:=Settings{tab=.Sound}
    testing.expect(t,len(option_rows(&o))==len(SOUND))
    o.spec.sound=[]Setting{SOUND[0],SOUND[1],{"Effects","effects","",0,1,0.05,{}}}
    testing.expect_value(t,option_rows(&o)[2].name,"effects")
}
