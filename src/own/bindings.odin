// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:strconv"
import "core:strings"
import c "../console"
import sh "../shell"

// Keyboard slots belong to actions. A pad button has one action, but more
// than one button may do the same thing. START always belongs to the menu.
@(rodata)
BUTTONS := [?]string{
    "PAD0_LEFTTRIGGER","PAD0_LEFTSHOULDER","PAD0_BACK",
    "PAD0_LEFTSTICK_CLICK","PAD0_DPAD_UP","PAD0_DPAD_LEFT","PAD0_DPAD_RIGHT","PAD0_DPAD_DOWN",
    "PAD0_RIGHTTRIGGER","PAD0_RIGHTSHOULDER","PAD0_START",
    "PAD0_Y","PAD0_X","PAD0_B","PAD0_A","PAD0_RIGHTSTICK_CLICK",
}

standard :: proc(a:Action)->[2]int {
    return {max(0,sh.key_number(a.keys[0])),max(0,sh.key_number(a.keys[1]))}
}

keyboard_key :: proc(k:int)->bool {
    return k>=9 && k<sh.key_number("PAD0_A") && k!=27 && k!=sh.key_number("DEL") && k!='`' && k!='~'
}

key_pair :: proc(con:^c.Console,a:Action)->[2]int {
    v:=c.find(con,a.name)
    if v!=nil && v.value!="" {
        if cut:=strings.index_byte(v.value,' '); cut>0 && cut<=3 && len(v.value)-cut<=4 {
            left,right:=v.value[:cut],v.value[cut+1:]
            x,ok:=strconv.parse_int(left)
            y,valid:=strconv.parse_int(right)
            if ok && valid && (x==0 || keyboard_key(x)) && (y==0 || keyboard_key(y)) do return {x,y}
        }
    }
    return standard(a)
}

button_var :: proc(name:string)->string { return fmt.tprintf("button_%s",name[5:]) }

button_action :: proc(con:^c.Console,list:[]Action,name:string)->int {
    if v:=c.find(con,button_var(name)); v!=nil && v.value!="" {
        if v.value=="none" do return -1
        for a,i in list do if a.name==v.value do return i
    }
    for a,i in list do if a.keys[2]==name || a.keys[3]==name do return i
    return -1
}

binding_keys :: proc(o:^Settings,con:^c.Console,a:Action)->(pair:[2]int) {
    if len(o.spec.actions)>0 do return key_pair(con,a)
    if o.shell==nil do return standard(a)
    i:=0
    for b,k in o.shell.bindings do if b==a.name && keyboard_key(k) {
        pair[i]=k
        i+=1
        if i==2 do break
    }
    return
}

binding_pad :: proc(o:^Settings,con:^c.Console,name:string)->int {
    list:=actions(o)
    if len(o.spec.actions)>0 || o.shell==nil do return button_action(con,list,name)
    bound:=o.shell.bindings[sh.key_number(name)]
    for a,i in list do if a.name==bound do return i
    return -1
}

store_keys :: proc(o:^Settings,con:^c.Console,a:Action,pair:[2]int) {
    if len(o.spec.actions)>0 {
        _,_=c.set(con,a.name,fmt.tprintf("%d %d",pair[0],pair[1]),.Engine)
    } else if o.shell!=nil {
        for b,k in o.shell.bindings do if b==a.name && keyboard_key(k) do sh.bind_key(o.shell,k,"")
        for k in pair do if k>0 do sh.bind_key(o.shell,k,a.name)
    }
}

assign_key :: proc(s:^Session,con:^c.Console,k:int) {
    o:=&s.settings
    list:=actions(o)
    i:=s.selected-len(MOUSE)
    if i<0 || i>=len(list) do return
    a:=list[i]
    if k!=0 {
        for other,j in list {
            pair:=binding_keys(o,con,other)
            if pair[0]==k || pair[1]==k {
                for &old in pair do if old==k do old=0
                store_keys(o,con,other,pair)
                if i!=j do o.notice=fmt.bprintf(o.note[:],"%s moved from %s to %s.",short_key(k),other.label,a.label)
            }
        }
    }
    pair:=binding_keys(o,con,a)
    pair[o.column]=k
    store_keys(o,con,a,pair)
    o.capture=false
}

assign_pad :: proc(o:^Settings,con:^c.Console,name:string,index:int) {
    if name=="PAD0_START" do return
    list:=actions(o)
    old:=binding_pad(o,con,name)
    if old==index do return
    next:=list[index].name if index>=0 else ""
    if len(o.spec.actions)>0 {
        _,_=c.set(con,button_var(name),"none" if index<0 else next,.Engine)
    } else if o.shell!=nil {
        sh.bind_key(o.shell,sh.key_number(name),next)
    }
    if old>=0 do o.notice=fmt.bprintf(o.note[:],"%s was %s. Now %s.",short_key(sh.key_number(name)),list[old].label,list[index].label if index>=0 else "unassigned")
}

restore_keys :: proc(o:^Settings,con:^c.Console) {
    pad:=o.tab==.Pad
    if pad {
        for name in BUTTONS {
            if name=="PAD0_START" do continue
            if len(o.spec.actions)>0 { c.reset(con,button_var(name),true) }
            else if o.shell!=nil {
                cmd:=""
                for a in actions(o) do if a.keys[2]==name || a.keys[3]==name do cmd=a.name
                sh.bind_key(o.shell,sh.key_number(name),cmd)
            }
        }
    } else {
        for a in actions(o) {
            if len(o.spec.actions)>0 { c.reset(con,a.name,true) }
            else { store_keys(o,con,a,standard(a)) }
        }
    }
    if pad && o.spec.sticks {
        for r in STICKS do c.reset(con,r.name,true)
    } else {
        for r in option_rows(o) do c.reset(con,r.name,true)
    }
    o.confirm=false
    o.notice="Standard controls restored."
}
