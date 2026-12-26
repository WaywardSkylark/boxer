// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package console

import "core:fmt"
import "core:strings"
import engine "../core"

Callback :: proc(c: ^Console, args: []string) -> engine.Kind
Command :: struct {
	name: string,
	call: Callback,
}

say :: proc(c: ^Console, format: string, args: ..any) {
	if c.print == nil do return
	buf: [4096]byte
	c.print(c.host,fmt.bprintf(buf[:],format,..args))
}

register :: proc(c: ^Console, name: string, call: Callback) -> bool {
	for cmd in c.commands {
		if same(cmd.name,name) {
			if call != nil do say(c,"Cmd_AddCommand: %s already defined\n",name)
			return false
		}
	}
	append(&c.commands, Command{strings.clone(name),call})
	return true
}

remove_command :: proc(c: ^Console, name: string, restricted: bool) -> engine.Kind {
	for cmd,i in c.commands {
		if !same(cmd.name,name) do continue
		if restricted && cmd.call != nil {
			return engine.raise_error(c.errors,.Drop,"Restricted source tried to remove system command")
		}
		if name == cmd.name {
			delete(cmd.name)
			ordered_remove(&c.commands,i)
		}
		break
	}
	return .None
}

execute_line :: proc(c: ^Console, line: string) -> engine.Kind {
	if c.errors.pending != .None do return c.errors.pending
	storage: [1024]string
	return dispatch(c,line,tokenize(line, storage[:]))
}

dispatch :: proc(c: ^Console, line: string, args: []string) -> engine.Kind {
	if len(args) == 0 do return .None
	// End of array is the head of C's move-to-front list.
	for cmd, i in c.commands {
		if !same(cmd.name,args[0]) do continue
		ordered_remove(&c.commands,i)
		append(&c.commands,cmd)
		if cmd.call != nil do return cmd.call(c,args)
		break
	}
	if v := find(c,args[0]); v != nil && !(c.remote && v.host_only) {
		if len(args) == 1 {
			show(c,v)
		} else {
			text := strings.join(args[1:]," ")
			defer delete(text)
			change(c,v,text,false)
		}
	} else if c.forward != nil {
		c.forward(c.host,line,args)
	}
	return .None
}

show :: proc(c: ^Console, v: ^Var) {
	say(c,"\"%s\" is:\"%s^7\"",v.name,v.value)
	if v.flags & ROM == 0 {
		if same(v.value,v.initial) {
			say(c,", the default")
		} else {
			say(c," default:\"%s^7\"",v.initial)
		}
	}
	say(c,"\n")
	if v.latched do say(c,"latched: \"%s\"\n",v.pending)
	if v.description != "" do say(c,"%s\n",v.description)
}

exec :: proc(c: ^Console, name: string, quiet: bool) {
	buf: [64]byte
	s := name[:min(len(name),63)]
	if strings.last_index_byte(s,'.') <= strings.last_index_byte(s,'/') {
		n := copy(buf[:63],s)
		n += copy(buf[n:63],".cfg")
		s = string(buf[:n])
	}
	if c.read != nil {
		if text,untrusted,ok := c.read(c.host,s); ok {
			if !quiet do say(c,"execing %s\n",s)
			was := c.untrusted
			defer c.untrusted = was
			c.untrusted |= untrusted
			insert(c,text)
			return
		}
	}
	say(c,"couldn't exec %s\n",s)
}

