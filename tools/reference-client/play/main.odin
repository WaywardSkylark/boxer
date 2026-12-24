// SPDX-License-Identifier: GPL-2.0-or-later
package main

import c "../../../src/client"
import "core:os"
import "core:fmt"

main :: proc() {
    data,err:=os.read_entire_file(os.args[1],context.allocator)
    assert(err==nil)
    defer delete(data)
    s:=new(c.Client)
    defer free(s)
    c.play(s)
    rest:=data
    frames:=0
    for {
        status:=c.read_demo(s,&rest)
        if status!=.Message {
            fmt.println("playback",status,"frames",frames,"bytes remaining",len(rest))
            assert(status==.End && len(rest)==0 && frames>1)
            break
        }
        if s.latest!=nil && s.latest.seq==s.message do frames+=1
    }
}
