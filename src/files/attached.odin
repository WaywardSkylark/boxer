// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:strings"
import engine "../core"

// Pakdin replaces four dots at byte 16 with the original file length.
// Keep this in writable data so even a completely severed ZIP is detectable.
@(export)
pakdin_slot := [32]byte{
    'P','a','k','d','i','n','.','B','o','x','e','r','.','0','1',':',
    '.','.','.','.','.','.','.','.','.','.','.','.','.','.','.','.',
}

attached :: proc()->bool { return long(pakdin_slot[:],16)!=0x2e2e2e2e }

DAMAGED :: "The game files are missing or damaged. Please get a fresh copy."

// The system executable path may retain the temporary name after self-rename.
renamed_program:string

open_attached :: proc(p:^Pak, feed:i32)->bool {
    if renamed_program!="" do return open_pak(p,renamed_program,feed,int(long(pakdin_slot[:],16)))
    path,e:=os.get_executable_path(context.temp_allocator)
    return e==nil && open_pak(p,path,feed,int(long(pakdin_slot[:],16)))
}

mount_attached :: proc(fs:^System,game:string)->engine.Kind {
    p:=new(Pak)
    if !open_attached(p,fs.feed) {
        free(p)
        return engine.raise_error(fs.errors,.Fatal,DAMAGED)
    }
    if fs.home!="" {
        dir:=strings.join([]string{fs.home,game},"/",context.temp_allocator)
        mount(fs,dir,game,game,nil)
    }
    mount(fs,"<attached>",game,"attached",p)
    return .None
}

licenses :: proc()->([dynamic]byte,bool) {
    p:Pak
    if !open_attached(&p,0) do return nil,false
    defer close_pak(&p)
    i,ok:=p.index["licenses.txt"]
    if !ok do return nil,false
    return extract(&p,p.entries[i])
}
