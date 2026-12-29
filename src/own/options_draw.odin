// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "../core"
import "../render/api"
import sh "../shell"

draw_options :: proc(d:Canvas,h:^sh.Shell)->core.Kind {
    s:=d.s
    o:=&s.settings
    card:=themed(s)
    style:=palette(s)
    dark,gold,pale:=style.ink,style.selected,style.paper
    n:=option_count(o)
    if card {
        picture(d,o.pictures[0],0,0,1280,720,{1,1,1,1}) or_return
    } else {
        if o.from!=.Pause do picture(d,s.background,0,0,1280,720,{1,1,1,1}) or_return
        picture(d,s.white,0,0,1280,720,{0.01,0.025,0.05,0.70}) or_return
        if o.tab!=.Pad do text(d,100,34,46,"Settings") or_return
        if n>VISIBLE && o.tab!=.Pad do text(d,1030,50,22,fmt.tprintf("%02d / %02d",s.selected+1,n),pale) or_return
    }
    tabs:=[5]string{"Video","Sound","Keys + mouse","Pad","Game"}
    for name,i in tabs[:4+int(len(o.spec.game)>0)] {
        active:=Tab(i)==o.tab
        if card {
            x:=330+158*f32(i)
            if active do highlight(d,x-12,28,174,52) or_return
            lettering(d,x+75,55,23,name,dark,140,true) or_return
        } else {
            x:=100+216*f32(i)
            y:=f32(34) if o.tab==.Pad else f32(106)
            picture(d,s.white,x,y,211,48,gold if active else dark) or_return
            text(d,x+106-6*f32(len(name)),y+12,24,name,dark if active else pale) or_return
        }
    }
    pad:=o.tab==.Pad && !o.sticks
    if pad { draw_pad(d,h) or_return } else {
        help:=""
        rows:=option_rows(o)
        for i in s.first..<min(s.first+VISIBLE,n) {
            y:=row_top(s)+47*f32(i-s.first)
            here:=i==s.selected
            fg:=dark if here else api.Color{1,1,1,1}
            accent:=dark if here else gold
            if card {
                fg=style.accent if here else dark
                accent=style.accent if here else style.tab
                if here do highlight(d,102,y+2,428,40) or_return
            } else {
                picture(d,s.white,100,y,1076,44,api.Color{0.98,0.91,0.70,1} if here else api.Color{0.035,0.065,0.1,0.82}) or_return
            }
            label,value:string
            if i<len(rows) {
                r:=rows[i]
                label=r.label
                if here do help=r.help
                v:=option_number(&h.console,r)
                switch r.name {
                case "":
                    value=">"
                    if o.screen==o.draft {fg,accent={0.42,0.49,0.53,1},{0.42,0.49,0.53,1}}
                case "com_maxfps":value="Off" if v==0 else fmt.tprintf("%.0f",v)
                case "r_night":value="On" if o.draft.night!=0 else "Off"
                case "r_fullscreen":value="On" if o.draft.full else "Off"
                case "r_mode":value="Desktop" if o.draft.size.x==0 else fmt.tprintf("%d x %d",o.draft.size.x,o.draft.size.y)
                case "r_ext_multisample":v=f32(o.draft.smooth);value="Auto" if v<0 else "Off" if v<2 else "2x" if v<4 else "4x"
                case:
                    if r.labels[0]!="" { value=r.labels[int(v>0)] }
                    else if r.low==0 && r.high==1 && r.step==1 {value="On" if v>0 else "Off"}
                    else {
                        f:=(v-r.low)/(r.high-r.low)
                        picture(d,s.white,600,y+19,350,6,api.Color{0.70,0.72,0.77,1} if card else api.Color{0.28,0.36,0.42,1}) or_return
                        if f>0 do picture(d,s.white,600,y+19,350*f,6,accent) or_return
                        picture(d,s.white,600+350*f-4,y+12,8,20,accent) or_return
                        value=fmt.tprintf("%.0f%%",v*100) if r.high<=1 else fmt.tprintf("%.0f",v) if r.step>=1 else fmt.tprintf("%.2f",v)
                    }
                }
                if r.name=="j_aimCurve" {
                    labels:=[5]string{"Even","Light","Medium","Soft","Soft in the middle"}
                    value=labels[int(v)]
                }
                if r.name=="j_aimX" || r.name=="j_aimY" {
                    value=fmt.tprintf("%.0f    (%.0f deg/s)",v,sh.stick_speed(v,r.name=="j_aimY"))
                }
            } else if i==n-1 {
                label="Back to standard"
                if here do help="Restore the standard controls for this device."
            } else {
                a:=actions(o)[i-len(rows)]
                label=a.label
                if here do help="Select a slot and press a new key. Delete or pad Y clears the slot."
                keys:=binding_keys(o,&h.console,a)
                for j in 0..<2 {
                    x:=f32(602+276*j)
                    selected:=here && o.column==j
                    if selected && !card do picture(d,s.white,x,y+4,260,36,dark) or_return
                    key:=short_key(keys[j])
                    ink:=gold if selected else fg
                    if card do ink=style.accent if selected else style.tab
                    lettering(d,x+130,y+22,22,key,ink,250,true,selected && card) or_return
                }
            }
            lettering(d,124,y+22,23,label,fg,460) or_return
            if value!="" do lettering(d,1064,y+22,22,value,accent,206,true) or_return
        }
        if o.sticks do draw_sticks(d,h) or_return
        if n>VISIBLE do picture(d,s.white,1184,row_top(s)+420*f32(s.first)/f32(n),6,420*VISIBLE/f32(n),style.accent) or_return
        lettering(d,104,row_top(s)+446,21,o.notice if o.notice!="" else help,dark if card else gold,1070) or_return
        if !card do picture(d,s.white,52,642,1176,44,dark) or_return
        lettering(d,104,664,19,"Tab / LB RB   Pages     Arrows   Change     Enter / A   Select",dark if card else pale,785) or_return
        if n>VISIBLE && card do lettering(d,904,664,19,fmt.tprintf("%d / %d",s.selected+1,n),style.tab,100,true) or_return
        lettering(d,1112,664,19,"Esc / B   Back",style.tab if card else gold,210,true) or_return
    }
    option_dialog(d) or_return
    if s.pointing && s.cursor!=0 do picture(d,s.cursor,s.x,s.y,32,32,{1,1,1,1}) or_return
    return .None
}

