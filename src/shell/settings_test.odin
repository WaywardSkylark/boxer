// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "core:testing"
import c "../console"
import "../client"
import "../core"
import "../files"

@(test)
server_settings :: proc(t:^testing.T) {
    errors:core.Errors
    fs:files.System
    files.init(&fs,&errors,"")
    defer files.destroy(&fs)
    testing.expect(t,files.add_game(&fs,".","baseq3")==.None)
    testing.expect(t,files.add_game(&fs,".","localmod")==.None)
    files.set_pure(&fs,nil)
    original:=fs.mounts[1]
    cl:=new(client.Client)
    defer free(cl)
    cl.fs,cl.feed=&fs,23
    s:=new(Shell)
    defer free(s)
    testing.expect(t,init(s,&errors)==.None)
    defer destroy(s)
    con:=&s.console
    c.set(con,"fs_game","localmod",.Engine)
    c.set(con,"custom","before")
    c.get(con,"pmove_fixed","0",0)
    cheat,_:=c.get(con,"test_cheat","0",c.CHEAT)
    c.change(con,cheat,"42",true)
    cl.config[1]=`\sv_serverid\13\sv_cheats\0\sv_pure\1\sv_paks\1 2\fs_game\mod\sensitivity\99\custom\after\newvar\test\pmove_fixed\1`
    cl.playback=true
    testing.expect(t,system_info(s,cl)==.None && cl.id==13 && cheat.integer==42 && !s.server.active)
    cl.playback=false
    testing.expect(t,system_info(s,cl)==.None && !s.server.cheats && s.server.pure)
    testing.expect(t,fs.pure && fs.feed==23 && fs.mounts[1].game=="mod")
    testing.expect(t,cheat.integer==0 && con.cheats.integer==0 && value(s,"sensitivity")==5)
    testing.expect(t,c.find(con,"custom").value=="after" && enabled(s,"pmove_fixed"))
    testing.expect(t,c.find(con,"newvar").flags&(c.SERVER_CREATED|c.ROM)==(c.SERVER_CREATED|c.ROM))
    cl.config[1]=`\fs_game\../bad\sv_pure\0\sv_cheats\0\newvar\second`
    testing.expect(t,system_info(s,cl,false)==.None && !s.server.pure && !fs.pure)
    testing.expect(t,c.find(con,"fs_game").value=="" && len(fs.mounts)==1)
    testing.expect(t,c.find(con,"newvar").value=="second")
    restore_settings(s)
    testing.expect(t,con.cheats.integer==1 && c.find(con,"fs_game").value=="localmod")
    testing.expect(t,fs.mounts[1]==original && !fs.pure)
}

@(test)
protected_setting :: proc(t:^testing.T) {
    errors:core.Errors
    cl:=new(client.Client)
    defer free(cl)
    s:=new(Shell)
    defer free(s)
    testing.expect(t,init(s,&errors)==.None)
    defer destroy(s)
    v,_:=c.get(&s.console,"locked","old",c.SYSTEMINFO|c.PROTECTED)
    cl.config[1]=`\locked\new`
    testing.expect(t,system_info(s,cl)==.Drop && v.value=="old")
}
