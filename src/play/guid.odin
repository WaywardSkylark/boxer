// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package play

import "core:crypto"
import "core:crypto/legacy/md5"
import "core:os"
import "core:strings"
import c "../console"
import "../core"
import "../files"

QKEY_SIZE :: 2048

// The random local identity is independent of the UI product key. It
// lives above the game directories and is never mounted for VM access.
local_identity :: proc(p:^Program,key:^[QKEY_SIZE]byte)->bool {
    root:=p.fs.home
    if root=="" do return false
    path:=strings.concatenate({root,"/qkey"})
    defer delete(path)
    if files.disk_path(path,len(root),.Regular) {
        f,e:=os.open(path)
        if e!=nil do return false
        size,err:=os.file_size(f)
        if err==nil && size==QKEY_SIZE {
            n,_:=os.read(f,key[:])
            os.close(f)
            return n==QKEY_SIZE
        }
        os.close(f)
        if err!=nil do return false
    }
    crypto.rand_bytes(key[:])
    return files.replace_home(root,"qkey",key[:])
}

// Match Com_MD5File's legacy identifier, including uppercase output.
update_guid :: proc(p:^Program,server:string="")->core.Kind {
    con:=&p.shell.console
    key:[QKEY_SIZE]byte
    if !local_identity(p,&key) {
        c.set(con,"cl_guid","",.Engine) or_return
        return .None
    }
    ctx:md5.Context
    md5.init(&ctx)
    if server!="" && number(p,"cl_guidServerUniq")!=0 do md5.update(&ctx,transmute([]byte)server)
    md5.update(&ctx,key[:])
    sum:[16]byte
    md5.final(&ctx,sum[:])
    hex:="0123456789ABCDEF"
    text:[32]byte
    for b,i in sum {
        text[2*i],text[2*i+1]=hex[b>>4],hex[b&15]
    }
    c.set(con,"cl_guid",string(text[:]),.Engine) or_return
    return .None
}
