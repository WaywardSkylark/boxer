// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:testing"
import "core:fmt"
import c "../console"
import sh "../shell"

// Opt in with -define:TEST_LOADING=true and GAME pointing to the base path.
// The stock cgame sends these requests from inside CG_Init.
when #config(TEST_LOADING,false) {
    @(test)
    cold_progress :: proc(t:^testing.T) {
        base:=os.get_env("GAME",context.allocator)
        defer delete(base)
        home,err:=os.make_directory_temp("","load-*",context.allocator)
        testing.expect(t,err==nil && base!="")
        if err!=nil do return
        defer delete(home)
        defer os.remove_all(home)
        if base=="" do return
        p:=new(Program)
        defer free(p)
        defer destroy(p)
        testing.expect(t,display(p,false)==.None)
        args:=[]string{"+set","fs_basepath",base,"+set","net_port","0","+set","s_initsound","0",
                       "+set","g_log","","+map","q3dm1"}
        if init(p,args,home,sh.Media{})!=.None {testing.expect(t,false,"init");return}
        for i in 0..<120 {
            if frame(p,16)!=.None {testing.expect(t,false,"frame");return}
            if p.client.state==.Active do break
        }
        testing.expect(t,p.client.state==.Active && p.modules.cg.started)
        testing.expect(t,p.display.updates>=4 && !p.display.scene.loading)
        fmt.println("Cold loading screens",p.display.updates)
        testing.expect(t,c.execute_line(&p.shell.console,"vid_restart")==.None)
        testing.expect(t,p.display.updates>=4 && p.display.scene.ready && !p.display.scene.loading)
        fmt.println("Restart loading screens",p.display.updates)
    }
}

@(test)
nested_refresh :: proc(t:^testing.T) {
    p:=new(Program)
    defer free(p)
    display(p,false)
    defer close_display(p)
    p.display.scene.loading=true
    call:=sh.Media_Call{}
    testing.expect(t,loading_screen(p,&call)==0 && p.display.updates==0)
}