option_dialog :: proc(d:Canvas)->core.Kind {
    s:=d.s
    o:=&s.settings
    style:=palette(s)
    if !o.capture && !o.confirm && !o.picking && o.remaining==0 do return .None
    card:=themed(s)
    ink:=style.ink if card else style.paper
    heading:=style.tab if card else style.selected
    picture(d,s.white,0,0,1280,720,api.Color{0.09,0.10,0.20,0.54} if card else api.Color{0,0,0,0.75}) or_return
    if o.picking {
        dialog_paper(d,285,48,710,625) or_return
        name:=short_key(sh.key_number(pad_name(s.selected-len(PAD))))
        lettering(d,319,80,26,fmt.tprintf("%s   Choose action",name),ink,648) or_return
        for i in 0..=len(actions(o))-pad_first(o) {
            x,y:=choice_pos(o,i)
            index:=pad_first(o)+i-1
            if o.spec.practice>0 && index==o.spec.practice do lettering(d,314,y-18,18,"PRACTICE",heading,300) or_return
            label:=actions(o)[index].label if i>0 else "Nothing"
            if i==o.choice do highlight(d,x,y,334,38) or_return
            lettering(d,x+14,y+19,22,label,style.ink if i==o.choice else ink,305) or_return
        }
        return lettering(d,316,651,19,"Enter / A   Choose       Esc / B   Cancel",ink,650)
    }
    dialog_paper(d,210,256,860,204) or_return
    if o.capture {
        lettering(d,258,312,29,fmt.tprintf("Press a key for %s",actions(o)[s.selected-len(MOUSE)].label),heading,765) or_return
        return lettering(d,258,391,22,"Esc / B   Cancel       Delete / Y   Clear",ink,765)
    }
    title:="Restore standard controls for this device?"
    if o.remaining>0 do title=fmt.tprintf("Keep this display? Reverting in %d s.",(o.remaining+999)/1000)
    lettering(d,640,311,28,title,ink,790,true) or_return
    highlight(d,365,365,261,60) or_return
    if !card do picture(d,s.white,654,365,261,60,style.paper) or_return
    lettering(d,495,395,22,"Enter / A   Yes",style.ink,250,true) or_return
    return lettering(d,784,395,22,"Esc / B   Cancel",style.ink,250,true)
}

