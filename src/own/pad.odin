// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "../core"
import "../files"
import "../render/api"
import sh "../shell"

SPOTS :: 18
@(rodata)
SHEETS := [?]string{"frame","font","tab","line"}
Style :: struct {
    folder:string,
    title,subtitle:string,
    version:bool, // show the installed package version on the title page
    paper_image:string,
    song:struct { intro,loop:string }, // sound files for the menu. The second repeats
    logo,illustration,pause_sheet:Tile,
    ink,paper,accent,selected,tab:api.Color,
    font:Font,
    pad,lines:Tile,
    spots:[SPOTS]Spot,
}
Font :: struct {
    advances:[96]u8, // ASCII from space, 16 by 8 cells
    em,pen,baseline:f32,
}
Tile :: struct { name:string, x,y,w,h:f32 }
Spot :: struct { tile:Tile, x,y,w,h,inner:f32 }

themed :: proc(s:^Session)->bool { return s.settings.spec.style!=nil && s.settings.pictures[1]!=0 && (s.settings.pictures[0]!=0 || s.page!=.Settings && s.menu_art.paper!=0) }

pad_name :: proc(i:int)->string {
    slots:=[SPOTS]int{0,1,2,4,5,7,6,-1,3,8,9,10,11,13,14,12,-1,15}
    if slots[i]<0 do return ""
    return BUTTONS[slots[i]]
}

pad_assets :: proc(s:^Session,spec:Options,fs:^files.System,r:^api.Calls)->core.Kind {
    style:=spec.style
    if r.register_native==nil || style==nil do return .None
    if s.page!=.Settings && s.page!=.Main && s.page!=.Pause && s.page!=.Match do return .None
    load :: proc(r:^api.Calls,id:^api.Handle,path:string)->core.Kind {
        if path!="" && id^==0 do id^=r.register_native(r.data,path) or_return
        return .None
    }
    if s.page!=.Settings do load(r,&s.menu_art.paper,style.paper_image) or_return
    if s.page==.Main {
        load(r,&s.menu_art.logo,style.logo.name) or_return
        load(r,&s.menu_art.illustration,style.illustration.name) or_return
    }
    if s.page==.Pause do load(r,&s.menu_art.pause,style.pause_sheet.name) or_return
    for &pic,i in s.settings.pictures {
        if i==0 && s.page!=.Settings && s.menu_art.paper!=0 do continue
        if pic!=0 || i>=4 && (s.page!=.Settings || s.settings.tab!=.Pad) do continue
        part:=SHEETS[i] if i<len(SHEETS) else style.pad.name if i==4 else style.lines.name if i==5 else style.spots[i-6].tile.name
        if part=="" do continue
        name:=fmt.tprintf("%s/%s",style.folder,part)
        if has(fs,fmt.tprintf("%s.tga",name)) do pic=r.register_native(r.data,name) or_return
    }
    return .None
}

pad_at :: proc(o:^Settings,x,y:f32)->int {
    if y>=635 && y<695 && x>=18 && x<1018 do return min(3,int((x-18)/250)) if x<768 else len(PAD)+SPOTS
    for i in 0..<SPOTS {
        dx:=x-42-957*f32(i/9)
        if dx>=0 && dx<239+17*f32(i/9) && abs(y-137-56*f32(i%9))<=20 do return i+len(PAD)
    }
    if o.spec.style==nil do return -1
    // A click target sits inside each stick. Test it before the rim.
    for pass in 0..=1 {
        for t,i in o.spec.style.spots {
            if (t.inner>0)!=(pass==1) do continue
            dx,dy:=abs(x-320-t.x),abs(y-120-t.y)
            if dx<=t.w && dy<=t.h && dx*dx+dy*dy>=t.inner*t.inner do return i+len(PAD)
        }
    }
    return -1
}

layer :: proc(d:Canvas,id:int,t:Tile)->core.Kind {
    if pic:=d.s.settings.pictures[id]; pic!=0 do picture(d,pic,t.x,t.y,t.w,t.h,{1,1,1,1}) or_return
    return .None
}

