// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:fmt"
import "core:math"
import "../core"
import "../render/api"
import sh "../shell"
import "move"

// Five columns per letter, low bit at the top. Used only if the package
// containing the font is absent, so the recovery message still works.
emergency_font :: proc()->[]byte {
    alphabet := "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.:/-_<>?"
    shapes:=[?][5]u8{
        {126,9,9,9,126},{127,73,73,73,54},{62,65,65,65,34},{127,65,65,34,28},
        {127,73,73,73,65},{127,9,9,9,1},{62,65,73,73,122},{127,8,8,8,127},
        {65,65,127,65,65},{32,64,64,64,63},{127,8,20,34,65},{127,64,64,64,64},
        {127,2,12,2,127},{127,4,8,16,127},{62,65,65,65,62},{127,9,9,9,6},
        {62,65,81,33,94},{127,9,25,41,70},{38,73,73,73,50},{1,1,127,1,1},
        {63,64,64,64,63},{31,32,64,32,31},{127,32,24,32,127},{99,20,8,20,99},
        {3,4,120,4,3},{97,81,73,69,67},{62,81,73,69,62},{0,66,127,64,0},
        {98,81,73,73,70},{34,65,73,73,54},{24,20,18,127,16},{39,69,69,69,57},
        {62,73,73,73,50},{1,113,9,5,3},{54,73,73,73,54},{38,73,73,73,62},
        {0,96,96,0,0},{0,54,54,0,0},{96,16,8,4,3},{8,8,8,8,8},{64,64,64,64,64},
        {8,20,34,65,0},{0,65,34,20,8},{2,1,81,9,6},
    }
    pixels:=make([]byte,256*256*4,context.temp_allocator)
    for i in 0..<128 {
        ch:=i>=97 && i<=122 ? i-32 : i
        for glyph,k in shapes {
            if int(alphabet[k])!=ch do continue
            for bits,x in glyph {
                for y in 0..<7 {
                    if bits&(1<<uint(y))==0 do continue
                    pos:=((i/16*16+y*2+1)*256+i%16*16+x*2+3)*4
                    for d in ([4]int{0,4,1024,1028}) {
                        for j in 0..<4 do pixels[pos+d+j]=255
                    }
                }
            }
        }
    }
    return pixels
}

Canvas :: struct { r:^api.Calls, s:^Session, scale,left,top:f32 }
canvas :: proc(r:^api.Calls,s:^Session,w,h:i32)->Canvas {
    scale:=min(f32(w)/1280,f32(h)/720)
    return {r,s,scale,(f32(w)-1280*scale)/2,(f32(h)-720*scale)/2}
}

picture :: proc(d:Canvas,id:api.Handle,x,y,w,h:f32,color:api.Color)->core.Kind {
    r:=d.r
    tint:=color
    r.set_color(r.data,&tint) or_return
    return r.draw_stretch_pic(r.data,d.left+x*d.scale,d.top+y*d.scale,w*d.scale,h*d.scale,0,0,1,1,id)
}

text :: proc(d:Canvas,x,y,size:f32,str:string,color:=api.Color{1,1,1,1})->core.Kind {
    r:=d.r
    tint:=color
    r.set_color(r.data,&tint) or_return
    for i in 0..<len(str) {
        ch:=str[i]
        if ch==32 do continue
        u,v:=f32(ch&15)/16,f32(ch>>4)/16
        r.draw_stretch_pic(r.data,math.round(d.left+(x+f32(i)*size*0.5)*d.scale),math.round(d.top+y*d.scale),
            size*0.5*d.scale,size*d.scale,u,v,u+1.0/16,v+1.0/16,d.s.font) or_return
    }
    return .None
}

