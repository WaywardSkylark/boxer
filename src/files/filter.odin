// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:strings"
import "core:slice"
import c "../console"

Search :: struct {
    pattern:string,
    seen:map[string]bool,
    names:[dynamic]string,
}

found :: proc(s:^Search,name:string) {
    if len(s.names)>=4095 || !safe_path(name) || !c.matches(s.pattern,name) do return
    if strings.contains(strings.to_lower(name,context.temp_allocator),"q3key") do return
    add_name(&s.names,&s.seen,name)
}

search_disk :: proc(s:^Search,root,prefix:string) {
    dir:=strings.concatenate({root,"/",prefix})
    defer delete(dir)
    if prefix!="" && !disk_path(dir,len(root),.Directory) do return
    items,err:=os.read_all_directory_by_path(dir,context.allocator)
    if err!=nil do return
    defer os.file_info_slice_delete(items,context.allocator)
    for item in items {
        if len(s.names)>=4095 do break
        name:=strings.concatenate({prefix,prefix=="" ? "" : "/",item.name})
        defer delete(name)
        if item.type==.Directory && safe_path(name) do search_disk(s,root,name)
        if item.type==.Regular do found(s,name)
    }
}

filtered :: proc(fs:^System,pattern:string)->[dynamic]string {
    s:=Search{pattern=pattern,seen=make(map[string]bool)}
    defer {
        for key in s.seen do delete(key)
        delete(s.seen)
    }
    for m in fs.order {
        if m.pak!=nil {
            if m.allowed { for e in m.pak.entries do found(&s,e.name) }
        } else if !fs.pure do search_disk(&s,m.path,"")
    }
    slice.sort_by(s.names[:],proc(a,b:string)->bool {
        for i in 0..<min(len(a),len(b)) {
            if lower(a[i])!=lower(b[i]) do return lower(a[i])<lower(b[i])
        }
        return len(a)<len(b)
    })
    return s.names
}
