// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:math"
import c "../console"
import sh "../shell"

tab_at :: proc(s:^Session)->int {
    top:=f32(34) if themed(s) || s.settings.tab==.Pad else f32(106)
    left:=f32(330) if themed(s) else f32(100)
    width:=f32(158) if themed(s) else f32(216)
    if s.y<top || s.y>=top+48 || s.x<left do return -1
    i:=int((s.x-left)/width)
    if i<4+int(len(s.settings.spec.game)>0) do return i
    return -1
}

pad_first :: proc(o:^Settings)->int {
    if len(o.spec.actions)==0 do return 4
    return o.spec.directions
}

choice_pos :: proc(o:^Settings,i:int)->(x,y:f32) {
    first:=o.spec.practice-pad_first(o)+1
    training:=o.spec.practice>0 && i>=first
    slot:=i-first if training else i
    x=300+340*f32(slot%2)
    y=111+40*f32(slot/2)
    if training do y+=40*f32((first+1)/2)+36
    return
}

choice_at :: proc(s:^Session)->int {
    o:=&s.settings
    for i in 0..=len(actions(o))-pad_first(o) {
        x,y:=choice_pos(o,i)
        if s.x>=x && s.x<x+334 && s.y>=y && s.y<y+38 do return i
    }
    return -1
}

option_pointer :: proc(s:^Session)->bool {
    o:=&s.settings
    if o.capture || o.confirm || o.remaining>0 do return false
    if o.picking {
        if i:=choice_at(s); i>=0 { o.choice=i; return true }
        return false
    }
    if o.drag && o.shell!=nil && o.shell.down[sh.key_number("MOUSE1")] {
        rows:=option_rows(o)
        if s.selected<len(rows) do adjust(s,&o.shell.console,rows[s.selected],1,true)
        return true
    }
    o.drag=false
    if tab_at(s)>=0 do return true
    x,y:=s.x,s.y
    if o.tab==.Pad && !o.sticks {
        i:=pad_at(o,x,y)
        if i<0 do return false
        s.selected=i
        return true
    }
    i:=int(math.floor((y-row_top(s))/47))
    if i<0 || i>=VISIBLE || s.first+i>=option_count(o) || x<100 || x>1180 do return false
    s.selected=s.first+i
    o.column=int(x>=870)
    return true
}

option_key :: proc(s:^Session,con:^c.Console,k:int) {
    if k<0 || k>=sh.KEY_COUNT do return
    o:=&s.settings
    num :: sh.key_number
    click:=k==num("MOUSE1")
    back:=k==27 || k==num("PAD0_B") || k==num("MOUSE2") || k==num("PAD0_START")
    accept:=k==13 || k==32 || k==num("PAD0_A")
    clear_key:=k==num("DEL") || k==num("PAD0_Y")
    if !click do s.pointing=false
    o.drag=false
    if o.capture {
        if k==27 || k==num("PAD0_B") || k==num("PAD0_START") { o.capture=false; return }
        if clear_key { assign_key(s,con,0) }
        else if keyboard_key(k) { assign_key(s,con,k) }
        return
    }
    if o.confirm || o.remaining>0 {
        if click && s.y>=365 && s.y<=425 {
            accept=s.x>=365 && s.x<626
            back=s.x>=654 && s.x<915
        }
        if !accept && !back do return
        if o.confirm {
            if accept do restore_keys(o,con)
            o.confirm=false
        } else { finish_preview(o,con,accept) }
        return
    }
    // Let both sticks move freely during the drift check.
    if o.sticks && k>=num("PAD0_LEFTSTICK_LEFT") && k<=num("PAD0_RIGHTSTICK_DOWN") do return
    vertical,horizontal:=0,0
    switch k {
    case num("DOWNARROW"),num("MWHEELDOWN"),num("PAD0_DPAD_DOWN"),num("PAD0_LEFTSTICK_DOWN"):vertical=1
    case num("UPARROW"),num("MWHEELUP"),num("PAD0_DPAD_UP"),num("PAD0_LEFTSTICK_UP"):vertical= -1
    case num("LEFTARROW"),num("PAD0_DPAD_LEFT"),num("PAD0_LEFTSTICK_LEFT"):horizontal= -1
    case num("RIGHTARROW"),num("PAD0_DPAD_RIGHT"),num("PAD0_LEFTSTICK_RIGHT"):horizontal=1
    }
    if o.picking {
        if back || click && choice_at(s)<0 { o.picking=false; return }
        n:=len(actions(o))-pad_first(o)+1
        o.choice=(o.choice+2*vertical+horizontal+n)%n
        if click do o.choice=choice_at(s)
        if accept || click || clear_key {
            assign_pad(o,con,pad_name(s.selected-len(PAD)),-1 if clear_key || o.choice==0 else o.choice-1+pad_first(o))
            o.picking=false
        }
        return
    }
    if back || click && s.y>=644 && s.x>=1018 {
        if o.sticks { o.sticks=false; s.selected=0; return }
        page(s,o.from,o.row)
        return
    }
    o.notice=""
    if click {
        if tab:=tab_at(s); tab>=0 { choose_tab(s,tab);return }
        if !option_pointer(s) do return
    }
    if k==9 || k==num("PAD0_RIGHTSHOULDER") { choose_tab(s,int(o.tab)+1);return }
    if k==num("PAD0_LEFTSHOULDER") { choose_tab(s,int(o.tab)-1);return }
    n:=option_count(o)
    if vertical!=0 {
        s.selected=(s.selected+vertical+n)%n
        s.first=0 if o.tab==.Pad else clamp(s.first,s.selected-VISIBLE+1,s.selected)
        return
    }
    rows:=option_rows(o)
    i:=s.selected
    if i<len(rows) {
        if !accept && !click && horizontal==0 do return
        row:=rows[i]
        if o.tab==.Pad && row.name=="" { o.sticks=true; return }
        if row.name=="" && horizontal!=0 do return
        o.drag=click && slider(row) && (o.tab!=.Pad || o.sticks) && s.x>=580 && s.x<=968
        delta:= -1 if horizontal<0 else 1
        if click && !o.drag && slider(row) {
            mid:=f32(775) if o.tab!=.Pad || o.sticks else 143+250*f32(i)
            if s.x<mid do delta= -1
        }
        adjust(s,con,row,delta,o.drag)
    } else if i==n-1 {
        if accept || click do o.confirm=true
    } else if o.tab==.Keys {
        if horizontal!=0 do o.column=1-o.column
        if clear_key do assign_key(s,con,0)
        if accept || click do o.capture=true
    } else {
        if horizontal!=0 {
            s.selected=len(PAD)+(i-len(PAD)+9)%SPOTS
            return
        }
        name:=pad_name(i-len(PAD))
        if name=="" && o.spec.sticks && (accept || click) {
            o.sticks=true
            s.selected=4 if i==len(PAD)+7 else 0
            return
        }
        if name=="" || name=="PAD0_START" do return
        if clear_key do assign_pad(o,con,name,-1)
        if accept || click {
            o.choice=max(0,binding_pad(o,con,name)+1-pad_first(o))
            o.picking=true
        }
    }
}
