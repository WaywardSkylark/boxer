// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:os"
import "core:strings"
import c "../console"
import "../files"
import "../render"

Screenshot :: struct {
    pending,jpg,silent,level:bool,
    name:[192]byte,
    length,number:int,
}

request_shot :: proc(p:^Program,args:[]string) {
    d,con:=p.display,&p.shell.console
    if d==nil || d.window==nil {c.say(con,"No window to capture\n");return}
    shot:=Screenshot{pending=true,jpg=c.same(args[0],"screenshotJPEG")}
    if len(args)==2 {
        name:=args[1]
        if name=="silent" {
            shot.silent=true
        } else if name=="levelshot" {
            if p.server.game==nil || p.client.peer.address!=nil || p.client.playback do return
            map_name:=c.find(&p.server.console,"mapname")
            if map_name==nil || !files.safe_path(map_name.value) || len(map_name.value)>len(shot.name) do return
            shot.length=copy(shot.name[:],map_name.value)
            shot.level=true
            p.overlay.fraction=0
        } else {
            if len(name)>len(shot.name) || !files.safe_path(name) || strings.contains(name,"/") {
                c.say(con,"Invalid or unsupported screenshot name\n")
                return
            }
            shot.length=copy(shot.name[:],name)
        }
    }
    d.shot=shot
}

shot_path :: proc(p:^Program,shot:^Screenshot,buf:[]byte)->string {
    game,ext:=current_game(p),shot.jpg ? "jpg" : "tga"
    if shot.level do return fmt.bprintf(buf,"%s/levelshots/%s.tga",game,string(shot.name[:shot.length]))
    if shot.length>0 {
        return fmt.bprintf(buf,"%s/screenshots/%s.%s",game,string(shot.name[:shot.length]),ext)
    }
    numbers:=p.display.shot_numbers[game]
    start:=numbers[int(shot.jpg)]
    for i in start..<10000 {
        name:=fmt.bprintf(buf,"%s/screenshots/shot%04d.%s",game,i,ext)
        path:=strings.join([]string{p.fs.home,name},"/")
        exists:=os.exists(path)
        delete(path)
        if !exists {shot.number=i;return name}
    }
    return ""
}

shot_saved :: proc(p:^Program,shot:^Screenshot) {
    if shot.length!=0 do return
    game:=current_game(p)
    numbers,found:=p.display.shot_numbers[game]
    if !found do game=strings.clone(game)
    numbers[int(shot.jpg)]=shot.number+1
    p.display.shot_numbers[game]=numbers
}

save_shot :: proc(p:^Program) {
    d,con:=p.display,&p.shell.console
    d.shot.pending=false
    buf:[512]byte
    path:=shot_path(p,&d.shot,buf[:])
    bytes:[dynamic]byte
    defer delete(bytes)
    if path=="" || !encode_shot(p,&bytes) ||
       !files.try_write_home(&p.fs,path,bytes[:]) {
        c.say(con,"Could not save screenshot\n")
    } else {
        shot_saved(p,&d.shot)
        if !d.shot.silent do c.say(con,"Wrote %s\n",path)
    }
}

encode_shot :: proc(p:^Program,out:^[dynamic]byte)->bool {
    d:=p.display
    t:=&d.gpu.target
    if !d.shot.level do return render.encode_frame(t,d.shot.jpg,number(p,"r_screenshotJpegQuality"),out)
    if !t.can_capture || t.readback.mapped==nil do return false
    width,height:=int(t.size.width),int(t.size.height)
    pixels:=(cast([^][4]byte)t.readback.mapped)[:width*height]
    return thumbnail(pixels,width,height,t.format==.B8G8R8A8_UNORM || t.format==.B8G8R8A8_SRGB,out)
}

// R_LevelShot samples a 512 by 384 grid in groups of four by three.
// Vulkan readback starts at the top, and the TGA starts at the bottom.
thumbnail :: proc(src:[][4]byte,w,h:int,bgr:bool,out:^[dynamic]byte)->bool {
    if w<=0 || h<=0 || len(src)/w<h do return false
    resize(out,18+128*128*3)
    dst:=out^[:]
    header:[18]byte
    header[2],header[12],header[14],header[16]=2,128,128,24
    copy(dst,header[:])
    for y in 0..<128 {
        for x in 0..<128 {
            sum:[3]int
            for j in 0..<3 {
                row:=h-1-int(f32(y*3+j)*(f32(h)/384))
                for i in 0..<4 {
                    px:=src[row*w+int(f32(x*4+i)*(f32(w)/512))]
                    for k in 0..<3 do sum[k]+=int(px[k])
                }
            }
            for k in 0..<3 do dst[18+3*(128*y+x)+k]=byte(sum[bgr ? k : 2-k]/12)
        }
    }
    return true
}
