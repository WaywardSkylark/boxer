// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "../../../src/core"
import "../../../src/vm"

foreign import fixture "../../../build/vm-host.o"
foreign fixture {
    input :: proc(name: cstring, buf: [^]byte, size: i32) -> i32 ---
    begin_calls :: proc(buf: [^]byte, size: i32) -> i32 ---
    arguments :: proc(i: i32, args: ^[13]i32) ---
    answer :: proc(i, value, breaks: i32) ---
    trap :: proc(args: ^[16]i32) -> i32 ---
}

host :: proc(m: ^vm.Module, args: [16]i32) -> i32 {
    a := args
    return trap(&a)
}

run :: proc(e: ^core.Engine) -> core.Kind {
    core.start(e, 8<<20) or_return
    file := make([]byte, 1<<20)
    defer delete(file)
    n := input(cstring(raw_data(os.args[1])),raw_data(file),i32(len(file)))
    rt := vm.Runtime{engine=e}
    m: vm.Module
    vm.load(&rt,&m,file[:n],host) or_return
    defer vm.release(&m)
    if len(os.args)==3 && !vm.compile(&m) do os.exit(3)
    count := begin_calls(raw_data(m.memory), i32(len(m.memory)))
    for i in 0..<count {
        args: [13]i32
        arguments(i,&args)
        value := vm.call(&m,args) or_return
        answer(i,value,i32(m.breaks))
    }
    return .None
}

main :: proc() {
    // Any second argument selects translated code.
    if len(os.args) != 2 && len(os.args) != 3 do os.exit(2)
    e: core.Engine
    err := run(&e)
    if err != .None do fmt.eprintln(string(e.errors.message[:e.errors.length]))
    core.destroy(&e)
    if err != .None do os.exit(1)
}
