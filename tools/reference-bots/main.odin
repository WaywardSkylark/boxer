// SPDX-License-Identifier: GPL-2.0-or-later
package main

import b "../../src/bots"
import "core:os"
import "core:strings"
import "core:strconv"
import "core:fmt"

Files :: map[string]string

read :: proc(host: rawptr,path: string) -> (string,bool) {
    files := cast(^Files)host
    text,ok := files^[path]
    if ok do return text,true
    for n,data in files^ {
        if strings.equal_fold(n,path) do return data,true
    }
    return "",false
}

main :: proc() {
    data,err := os.read_entire_file(os.stdin,context.allocator)
    assert(err==nil)
    defer delete(data)
    files: Files
    defer delete(files)
    names: [dynamic]string
    defer delete(names)
    rest := string(data)
    first := strings.index_byte(rest,'\n')
    targets,valid := strconv.parse_int(rest[:first])
    assert(valid)
    rest = rest[first+1:]
    for len(rest)>0 {
        split := strings.index_byte(rest,' ')
        end := strings.index_byte(rest,'\n')
        assert(split>0 && split<end)
        name := rest[:split]
        size,ok := strconv.parse_int(rest[split+1:end])
        assert(ok && size>=0 && size<len(rest)-end)
        files[name] = rest[end+1:end+1+size]
        append(&names,name)
        rest = rest[end+1+size:]
    }
    lib := b.Library{host=&files,read=read}
    defer b.shutdown(&lib)
    if os.get_env("BOT_AI",context.temp_allocator)!="" {
        test_ai(&lib,names[:])
        return
    }
    s: b.Source
    defer b.destroy(&s)
    hex := "0123456789abcdef"
    buf: [2200]byte
    for name in names[:targets] {
        for mode in 0..<2 {
            fmt.printf("%s %s\n",mode==0 ? "raw" : "pc",name)
            ok := b.load(&s,&lib,name,mode==0)
            if !ok do fmt.eprintf("%s %s(%d) %s\n",name,s.file,s.line,s.problem)
            for t in s.tokens {
                n := len(fmt.bprintf(buf[:],"%d %d %d %d ",int(t.kind),t.subtype,t.integer,transmute(u32)t.number))
                for i in 0..<len(t.text) {
                    c := t.text[i]
                    buf[n],buf[n+1] = hex[c>>4],hex[c&15]
                    n += 2
                }
                buf[n] = '\n'
                written,e := os.write(os.stdout,buf[:n+1])
                assert(e==nil && written==n+1)
            }
            fmt.println(ok ? "end" : "error")
        }
    }
}
