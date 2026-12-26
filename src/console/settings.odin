// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package console

import "core:fmt"
import "core:strconv"
import "core:strings"
import engine "../core"

ARCHIVE        :: u32(0x0001)
USERINFO       :: u32(0x0002)
SERVERINFO     :: u32(0x0004)
SYSTEMINFO     :: u32(0x0008)
INIT           :: u32(0x0010)
LATCH          :: u32(0x0020)
ROM            :: u32(0x0040)
USER_CREATED   :: u32(0x0080)
TEMP           :: u32(0x0100)
CHEAT          :: u32(0x0200)
NORESTART      :: u32(0x0400)
SERVER_CREATED :: u32(0x0800)
VM_CREATED     :: u32(0x1000)
PROTECTED      :: u32(0x2000)
MODIFIED       :: u32(0x40000000)
NONEXISTENT    :: u32(0x80000000)

Var :: struct {
	mirror: ^i32,
	name, value, initial, pending, description: string,
	flags: u32,
	handle, changes, integer: i32,
	number, low, high: f32,
	modified, latched, bounded, integral: bool,
	host_only: bool,
	// Whether a game module chose the value, or the default.
	untrusted, untrusted_initial: bool,
	next, prev, hash_next: ^Var,
}

Variables :: struct {
	debug: Debug,
	slots: [2048]^Var,
	buckets: [256]^Var,
	count: int,
	first, cheats: ^Var,
	modified: u32,
	// The text or trap that runs now comes from a game module or a server.
	// It cannot change protected settings. The consoles that share the
	// settings share this too.
	untrusted: bool,
}

// A listen server shares cvar handles, latches and dirty flags with the
// client. Command queues, callbacks and errors stay with each console.
Console :: struct {
	using variables: ^Variables,
	borrowed, remote: bool,
	errors: ^engine.Errors,
	queue: [128*1024]byte,
	origins: [128*1024]bool, // untrusted, for each byte in the queue
	used, wait: int,
	host: rawptr,
	read: proc(host: rawptr, name: string) -> (text: string, untrusted, ok: bool),
	print: proc(host: rawptr, text: string),
	forward: proc(host: rawptr, line: string, args: []string),
	commands: [dynamic]Command,
}

init :: proc(c: ^Console, errors: ^engine.Errors, owner: ^Console = nil) {
	if owner == nil {
		c.variables = new(Variables)
		c.debug.player_clip = 1
	} else {
		c.variables, c.borrowed = owner.variables, true
	}
	c.errors = errors
	c.cheats, _ = get(c, "sv_cheats", "1", ROM|SYSTEMINFO)
	for name in ([]string{"cmdlist","exec","execq","vstr","echo","wait","print","toggle","set","sets","setu","seta","reset","unset","cvarlist","cvar_modified","cvar_restart","untrusted"}) do register(c,name,builtin)
}

destroy :: proc(c: ^Console) {
	if c.variables != nil && !c.borrowed {
		for c.first != nil do unset(c, c.first)
		free(c.variables)
	}
	for cmd in c.commands do delete(cmd.name)
	delete(c.commands)
	c^ = {}
}

same :: proc(a,b: string) -> bool {
	if len(a) != len(b) do return false
	for i in 0..<len(a) {
		x, y := a[i], b[i]
		if x == y do continue
		if 'a' <= x && x <= 'z' do x -= 32
		if 'a' <= y && y <= 'z' do y -= 32
		if x != y do return false
	}
	return true
}

// Same ASCII folding as same(). Keep the existing archive list
// order and use a separate name index for per-frame queries.
@(private)
bucket :: proc(name:string) -> u8 {
	h:u8
	for i in 0..<len(name) {
		x:=name[i]
		if 'A'<=x && x<='Z' do x+=32
		h+=x*u8(i+119)
	}
	return h
}

find :: proc(c: ^Console, name: string) -> ^Var {
	if c.variables == nil do return nil
	for v := c.buckets[bucket(name)]; v != nil; v = v.hash_next {
		if same(v.name, name) do return v
	}
	return nil
}

flags :: proc(v: ^Var) -> u32 {
	if v == nil do return NONEXISTENT
	return v.flags | (v.modified ? MODIFIED : 0)
}

bad_name :: proc(s: string) -> bool {
	return strings.contains_any(s, "\\;\"")
}

replace :: proc(dst: ^string, value: string) {
	s := strings.clone(value)
	delete(dst^)
	dst^ = s
}

