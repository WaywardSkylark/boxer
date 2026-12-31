// SPDX-License-Identifier: GPL-2.0-or-later
// Minimal client without a display. Package twice and run in a private folder.
package main

import "core:os"
import "core:fmt"
import "core:time"
import "../../src/upgrade"

progress :: proc(done,total:int,user:rawptr)->bool {
    if done==1 && total==1 {
        _=os.write_entire_file("checking","yes")
        return true
    }
    if os.exists("stop-write") do os.exit(91)
    if os.exists("delay") do time.sleep(200*time.Millisecond)
    return !os.exists("full")
}

main :: proc() {
    path,e:=os.get_executable_path(context.temp_allocator)
    if e!=nil do os.exit(1)
    s:upgrade.Session
    defer upgrade.destroy(&s)
    stop,msg:=upgrade.check(&s,path,os.args[1:],progress)
    if stop do return
    if s.pid!=0 {
        if os.exists("stop-start") do os.exit(92)
        if os.exists("stall") do time.sleep(60*time.Second)
        msg=upgrade.presented(&s)
        if !s.installed && os.exists("retry") do msg=upgrade.presented(&s,true)
    }
    dest:="child" if s.pid!=0 else "parent"
    _=os.write_entire_file(dest,fmt.tprintf("%s|%v",msg,os.args[1:]))
}
