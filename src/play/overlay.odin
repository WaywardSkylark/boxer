// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "../core"
import "../render/api"
import sh "../shell"

Overlay :: struct {
    font,background,white:api.Handle,
    color:int,
    fraction:f32,
}

load_overlay :: proc(p:^Program)->core.Kind {
    r:=&p.modules.media.render
    if r.register_shader==nil do return .None
    p.overlay.font=r.register_shader(r.data,"gfx/2d/bigchars") or_return
    p.overlay.background=r.register_shader(r.data,"console") or_return
    p.overlay.white=r.register_shader(r.data,"white") or_return
    return .None
}

glyph :: proc(p:^Program,x,y:int,ch:byte,color:int,big:=false)->core.Kind {
    if ch==' ' || ch==0 do return .None
    r:=&p.modules.media.render
    if color!=p.overlay.color {
        tint:=api.Color{f32(color&1),f32((color>>1)&1),f32((color>>2)&1),1}
        r.set_color(r.data,&tint) or_return
        p.overlay.color=color
    }
    u,v:=f32(ch&15)/16,f32(ch>>4)/16
    return r.draw_stretch_pic(r.data,f32(x),f32(y),big ? 16 : 8,16,u,v,u+1.0/16,v+1.0/16,p.overlay.font)
}

field :: proc(p:^Program,f:^sh.Field,prompt:string,y:int,chat:bool)->core.Kind {
    step:=chat ? 16 : 8
    x:=step
    for i in 0..<len(prompt) {
        glyph(p,x,y,prompt[i],7,chat) or_return
        x+=step
    }
    for i in f.offset..<min(f.length,f.offset+f.width) {
        glyph(p,x+(i-f.offset)*step,y,f.data[i],7,chat) or_return
    }
    if (p.real>>8)&1==0 do glyph(p,x+(f.cursor-f.offset)*step,y,p.shell.overwrite ? 11 : 10,7,chat) or_return
    return .None
}

row :: proc(p:^Program,n,y:int,offset:=0)->core.Kind {
    for cell,i in sh.line(&p.shell.screen,n) {
        glyph(p,offset+8+8*i,y,cell.glyph,int(cell.color&7)) or_return
    }
    return .None
}

animate_console :: proc(p:^Program,ms:int) {
    step:=max(f32(0),sh.value(&p.shell,"scr_conspeed"))*f32(ms)*0.001
    target:f32=p.shell.catcher&1!=0 ? 0.5 : 0
    p.overlay.fraction+=clamp(target-p.overlay.fraction,-step,step)
}

overlay :: proc(p:^Program)->core.Kind {
    s,m:=&p.shell,&p.modules.media
    r:=&m.render
    if r.draw_stretch_pic==nil || r.set_color==nil do return .None
    w,h:=int(m.config.width),int(m.config.height)
    p.overlay.color= -1
    r.set_color(r.data,nil) or_return
    voice_meter(p) or_return
    forced:=s.disconnected && s.catcher&2==0 && p.fullscreen==0
    bottom:=forced ? h : int(f32(h)*p.overlay.fraction)
    if bottom>0 {
        r.draw_stretch_pic(r.data,0,0,f32(w),f32(bottom),0,1-f32(bottom)/f32(h),1,1,p.overlay.background) or_return
        red:=api.Color{1,0,0,1}
        r.set_color(r.data,&red) or_return
        r.draw_stretch_pic(r.data,0,f32(bottom-2),f32(w),2,0,0,1,1,p.overlay.white) or_return
        b:=&s.screen
        y:=bottom-48
        if b.display<b.current {
            for x:=8;x<w;x+=32 do glyph(p,x,y,'^',1) or_return
            y-=16
        }
        n:=b.display-int(b.x==0)
        for y>=0 && n>=0 {
            row(p,n,y) or_return
            n-=1
            y-=16
        }
        if forced || s.catcher&1!=0 do field(p,&s.input,"]",bottom-24,false) or_return
    } else if p.client.state==.Active {
        lines:[16]int
        y:=0
        snap:=p.client.latest
        intermission:=snap!=nil && snap.ps.pm_type==5 // PM_INTERMISSION
        offset:=number(p,"cl_conXOffset")
        for n in sh.notifications(s,lines[:],intermission) {
            row(p,n,y,offset) or_return
            y+=16
        }
        if s.catcher&4!=0 do field(p,&s.chat,s.team ? "say_team: " : "say: ",y,true) or_return
    }
    if d:=&s.console.debug; d.timegraph!=0 || d.graph!=0 || d.move!=0 do graph(p,w,h) or_return
    return r.set_color(r.data,nil)
}