integer :: proc(value: string) -> i32 {
	s := strings.trim_left(value, " \t\n\r\v\f")
	negative := len(s)>0 && s[0]=='-'
	if negative || (len(s)>0 && s[0]=='+') do s = s[1:]
	n: u64
	for i in 0..<len(s) {
		if s[i] < '0' || s[i] > '9' do break
		d := u64(s[i]-'0')
		if n > (0x7fff_ffff_ffff_ffff-d)/10 do return negative ? 0 : -1
		n = n*10+d
	}
	return negative ? i32(-i64(n)) : i32(n)
}

number :: proc(s: string) -> (f32, bool) {
	s := strings.trim_left(s, " \t\n\r\v\f")
	// strtod stops at underscores, even between digits.
	i := strings.index_byte(s, '_')
	x, n, ok := strconv.parse_f64_prefix(i < 0 ? s : s[:i])
	return f32(x), ok && n == len(s) && n > 0
}

validate :: proc(v: ^Var, value: string, buf: []byte, warn: ^Console = nil) -> string {
	if !v.bounded do return value
	x, ok := number(value)
	changed := !ok
	if !ok {
		if warn != nil do say(warn,"WARNING: cvar '%s' must be numeric",v.name)
		x, _ = number(v.initial)
	} else if v.integral && f32(i32(x)) != x {
		if warn != nil do say(warn,"WARNING: cvar '%s' must be integral",v.name)
		x = f32(i32(x))
		changed = true
	}
	if x < v.low || x > v.high {
		which := x < v.low ? "min" : "max"
		x = x < v.low ? v.low : v.high
		if warn != nil {
			if changed { say(warn," and is") } else { say(warn,"WARNING: cvar '%s'",v.name) }
			if x == f32(i32(x)) {
				say(warn," out of range (%s %d)",which,i32(x))
			} else {
				say(warn," out of range (%s %.6f)",which,x)
			}
		}
		changed = true
	}
	if !changed do return value
	result := x == f32(i32(x)) ? fmt.bprintf(buf,"%d",i32(x)) : fmt.bprintf(buf,"%.6f",x)
	if warn != nil do say(warn,", setting to %s\n",result)
	return result
}

assign :: proc(v: ^Var, value: string) {
	replace(&v.value, value)
	v.number, _ = number(v.value)
	v.integer = integer(v.value)
	if v.mirror!=nil do v.mirror^=v.integer
	v.modified = true
	v.changes += 1
}

clear_latch :: proc(v: ^Var) {
	delete(v.pending)
	v.pending = ""
	v.latched = false
}

// Engine registration consumes a pending change even on an existing entry.
get :: proc(c: ^Console, name, value: string, bits: u32) -> (^Var, engine.Kind) {
	bits := bits
	if bad_name(name) do say(c,"invalid cvar name string: %s\n",name)
	name := bad_name(name) ? "BADNAME" : name
	if v := find(c,name); v != nil {
		buf: [256]byte
		value := validate(v,value,buf[:])
		if v.flags & VM_CREATED != 0 {
			if bits & VM_CREATED == 0 do v.flags &~= VM_CREATED
		} else if v.flags & USER_CREATED == 0 {
			bits &~= VM_CREATED
		}
		if v.flags & USER_CREATED != 0 {
			v.flags &~= USER_CREATED
			replace(&v.initial,value)
			v.untrusted_initial = c.untrusted
			if bits & ROM != 0 {
				replace(&v.pending,v.initial)
				v.latched = true
				v.untrusted |= c.untrusted
			}
		} else if v.initial == "" {
			replace(&v.initial,value)
			v.untrusted_initial = c.untrusted
		}
		if v.flags & SERVER_CREATED == 0 do bits &~= SERVER_CREATED
		if bits & SERVER_CREATED == 0 do v.flags &~= SERVER_CREATED
		v.flags |= bits
		if v.latched {
			pending, untrusted := v.pending, v.untrusted
			v.pending, v.latched = "", false
			change(c,v,pending,true)
			v.untrusted |= untrusted
			delete(pending)
		}
		c.modified |= bits
		return v, .None
	}
	i := 0
	for i < len(c.slots) && c.slots[i] != nil do i += 1
	if i == len(c.slots) do return nil, engine.raise_error(c.errors,.Fatal,"Too many cvars")
	v := new(Var)
	v.handle, v.flags = i32(i), bits
	v.host_only = c.borrowed
	v.untrusted, v.untrusted_initial = c.untrusted, c.untrusted
	v.name, v.initial = strings.clone(name), strings.clone(value)
	assign(v,value)
	c.slots[i] = v
	c.count = max(c.count,i+1)
	v.next = c.first
	if c.first != nil do c.first.prev = v
	c.first = v
	index:=bucket(name)
	v.hash_next=c.buckets[index]
	c.buckets[index]=v
	c.modified |= bits
	return v,.None
}