underline :: proc(d:Canvas,x,y,w:f32)->core.Kind {
    if id:=d.s.settings.pictures[3]; id!=0 do return picture(d,id,x,y,w,6,{1,1,1,1})
    return .None
}

highlight :: proc(d:Canvas,x,y,w,h:f32)->core.Kind {
    if id:=d.s.settings.pictures[2]; themed(d.s) && id!=0 do return picture(d,id,x,y,w,h,{1,1,1,1})
    return picture(d,d.s.white,x,y,w,h,palette(d.s).selected)
}

dialog_paper :: proc(d:Canvas,x,y,w,h:f32)->core.Kind {
    if !themed(d.s) do return picture(d,d.s.white,x,y,w,h,palette(d.s).ink)
    picture(d,d.s.white,x+4,y+6,w,h,{0.08,0.09,0.14,0.28}) or_return
    return paper(d,x,y,w,h)
}

// Sample below the header, leaving the settings tabs off other sheets.
paper :: proc(d:Canvas,x,y,w,h:f32)->core.Kind {
    white:=api.Color{1,1,1,1}
    if id:=d.s.menu_art.paper; id!=0 do return picture(d,id,x,y,w,h,white)
    d.r.set_color(d.r.data,&white) or_return
    return d.r.draw_stretch_pic(d.r.data,d.left+x*d.scale,d.top+y*d.scale,w*d.scale,h*d.scale,
        0.1,0.18,0.9,0.98,d.s.settings.pictures[0])
}

@(rodata)
PLAIN:=Style{tab={0.06,0.22,0.47,1},ink={0.035,0.055,0.09,1},selected={1,0.84,0.45,1},paper={0.78,0.86,0.91,1},accent={0.8,0.55,0.16,1}}
palette :: proc(s:^Session)->^Style { return s.settings.spec.style if themed(s) else &PLAIN }
row_top :: proc(s:^Session)->f32 { return 125 if themed(s) else 173 }

lettering :: proc(d:Canvas,x,y,size:f32,str:string,color:api.Color,limit:f32,centre:=false,marked:=false)->core.Kind {
    font:=&palette(d.s).font
    if font.em<=0 {
        h:=min(size,limit*2/f32(max(1,len(str))))
        return text(d,x-(h*f32(len(str))/4 if centre else 0),y-h/2,h,str,color)
    }
    wide:=f32(0)
    for ch in str do wide+=f32(font.advances[clamp(ch,32,126)-32])
    scale:=min(size/font.em,limit/max(1,wide))
    pen:=x-(scale*wide/2 if centre else 0)
    if marked do underline(d,pen,y+13,wide*scale) or_return
    top:=d.top+d.scale*(y+(font.em*0.36-font.baseline)*scale)
    span:=64*scale*d.scale
    ink:=color
    d.r.set_color(d.r.data,&ink) or_return
    for ch in str {
        i:=clamp(ch,32,126)-32
        if i>0 {
            u,v:=f32(i%16)/16,f32(i/16)/8
            d.r.draw_stretch_pic(d.r.data,d.left+d.scale*(pen-font.pen*scale),top,span,span,u,v,u+1.0/16,v+1.0/8,d.s.settings.pictures[1]) or_return
        }
        pen+=scale*f32(font.advances[i])
    }
    return .None
}
