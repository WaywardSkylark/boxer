// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:os"
import "core:strings"
import c "../console"
import "../files"
import sh "../shell"

check_product_key :: proc(_: ^sh.Modules,key,checksum:string)->bool {
    if len(key)!=16 do return false
    sum:u8
    for i in 0..<16 {
        ch:=key[i]
        if 'A'<=ch && ch<='Z' do ch+=32
        if strings.index_byte("237abcdghjlprstw",ch)<0 do return false
        sum+=key[i]
    }
    if checksum=="" do return true
    hex:="0123456789abcdef"
    pair:=[2]byte{hex[sum>>4],hex[sum&15]}
    return c.same(checksum,string(pair[:]))
}

key_game :: proc(game:string)->string {
    if game=="" do return "baseq3"
    if !files.safe_path(game) || strings.contains(game,"/") do return ""
    return game
}

// Only the host can open this loose file. Never use the module search path.
product_key :: proc(h:^sh.Modules,game:string)->string {
    p:=owner(h.shell)
    dir:=key_game(game)
    if dir=="" do return ""
    for root in ([2]string{p.fs.home,get(p,"fs_basepath")}) {
        if root=="" do continue
        path:=strings.concatenate({root,"/",dir,"/q3key"})
        defer delete(path)
        if !files.disk_path(path,len(root),.Regular) do continue
        f,err:=os.open(path)
        if err!=nil do continue
        n,_:=os.read(f,p.key[:])
        os.close(f)
        if n!=16 || !check_product_key(h,string(p.key[:]),"") do return ""
        if game=="" do lower_key(&p.key)
        return string(p.key[:])
    }
    return ""
}

lower_key :: proc(key:^[16]byte) {
    for &ch in key^ {
        if 'A'<=ch && ch<='Z' do ch+=32
    }
}

save_product_key :: proc(h:^sh.Modules,game,key:string) {
    p:=owner(h.shell)
    dir:=key_game(game)
    if dir=="" || !check_product_key(h,key,"") do return
    path:=strings.concatenate({dir,"/q3key"})
    defer delete(path)
    buf:[16]byte
    copy(buf[:],key)
    lower_key(&buf)
    data:=strings.concatenate({string(buf[:]),"\n// Do not give this file to ANYONE.\r\n"})
    defer delete(data)
    if p.fs.home=="" || !files.replace_home(p.fs.home,path,transmute([]byte)data) {
        c.say(&p.shell.console,"Could not save CD key.\n")
    }
}
