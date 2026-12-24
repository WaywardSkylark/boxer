// SPDX-License-Identifier: GPL-2.0-or-later
package shell

import "../bots"
import "../core"
import "../files"
import "../vm"

Source :: bots.Source
Parser :: struct {
    library:bots.Library,
    fs:^files.System,
    data:[dynamic]byte,
}
PC_Token :: struct {
    kind,subtype,integer:i32,
    number:f32,
    text:[1024]byte,
}
free_source :: bots.destroy

destroy_parser :: proc(p:^Parser) {
    delete(p.data)
    bots.shutdown(&p.library)
}

script_read :: proc(host:rawptr,path:string) -> (string,bool) {
    p:=cast(^Parser)host
    f,ok:=files.open(p.fs,path)
    if !ok do return "",false
    defer files.close(&f)
    data,err:=files.read(p.fs,&f)
    if err!=.None do return "",false
    delete(p.data)
    p.data=data
    return string(data[:]),true
}

parser_call :: proc(h:^Modules,mod:^Module,m:^vm.Module,op:i32,a:[16]i32) -> (result:i32,err:core.Kind) {
    p:=&mod.parser
    p.fs,p.library.host,p.library.read=h.fs,p,script_read
    index:=a[1]
    if op==64 || op==65 {
        name:=string_at(m,index) or_return
        if op==64 do return i32(bots.add_define(&p.library,name)),.None
        for &source,i in mod.sources {
            if i==0 || source.file!="" do continue
            if bots.load(&source,&p.library,name) do return i32(i),.None
            free_source(&source)
            break
        }
        return 0,.None
    }
    if index<=0 || index>=len(mod.sources) do return 0,.None
    src:=&mod.sources[index]
    if src.file=="" do return 0,.None
    switch op {
    case 66: free_source(src)
    case 67:
        dst:=ptr(m,a[2],PC_Token) or_return
        tok,ok:=bots.next(src)
        if !ok do return 0,.None
        dst^=PC_Token{kind=i32(tok.kind),subtype=i32(tok.subtype),integer=i32(tok.integer),number=tok.number}
        val:=tok.text
        if tok.kind==.String && len(val)>=2 do val=val[1:len(val)-1]
        copy(dst.text[:1023],val)
    case 68:
        ln:=ptr(m,a[3],i32) or_return
        put(m,a[2],i32(len(src.file)+1),src.file) or_return
        ln^=i32(src.line)
    }
    return 1,.None
}
