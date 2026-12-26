// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import con "../../src/console"
import engine "../../src/core"

Host :: struct {
	step: int,
	archive, messages: ^os.File,
}

print_text :: proc(host: rawptr, text: string) {
	n, err := os.write_string((cast(^Host)host).messages,text)
	assert(err == nil && n == len(text))
}

read_script :: proc(_: rawptr, name: string) -> (string,bool,bool) {
	switch name {
	case "a.cfg": return "record a;execq b.cfg;record end",false,true
	case "b.cfg": return "wait 2;record b;seta fromFile yes",false,true
	}
	return "",false,false
}

record :: proc(c: ^con.Console,args: []string) -> engine.Kind {
	h := cast(^Host)c.host
	fmt.printf("args\t%d\t%d",h.step,len(args))
	for s in args do fmt.printf("|%s",s)
	fmt.println()
	return .None
}

forward :: proc(host: rawptr, line: string, _: []string) {
	fmt.printf("forward\t%d\t%s\n",(cast(^Host)host).step,line)
}

apply :: proc(c: ^con.Console, h: ^Host, input: string) -> engine.Kind {
	line := input
	op,_ := strings.split_by_byte_iterator(&line,'\t')
	name,_ := strings.split_by_byte_iterator(&line,'\t')
	mask,ok := strings.split_by_byte_iterator(&line,'\t')
	assert(ok)
	parsed,valid := strconv.parse_int(mask,10)
	assert(valid)
	bits := u32(parsed)
	switch op {
	case "get":
		_,err := con.get(c,name,line,bits)
		return err
	case "numeric":
		x,_ := con.number(line)
		return con.set_number(c,name,x)
	case "describe":
		v := con.get(c,name,"",0) or_return
		con.describe(v,line)
	case "set","safe":
		source := op == "set" ? con.Source.Engine : con.Source.Restricted
		_,err := con.set(c,name,line,source)
		return err
	case "vm":
		vm: con.VM_Var
		con.vm_register(c,&vm,name,line,bits) or_return
		fmt.printf("vm\t%d\t%d %d %s\n",h.step,vm.handle,vm.changes,con.c_text(string(vm.text[:])))
	case "range":
		v := con.get(c,name,line,0) or_return
		con.check_range(c,v,-2,8,bits != 0)
	case "restart": con.restart(c,bits != 0)
	case "cheats": con.reset_cheats(c)
	case "add": con.add(c,line)
	case "insert": con.insert(c,line)
	case "run":
		con.add(c,line)
		return con.execute(c)
	case "info":
		s,b := con.info(c,bits),con.info(c,bits,true)
		defer delete(s)
		defer delete(b)
		fmt.printf("info\t%d\t%s\nbig\t%d\t%s\n",h.step,s,h.step,b)
	case "archive":
		s := con.archive(c)
		defer delete(s)
		n,err := os.write_string(h.archive,s)
		assert(err == nil && n == len(s))
	case: panic("unknown test operation")
	}
	return .None
}

main :: proc() {
	assert(len(os.args)==4)
	data,err := os.read_entire_file(os.args[1],context.allocator)
	assert(err == nil)
	defer delete(data)
	out,open_err := os.create(os.args[2])
	assert(open_err == nil)
	defer os.close(out)
	messages,msg_err := os.create(os.args[3])
	assert(msg_err == nil)
	defer os.close(messages)
	h := Host{archive=out,messages=messages}
	e: engine.Errors
	c := new(con.Console)
	defer free(c)
	con.init(c,&e)
	defer con.destroy(c)
	con.remove_command(c,"untrusted",false) // not in the C code
	c.host,c.read,c.forward,c.print = &h,read_script,forward,print_text
	con.register(c,"record",record)
	text := string(data)
	for len(text)>0 {
		s,_ := strings.split_by_byte_iterator(&text,'\n')
		for &ch in transmute([]byte)s {
			if ch=='~' do ch='\n'
		}
		h.step += 1
		code := apply(c,&h,s)
		fmt.printf("state\t%d\t%d %d %d %d\n",h.step,int(code),c.wait,c.used,c.modified)
		for v := c.first; v != nil; v = v.next {
			fmt.printf("var\t%d\t%d %s %d %d %d %08x [%s][%s]%s%s\n",h.step,
				v.handle,v.name,con.flags(v),v.changes,v.integer,transmute(u32)v.number,
				v.value,v.initial,v.latched ? "+" : "-",v.pending)
		}
		// Every operation has its own recovery boundary in the C harness.
		e = {}
	}
}
