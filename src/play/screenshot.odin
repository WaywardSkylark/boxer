// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:fmt"
import "core:os"
import "core:strings"
import c "../console"
import "../files"
import "../render"

Screenshot :: struct {
    pending,jpg,silent:bool,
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
        } else {
            if name=="levelshot" || len(name)>len(shot.name) || !files.safe_path(name) || strings.contains(name,"/") {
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
    if path=="" || !render.encode_frame(&d.gpu.target,d.shot.jpg,number(p,"r_screenshotJpegQuality"),&bytes) ||
       !files.try_write_home(&p.fs,path,bytes[:]) {
        c.say(con,"Could not save screenshot\n")
    } else {
        shot_saved(p,&d.shot)
        if !d.shot.silent do c.say(con,"Wrote %s\n",path)
    }
}