draw_pad :: proc(d:Canvas,h:^sh.Shell)->core.Kind {
    s:=d.s
    o:=&s.settings
    labels:=[SPOTS]string{"LT","LB","Back","D Up","D Left","D Down","D Right","L Stick","L3","RT","RB","Start","Y","B","A","X","R Stick","R3"}
    style:=palette(s)
    layer(d,4,style.pad) or_return
    layer(d,5,style.lines) or_return
    for label,i in labels {
        name:=pad_name(i)
        effect:="Menu"
        lit:=s.selected==i+len(PAD)
        if name=="" {
            effect="Move" if i==7 else "Look"
            first:=sh.key_number("PAD0_LEFTSTICK_LEFT" if i==7 else "PAD0_RIGHTSTICK_LEFT")
            for pressed in h.down[first:first+4] do lit|=pressed
        } else {
            lit=lit || h.down[sh.key_number(name)]
            if name!="PAD0_START" {
                index:=binding_pad(o,&h.console,name)
                effect=actions(o)[index].label if index>=0 else "Nothing"
            }
        }
        if lit do layer(d,i+6,style.spots[i].tile) or_return
        x,y:=42+957*f32(i/9),117+56*f32(i%9)
        if themed(s) {
            x=43 if i<9 else 1016
            lettering(d,x,y+20,23,label,style.accent if lit else style.tab,82) or_return
            lettering(d,x+88,y+20,23,effect,style.accent if lit else style.ink,146,false,lit) or_return
            continue
        }
        picture(d,s.white,x-2,y-2,243,44,style.accent if lit else style.ink) or_return
        picture(d,s.white,x,y,239,40,style.selected if lit else style.paper) or_return
        picture(d,s.white,x,y,82,40,style.accent if lit else style.ink) or_return
        lettering(d,x+41,y+20,17,label,style.paper,79,true) or_return
        lettering(d,x+89,y+20,19,effect,style.ink,146) or_return
    }
    for i in 0..<5 {
        x:=18+250*f32(i)
        lit:=s.selected==i && i<3 || i==3 && s.selected==SPOTS+len(PAD)
        value:="Back to standard" if i==3 else "Esc / B  Back"
        if i<3 {
            v:=option_number(&h.console,option_rows(o)[i])
            value=fmt.tprintf("-  Speed %.0f  +",v) if i==0 else fmt.tprintf("Invert  %s","On" if v>0 else "Off") if i==1 else fmt.tprintf("-  Dead zone %.0f%%  +",v*100)
            if o.spec.sticks && i==0 do value="Sticks  >"
        }
        if themed(s) {
            lettering(d,x+122,663,22,value,style.accent if lit else style.ink,215,true,lit) or_return
            continue
        }
        picture(d,s.white,x+12,642,221,43,style.selected if lit else style.ink) or_return
        lettering(d,x+122,663,19,value,style.ink if lit else style.paper,215,true) or_return
    }
    if o.notice!="" {
        if themed(s) do return lettering(d,640,616,20,o.notice,style.accent,710,true)
        picture(d,s.white,280,591,720,34,style.ink) or_return
        lettering(d,640,608,19,o.notice,style.paper,710,true) or_return
    }
    return .None
}

// Show the raw deflection, including drift the dead zone removes in play.
draw_sticks :: proc(d:Canvas,h:^sh.Shell)->core.Kind {
    disc :: proc(d:Canvas,x,y,r:f32,ink:api.Color)->core.Kind {
        for i in 0..<int(r) {
            t:=f32(i)+0.5
            w:=math.sqrt(r*r-t*t)
            picture(d,d.s.white,x-w,y+t-0.5,2*w,1,ink) or_return
            picture(d,d.s.white,x-w,y-t-0.5,2*w,1,ink) or_return
        }
        return .None
    }
    style:=palette(d.s)
    y:=row_top(d.s)+352
    lettering(d,126,y-15,26,"Sticks",style.ink if themed(d.s) else style.paper,190) or_return
    lettering(d,126,y+18,19,"D-pad to adjust",style.ink if themed(d.s) else style.paper,220) or_return
    for name,i in ([2]string{"Move","Aim"}) {
        x:=f32(504+378*i)
        zone:=option_number(&h.console,STICKS[4-i])
        disc(d,x,y,60,style.ink) or_return
        disc(d,x,y,57,style.paper) or_return
        disc(d,x,y,math.round(57*zone),style.selected) or_return
        pos:=[2]f32{f32(h.sticks[2*i]),f32(h.sticks[2*i+1])}/32767
        pos*=57/max(1,math.sqrt(pos.x*pos.x+pos.y*pos.y))
        disc(d,x+pos.x,y+pos.y,5,style.accent) or_return
        lettering(d,x+80,y,22,fmt.tprintf("%s  %.0f%%",name,100*zone),style.ink if themed(d.s) else style.paper,178) or_return
    }
    return .None
}
