// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:os"
import "core:testing"
import "../files"

@(test)
product_key_files :: proc(t:^testing.T) {
    root,err:=os.make_directory_temp("","key-test-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(root)
    defer os.remove_all(root)
    p:=new(Program)
    defer free(p)
    files.init(&p.fs,&p.engine.errors,root)
    defer files.destroy(&p.fs)
    h:=&p.modules
    h.shell,p.shell.owner=&p.shell,p
    a,b:[16]byte
    for i in 0..<16 { a[i]='A'; b[i]='b' }
    testing.expect(t,check_product_key(h,string(a[:]),"10"))
    testing.expect(t,!check_product_key(h,string(a[:]),"11"))
    testing.expect(t,!check_product_key(h,string(a[:15]),""))
    testing.expect(t,product_key(h,"")=="")
    save_product_key(h,"",string(a[:]))
    save_product_key(h,"example",string(b[:]))
    b[0]='!'
    save_product_key(h,"example",string(b[:]))
    testing.expect(t,!check_product_key(h,string(b[:]),""))
    b[0]='b'
    for &ch in a do ch='a'
    testing.expect(t,product_key(h,"")==string(a[:]))
    testing.expect(t,product_key(h,"example")==string(b[:]))
    testing.expect(t,product_key(h,"../baseq3")=="")
    testing.expect(t,files.add_game(&p.fs,root,"baseq3")==.None)
    _,found:=files.open(&p.fs,"Q3KEY")
    testing.expect(t,!found)
}