draw :: proc(d:Canvas,shell:^sh.Shell,ms:int)->core.Kind {
    s,r:=d.s,d.r
    if r.draw_stretch_pic==nil || d.scale<=0 || s.page==.Match do return .None
    if s.page==.Walk {
        if sh.enabled(shell,"showmove") {
            p:=s.player
            label:=fmt.tprintf("%.0f %.0f %.0f   %.0f u/s   %d ms",p.pos.x,p.pos.y,p.pos.z,move.length(p.velocity),ms)
            picture(d,s.white,16,16,610,38,{0,0,0,0.8}) or_return
            text(d,26,24,21,label) or_return
        }
        if s.noclip do text(d,26,65,22,"Noclip") or_return
        plan_label(d) or_return
        if !s.hand.mounted do hand_display(d,sh.enabled(shell,"cg_thirdPerson")) or_return
        return .None
    }
    if s.page==.Settings do return draw_options(d,shell)
    if themed(s) && (s.page==.Main || s.page==.Pause) do return paper_menu(d)
    if s.page!=.Pause {
        picture(d,s.background,0,0,1280,720,{1,1,1,1}) or_return
    }
    picture(d,s.white,0,0,1280,720,{0.02,0.04,0.07,0.69}) or_return
    headings:=[4]string{"Boxer","Maps","Settings","Paused"}
    heading:=headings[int(s.page)]
    text(d,108,77,54,heading) or_return
    for i in s.first..<min(count(s),s.first+ROWS) {
        y:=174+f32(i-s.first)*61
        label:=menu_label(s,i)
        color:=api.Color{1,1,1,1}
        if i==s.selected {
            picture(d,s.white,96,y,540,57,{0.96,0.88,0.46,1}) or_return
            color={0.04,0.06,0.09,1}
        }
        if len(label)>30 do label=fmt.tprintf("%.27s...",label)
        text(d,112,y+12,min(32,1000/f32(max(1,len(label)))),label,color) or_return
    }
    if s.page==.Maps && s.selected<len(s.maps) {
        m:=s.maps[s.selected]
        if m.shot!=0 { picture(d,m.shot,696,174,480,360,{1,1,1,1}) or_return }
        else { text(d,790,326,27,"No preview") or_return }
        text(d,696,550,22,fmt.tprintf("%d / %d  %.18s",s.selected+1,len(s.maps),m.name)) or_return
    }
    if s.message!="" {
        msg:=s.message
        for i in 0..<2 {
            n:=min(len(msg),66)
            text(d,104,608+f32(i)*26,21,msg[:n],{1,0.84,0.46,1}) or_return
            msg=msg[n:]
        }
    }
    hint:="Enter / A   Select     Esc / B   Back"
    if s.page==.Main do hint="Arrow keys or D-pad   Move     Enter / A   Select"
    if s.page==.Pause do hint="Enter / A   Select     Esc / B   Resume"
    text(d,104,665,21,hint) or_return
    if s.page==.Main && s.settings.spec.version!="" { text(d,972,665,18,s.settings.spec.version) or_return }
    if s.pointing && s.cursor!=0 do picture(d,s.cursor,s.x,s.y,32,32,{1,1,1,1}) or_return
    return .None
}

menu_label :: proc(s:^Session,i:int)->string {
    label:string
    switch s.page {
    case .Main:
        if i<game_rows(s) do return s.play_label if i==0 else s.extra_label
        labels:=[3]string{"Maps","Settings","Quit"}
        label=labels[i-game_rows(s)]
    case .Pause: labels:=[5]string{"Resume","Start again",s.setup_label if s.match else "Main menu","Settings","Quit"}; label=labels[i]
    case .Maps:
        label=i<len(s.maps) ? s.maps[i].title : "Back"
    case .Walk,.Match,.Settings:
    }
    return label
}

// Keep the pointer and the marker on the same rectangles.
menu_bounds :: proc(s:^Session)->(x,y,w,h:f32) {
    if themed(s) {
        if s.page==.Pause do return 72,194,330,61
        if s.page==.Main do return 86 if s.menu_art.illustration!=0 else 450,300,380,74 if game_rows(s)<2 else 65 if s.message=="" else 55
    }
    return 96,174,540,61
}

paper_menu :: proc(d:Canvas)->core.Kind {
    s:=d.s
    style:=palette(s)
    x,y,w,h:=menu_bounds(s)
    centre:=x+w/2
    centred:=s.page==.Main && s.menu_art.illustration==0
    pen:=centre if centred else x+14
    footer:=f32(666)
    hint:="Arrows / D-pad   Move      Enter / A   Select"
    if s.page==.Pause {
        // The game controls its own HUD. Leave the arena visible to the right.
        if id:=s.menu_art.pause; id!=0 {
            t:=style.pause_sheet
            picture(d,id,t.x,t.y,t.w,t.h,{1,1,1,1}) or_return
        } else {
            dialog_paper(d,34,82,406,508) or_return
        }
        lettering(d,pen,137,49,"Paused",style.tab,w) or_return
        underline(d,pen,169,195) or_return
        footer=546
        hint="Enter / A   Select     Esc / B   Resume"
    } else {
        paper(d,0,0,1280,720) or_return
        if id:=s.menu_art.illustration; id!=0 {
            t:=style.illustration
            picture(d,id,t.x,t.y,t.w,t.h,{1,1,1,1}) or_return
        }
        if id:=s.menu_art.logo; id!=0 {
            t:=style.logo
            picture(d,id,t.x,t.y,t.w,t.h,{1,1,1,1}) or_return
        } else {
            lettering(d,pen,126,128,style.title if style.title!="" else "Boxer",style.tab,584,centred) or_return
            lettering(d,pen,238,42,style.subtitle,style.accent,540,centred) or_return
        }
    }
    for i in 0..<count(s) {
        mid:=y+h*(f32(i)+0.5)
        if i==s.selected do highlight(d,x,mid-h*0.41,w,h*0.82) or_return
        lettering(d,pen,mid,37,menu_label(s,i),style.ink,w-40,centred) or_return
    }
    if s.message!="" {
        for i in 0..<2 {
            a:=min(len(s.message),66*i)
            b:=min(len(s.message),a+66)
            lettering(d,640,593+f32(i)*25,21,s.message[a:b],style.accent,1140,true) or_return
        }
    }
    if s.page==.Main && style.version && s.settings.spec.version!="" {
        lettering(d,1122,footer,18,s.settings.spec.version,style.ink,232,true) or_return
    }
    lettering(d,centre if s.page==.Pause else 640,footer,20,hint,style.ink,364 if s.page==.Pause else 620,true) or_return
    if s.pointing && s.cursor!=0 do picture(d,s.cursor,s.x,s.y,32,32,{1,1,1,1}) or_return
    return .None
}
