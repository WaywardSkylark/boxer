// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:strings"
import c "../console"
import "../core"
import ms "../render/mapscene"
import sh "../shell"
import "../sound"
import "../video"

Movie :: struct {
    file:[dynamic]byte,
    name:string,
    decoder:video.Decoder,
    rect:[4]i32,
    started,last,frames,flags:int,
    shader:i32,
}

close_movie :: proc(p:^Program,id:int) {
    if id<0 || id>=len(p.movies) || p.movies[id]==nil do return
    v:=p.movies[id]
    video.close(&v.decoder)
    delete(v.file)
    delete(v.name)
    free(v)
    p.movies[id]=nil
    if p.fullscreen==id+1 do p.fullscreen=0
}

open_movie :: proc(p:^Program,name:string,rect:[4]i32,flags:int)->int {
    path:=name
    if !strings.contains(name,"/") {
        path=strings.concatenate({"video/",name})
        defer delete(path)
        return open_movie(p,path,rect,flags)
    }
    slot:= -1
    for v,i in p.movies {
        if v!=nil && v.name==name && flags&1==0 do return i
        if v==nil && slot<0 do slot=i
    }
    if slot<0 do return -1
    file,found,err:=read(p,path)
    if !found || err!=.None do return -1
    v:=new(Movie)
    v.file,v.name,v.rect,v.started,v.flags=file,strings.clone(path),rect,p.real,flags
    v.last=p.real
    p.movies[slot]=v
    if !video.open(&v.decoder,file[:],flags&2!=0,flags&4!=0) {
        close_movie(p,slot)
        return -1
    }
    if flags&1!=0 {
        p.fullscreen=slot+1
        sh.set_catcher(&p.shell,0)
        stop_music(&p.audio)
    }
    return slot
}

movie_submitted :: proc(s:^ms.Scene,name:string)->bool {
    key:=ms.video_name(name)
    for &b in s.batches {
        if b.picture<0 || b.picture>=len(s.sources) {continue}
        src:=&s.sources[b.picture]
        if src.video && strings.equal_fold(ms.video_name(src.name),key) do return true
    }
    return false
}

// Keep a monotonically increasing presentation count across decoder loops.
advance_movie :: proc(p:^Program,id:int)->i32 {
    if id<0 || id>=len(p.movies) || p.movies[id]==nil do return 2
    v:=p.movies[id]
    d:=&v.decoder
    // CIN_RunCinematic skips long gaps between shader binds.
    if v.flags&16!=0 {
        gap:=p.real-v.last
        if abs(gap)>100 do v.started+=gap
        v.last=p.real
    }
    target:=(p.real-v.started)*d.fps/1000+1
    before:=v.frames
    decode: for v.frames<target && v.frames-before<64 {
        switch video.next(d) {
        case .Frame: v.frames+=1
        case .Samples:
            if v.flags&8==0 {
                a:=&p.audio
                sound.raw(&a.mixer,1,a.cursor,22050,2,d.channels,d.pcm,1)
            }
        case .Held: break decode // Upload the final frame even when catching up.
        case .End,.Invalid:
            close_movie(p,id)
            return 2
        }
    }
    if p.upload!=nil && v.frames!=before {
        handle,err:=p.upload(p,id,v.name,d.width,d.height,d.rgba)
        if err!=.None {
            if p.engine.errors.pending==.None do fail(p,"Movie upload failed")
            return 2
        }
        v.shader=handle
    }
    return d.status==.Held ? 0 : 1
}

draw_movie :: proc(p:^Program,id:int)->core.Kind {
    if id<0 || id>=len(p.movies) || p.movies[id]==nil do return .None
    m,v:=&p.modules.media,p.movies[id]
    if m.render.draw_stretch_pic==nil || v.shader==0 do return .None
    // System movies draw directly into the live 2D viewport. The VM's
    // cached dimensions stay fixed until the deferred vid_restart.
    width,height:=m.config.width,m.config.height
    if d:=p.display; d!=nil && p.fullscreen==id+1 {
        width,height=d.scene.config.width,d.scene.config.height
    }
    w,h:=f32(width)/640,f32(height)/480
    r:=v.rect
    return m.render.draw_stretch_pic(m.render.data,f32(r[0])*w,f32(r[1])*h,f32(r[2])*w,f32(r[3])*h,0,0,1,1,v.shader)
}

movie_call :: proc(host:rawptr,b:^sh.Media_Call)->i32 {
    p:=cast(^Program)host
    a:=b.args
    id:=int(a[1])
    rect:=[4]i32{a[2],a[3],a[4],a[5]}
    switch a[0]-i32(b.ui) {
    case 74: return i32(open_movie(p,b.names[1],rect,int(a[6])))
    case 75: close_movie(p,id); return 2
    case 76: return advance_movie(p,id)
    case 77: draw_movie(p,id)
    case 78:
        if id>=0 && id<len(p.movies) && p.movies[id]!=nil do p.movies[id].rect=rect
    }
    return 0
}

media_command :: proc(con:^c.Console,args:[]string)->core.Kind {
    p:=owner(con.host)
    if c.same(args[0],"stopmusic") { stop_music(&p.audio); return .None }
    if len(args)<2 do return .None
    option:=len(args)>2 ? args[2] : ""
    if c.same(args[0],"music") { music(p,args[1],option); return .None }
    if c.same(args[0],"play") {
        for name in args[1:] {
            id:=register_sound(p,name)
            sound.start(&p.audio.mixer,effect(&p.audio,id),0,6,p.real,nil,true)
        }
        return .None
    }
    flags:=1
    if option=="2" do flags|=2
    // The demo holds its last frame. The retail ending runs through EOF.
    if option=="1" || c.same(args[1],"demoend.roq") do flags|=4
    close_movie(p,p.fullscreen-1)
    sound.stop_all(&p.audio.mixer)
    id:=open_movie(p,args[1],{0,0,640,480},flags)
    if id<0 {
        c.say(con,"Could not play %s\n",args[1])
        return .None
    }
    if p.modules.ui.started do sh.invoke(&p.modules.ui.image,7,0) or_return
    // CL_PlayCinematic_f primes the first image before SCR_UpdateScreen.
    if advance_movie(p,id)==2 do return end_movie(p)
    return .None
}

end_movie :: proc(p:^Program)->core.Kind {
    close_movie(p,p.fullscreen-1)
    if next:=c.find(&p.shell.console,"nextmap"); next!=nil && next.value!="" {
        c.add_value(&p.shell.console,next)
        c.set(&p.shell.console,"nextmap","",.Engine) or_return
    } else if p.shell.disconnected && p.modules.ui.started {
        sh.invoke(&p.modules.ui.image,7,1) or_return
    }
    return .None
}