builtin :: proc(c: ^Console, args: []string) -> engine.Kind {
	n := len(args)
	cmd := args[0]
	name := n >= 2 ? args[1] : ""
	v := find(c,name)
	switch {
	case same(cmd,"wait"):
		c.wait = n == 2 ? int(integer(name)) : 1
		if c.wait < 0 do c.wait = 1
	case same(cmd,"exec"), same(cmd,"execq"):
		if n == 2 {
			exec(c,name,same(cmd,"execq"))
		} else if same(cmd,"execq") {
			say(c,"execq <filename> : execute a script file without notification\n")
		} else {
			say(c,"exec <filename> : execute a script file\n")
		}
	case same(cmd,"vstr"):
		if n != 2 {
			say(c,"vstr <variablename> : execute a variable command\n")
			return .None
		}
		value := v != nil ? v.value : ""
		untrusted := c.untrusted
		defer c.untrusted = untrusted
		c.untrusted |= v != nil && v.untrusted
		s := strings.concatenate({value,"\n"})
		defer delete(s)
		insert(c,s)
	case same(cmd,"echo"):
		text := strings.join(args[1:]," ")
		defer delete(text)
		say(c,"%s\n",text)
	case same(cmd,"reset"):
		if n == 2 { reset(c,name) } else { say(c,"usage: reset <variable>\n") }
	case same(cmd,"unset"):
		if n != 2 {
			say(c,"Usage: %s <varname>\n",cmd)
		} else if v != nil {
			if v.flags & USER_CREATED != 0 { unset(c,v) } else { say(c,"Error: %s: Variable %s is not user created.\n",cmd,v.name) }
		}
	case same(cmd,"untrusted"):
		untrusted := c.untrusted
		defer c.untrusted = untrusted
		c.untrusted = true
		text := strings.join(args[1:]," ")
		defer delete(text)
		return dispatch(c,text,args[1:])
	case same(cmd,"cvar_restart"):
		restart(c,false)
	case same(cmd,"toggle"):
		if n < 2 { say(c,"usage: toggle <variable> [value1, value2, ...]\n"); return .None }
		if n == 3 { say(c,"toggle: nothing to toggle to\n"); return .None }
		value := v == nil || v.number == 0 ? "1" : "0"
		if n >= 4 {
			value = args[2]
			current := v != nil ? v.value : ""
			for i in 2..<n-1 {
				if args[i] == current {
					value = args[i+1]
					break
				}
			}
		}
		_,err := set(c,name,value)
		return err
	case same(cmd,"cmdlist"),same(cmd,"cvarlist"),same(cmd,"cvar_modified"):
		list(c,cmd,name)
	case:
		if n != 2 && same(cmd,"print") {
			say(c,"usage: print <variable>\n")
		} else if n < 2 {
			say(c,"usage: %s <variable> <value>\n",cmd)
		} else if n == 2 {
			if v != nil { show(c,v) } else { say(c,"Cvar %s does not exist.\n",name) }
		} else if n >= 3 && !same(cmd,"print") {
			text := strings.join(args[2:]," ")
			defer delete(text)
			target := set(c,name,text) or_return
			// C switches on the original fourth byte, even after a refused write.
			if len(cmd) > 3 && !(c.untrusted && target.flags & PROTECTED != 0) {
				flag: u32
				switch cmd[3] {
				case 'a': flag = ARCHIVE
				case 's': flag = SERVERINFO
				case 'u': flag = USERINFO
				}
				c.modified |= flag &~ target.flags
				target.flags |= flag
			}
		}
	}
	return .None
}

// Com_Filter consumes a prefix. '*' searches for the next literal run
// once, without backtracking when a later component fails.
matches :: proc(pattern, name: string) -> bool {
	i,j := 0,0
	upper :: proc(b: byte) -> byte { return 'a' <= b && b <= 'z' ? b-32 : b }
	for i < len(pattern) {
		ch := pattern[i]
		i += 1
		if ch == '*' {
			start := i
			for i < len(pattern) && pattern[i] != '*' && pattern[i] != '?' && pattern[i] != '[' do i += 1
			size := i-start
			for j+size <= len(name) && !same(pattern[start:i],name[j:j+size]) do j += 1
			j += size
			if j > len(name) do return false
			continue
		}
		if j == len(name) do return false
		c := upper(name[j])
		if ch == '[' {
			if i < len(pattern) && pattern[i]=='[' do continue
			found := false
			for i < len(pattern) {
				if pattern[i] == ']' && (i+1 == len(pattern) || pattern[i+1] != ']') do break
				if i+2 < len(pattern) && pattern[i+1]=='-' && (pattern[i+2]!=']' || (i+3<len(pattern) && pattern[i+3]==']')) {
					found = found || (upper(pattern[i]) <= c && c <= upper(pattern[i+2]))
					i += 3
				} else {
					found = found || upper(pattern[i]) == c
					i += 1
				}
			}
			if !found || i == len(pattern) do return false
			i += 1
		} else if ch != '?' && upper(ch) != c do return false
		j += 1
	}
	return true
}

list :: proc(c: ^Console, cmd, pattern: string) {
	total := 0
	if same(cmd,"cmdlist") {
		#reverse for command in c.commands {
			if matches(pattern,command.name) {
				say(c,"%s\n",command.name)
				total += 1
			}
		}
		say(c,"%d commands\n",total)
		return
	}
	changed := same(cmd,"cvar_modified")
	for v := c.first; v != nil; v = v.next {
		s := v.latched ? v.pending : v.value
		if changed && s == v.initial do continue
		total += 1
		if !matches(pattern,v.name) do continue
		columns := [9]u32{SERVERINFO,SYSTEMINFO,USERINFO,ROM,INIT,ARCHIVE,LATCH,CHEAT,USER_CREATED}
		labels: [9]byte
		letters := "SsURIALC?"
		for bit,i in columns do labels[i] = v.flags & bit != 0 ? letters[i] : ' '
		if changed {
			say(c,"%s %s \"%s\", default \"%s\"\n",string(labels[:]),v.name,s,v.initial)
		} else {
			say(c,"%s %s \"%s\"\n",string(labels[:]),v.name,v.value)
		}
	}
	if changed {
		say(c,"\n%d total modified cvars\n",total)
	} else {
		say(c,"\n%d total cvars\n%d cvar indexes\n",total,c.count)
	}
}