change :: proc(c: ^Console, v: ^Var, value: string, force: bool, spelling := "") {
	name := spelling == "" ? v.name : spelling
	buf: [256]byte
	value := validate(v,value,buf[:],c)
	if !force && (v.latched || value != v.value) && refused(c,v) do return
	if v.latched {
		if value == v.value {
			clear_latch(v)
			return
		}
		if value == v.pending do return
	} else if value == v.value {
		v.untrusted &&= c.untrusted
		return
	}
	// Even refused writes set the global dirty mask.
	c.modified |= v.flags
	if !force {
		if v.flags & ROM != 0 { say(c,"%s is read only.\n",name); return }
		if v.flags & INIT != 0 { say(c,"%s is write protected.\n",name); return }
		if v.flags & CHEAT != 0 && c.cheats.integer == 0 {
			say(c,"%s is cheat protected.\n",name)
			return
		}
		if v.flags & LATCH != 0 {
			replace(&v.pending,value)
			v.latched, v.modified = true,true
			v.untrusted |= c.untrusted
			v.changes += 1
			say(c,"%s will be changed upon restarting.\n",name)
			return
		}
	}
	assign(v,value)
	clear_latch(v)
	v.untrusted = c.untrusted
}

refused :: proc(c: ^Console, v: ^Var) -> bool {
	if !c.untrusted || v.flags & PROTECTED == 0 do return false
	say(c,"%s is protected. A game module or server cannot change it.\n",v.name)
	return true
}

// Back to the default, whoever chose that.
restore :: proc(c: ^Console, v: ^Var, force: bool, name := "") {
	change(c,v,v.initial,force,name)
	v.untrusted |= v.untrusted_initial
}

Source :: enum { Console, Engine, Restricted }
set :: proc(c: ^Console, name, value: string, source := Source.Console) -> (^Var, engine.Kind) {
	if bad_name(name) do say(c,"invalid cvar name string: %s\n",name)
	name := bad_name(name) ? "BADNAME" : name
	v := find(c,name)
	untrusted := c.untrusted
	defer c.untrusted = untrusted
	c.untrusted |= source == .Restricted
	if v == nil do return get(c,name,value,source == .Console ? USER_CREATED : 0)
	if source == .Restricted && v.flags & PROTECTED != 0 {
		buf: [4096]byte
		msg := fmt.bprintf(buf[:],"Restricted source tried to set \"%s\" to \"%s\"",name,value)
		return nil,engine.raise_error(c.errors,.Drop,msg)
	}
	change(c,v,value,source != .Console,name)
	return v,.None
}

check_range :: proc(c: ^Console, v: ^Var, low, high: f32, integral: bool) {
	v.low, v.high, v.integral, v.bounded = low, high, integral, true
	change(c,v,v.value,true)
}

set_number :: proc(c: ^Console, name: string, x: f32, restricted := false) -> engine.Kind {
	buf: [32]byte
	s := x == f32(i32(x)) ? fmt.bprintf(buf[:31],"%d",i32(x)) : fmt.bprintf(buf[:31],"%.6f",x)
	_, err := set(c,name,s,restricted ? Source.Restricted : Source.Engine)
	return err
}

describe :: proc(v: ^Var, text: string) {
	if text != "" do replace(&v.description,text)
}

reset :: proc(c: ^Console, name: string, force := false) {
	if bad_name(name) do say(c,"invalid cvar name string: %s\n",name)
	key := bad_name(name) ? "BADNAME" : name
	if v := find(c,key); v != nil do restore(c,v,force,key)
}

unset :: proc(c: ^Console, v: ^Var) {
	c.modified |= v.flags
	if v.prev != nil { v.prev.next = v.next } else { c.first = v.next }
	if v.next != nil do v.next.prev = v.prev
	link:=&c.buckets[bucket(v.name)]
	for link^!=v do link=&link^.hash_next
	link^=v.hash_next
	c.slots[v.handle] = nil
	delete(v.name)
	delete(v.initial)
	delete(v.description)
	delete(v.value)
	clear_latch(v)
	free(v)
}

restart :: proc(c: ^Console, unset_vm: bool) {
	for v := c.first; v != nil; {
		next := v.next
		if v.flags & USER_CREATED != 0 || (unset_vm && v.flags & VM_CREATED != 0) {
			unset(c,v)
		} else if v.flags & (ROM|INIT|NORESTART) == 0 {
			restore(c,v,false)
		}
		v = next
	}
}

reset_cheats :: proc(c: ^Console) {
	for v := c.first; v != nil; v = v.next {
		if v.flags & CHEAT != 0 {
			clear_latch(v)
			restore(c,v,true)
		}
	}
}
