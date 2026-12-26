// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package console

import "core:strings"
import engine "../core"

// The layout is shared with vmCvar_t, including its terminating zero.
VM_Var :: struct {
	handle, changes: i32,
	number: f32,
	integer: i32,
	text: [256]byte,
}
#assert(size_of(VM_Var) == 272)

vm_update :: proc(c: ^Console, dst: ^VM_Var) -> engine.Kind {
	if dst.handle < 0 || int(dst.handle) >= c.count {
		return engine.raise_error(c.errors,.Drop,"Cvar_Update: handle out of range")
	}
	v := c.slots[dst.handle]
	if v == nil || v.changes == dst.changes do return .None
	dst.changes = v.changes
	if len(v.value) >= len(dst.text) {
		return engine.raise_error(c.errors,.Drop,"Cvar_Update: value exceeds MAX_CVAR_VALUE_STRING")
	}
	dst.integer, dst.number = v.integer, v.number
	n := copy(dst.text[:], v.value)
	dst.text[n] = 0
	return .None
}

vm_register :: proc(c: ^Console, dst: ^VM_Var, name, initial: string, requested: u32) -> engine.Kind {
	bits := requested &~ (USER_CREATED|SERVER_CREATED|PROTECTED|MODIFIED|NONEXISTENT)
	if bits & ARCHIVE != 0 do bits &~= ROM
	v := find(c,name)
	if v == nil || v.flags & PROTECTED == 0 {
		err: engine.Kind
		v, err = get(c,name,initial,bits|VM_CREATED)
		if err != .None do return err
	}
	if dst == nil do return .None
	dst.handle, dst.changes = v.handle,-1
	return vm_update(c,dst)
}

// The caller validates fs_game paths before applying server system info.
server_set :: proc(c: ^Console, name,value: string) -> engine.Kind {
	v := find(c,name)
	if v == nil {
		untrusted := c.untrusted
		defer c.untrusted = untrusted
		c.untrusted = true
		_, err := get(c,name,value,SERVER_CREATED|ROM)
		return err
	}
	if v.flags & (SYSTEMINFO|SERVER_CREATED|USER_CREATED) == 0 &&
	   !same(name,"g_synchronousClients") && !same(name,"pmove_fixed") && !same(name,"pmove_msec") {
		return .None
	}
	_, err := set(c,name,value,.Restricted)
	return err
}

// Caller owns both returned strings. Normal info prepends each accepted
// pair, big info appends it and retains empty values.
info :: proc(c: ^Console, mask: u32, big := false) -> string {
	buf: [8192]byte
	limit := big ? len(buf) : 1024
	n := 0
	for v := c.first; v != nil; v = v.next {
		if v.flags & mask == 0 || (!big && v.value == "") do continue
		if bad_name(v.value) {
			for ch in "\\;\"" {
				if strings.index_byte(v.value,byte(ch)) >= 0 {
					say(c,"^3Can't use keys or values with a '%c': %s = %s\n",ch,v.name,v.value)
					break
				}
			}
			continue
		}
		size := min(len(v.name)+len(v.value)+2,limit-1)
		if n+size >= limit {
			say(c,big ? "BIG Info string length exceeded\n" : "Info string length exceeded\n")
			continue
		}
		start := big ? n : limit-n-size
		dst := buf[start:start+size]
		dst[0] = '\\'
		i := 1+copy(dst[1:],v.name)
		if i < size {
			dst[i] = '\\'
			copy(dst[i+1:],v.value)
		}
		n += size
	}
	if big do return strings.clone(string(buf[:n]))
	return strings.clone(string(buf[limit-n:limit]))
}

// Whether text from a game module could reach a protected setting or the voice
// commands when the player runs it, by name or through other text. A name
// cannot be put together from parts, so a search for it is enough.
risky :: proc(c: ^Console, text: string) -> bool {
	has :: proc(text, name: string) -> bool {
		for i in 0..=len(text)-len(name) do if same(text[i:i+len(name)],name) do return true
		return false
	}
	for name in ([]string{"voip","vstr","exec","cvar_restart"}) do if has(text,name) do return true
	for v := c.first; v != nil; v = v.next do if v.flags & PROTECTED != 0 && has(text,v.name) do return true
	return false
}

// One line of a config file. The origin stays with it where that matters, and
// text that could end its line early is left out.
write_line :: proc(c: ^Console, b: ^strings.Builder, untrusted: bool, command, name, text: string) {
	if untrusted && (risky(c,text) || risky(c,name)) {
		if strings.contains_any(text,"\"\n\r") || strings.contains_any(name,"\"\n\r") || len(name)+len(text) > 990 {
			say(c,"^3WARNING: a value from a game module was not saved\n")
			return
		}
		strings.write_string(b,"untrusted ")
	}
	for part in ([]string{command," ",name," \"",text,"\"\n"}) do strings.write_string(b,part)
}

archive :: proc(c: ^Console) -> string {
	b: strings.Builder
	defer strings.builder_destroy(&b)
	for v := c.first; v != nil; v = v.next {
		if v.flags & ARCHIVE == 0 || same(v.name,"cl_cdkey") do continue
		s := v.latched ? v.pending : v.value
		if len(v.name)+len(s)+10 > 1024 {
			say(c,"^3WARNING: value of variable \"%s\" too long to write to file\n",v.name)
			continue
		}
		write_line(c,&b,v.untrusted,"seta",v.name,s)
	}
	return strings.clone(strings.to_string(b))
}
