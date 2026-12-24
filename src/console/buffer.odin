// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package console

import "core:strings"
import engine "../core"

c_text :: proc(s: string) -> string {
	if i := strings.index_byte(s,0); i >= 0 do return s[:i]
	return s
}

add :: proc(c: ^Console, text: string) -> bool {
	s := c_text(text)
	if len(s) >= len(c.queue)-c.used {
		say(c,"Cbuf_AddText: overflow\n")
		return false
	}
	c.used += copy(c.queue[c.used:],s)
	return true
}

insert :: proc(c: ^Console, text: string) -> bool {
	s := c_text(text)
	if len(s) >= len(c.queue)-c.used {
		say(c,"Cbuf_InsertText overflowed\n")
		return false
	}
	copy(c.queue[len(s)+1:],c.queue[:c.used])
	copy(c.queue[:],s)
	c.queue[len(s)] = '\n'
	c.used += len(s)+1
	return true
}

// The buffer scanner and argument parser are intentionally distinct.
// A closing block comment consumes the slash as a command delimiter.
execute :: proc(c: ^Console) -> engine.Kind {
	block, slash := false,false
	line: [1024]byte
	budget := 65536
	for c.used > 0 {
		if c.wait > 0 {
			c.wait -= 1
			break
		}
		if budget == 0 {
			c.used = 0
			return engine.raise_error(c.errors,.Drop,"command expansion limit")
		}
		budget -= 1
		quoted := false
		i := 0
		for ; i < c.used; i += 1 {
			ch := c.queue[i]
			if ch == '"' do quoted = !quoted
			if !quoted {
				if i+1 < c.used {
					next := c.queue[i+1]
					if !block && ch == '/' && next == '/' {
						slash = true
					} else if !slash && ch == '/' && next == '*' {
						block = true
					} else if block && ch == '*' && next == '/' {
						block = false
						i += 1
						break
					}
				}
				if !slash && !block && ch == ';' do break
			}
			if !block && (ch == '\n' || ch == '\r') {
				slash = false
				break
			}
		}
		i = min(i,len(line)-1)
		copy(line[:],c.queue[:i])
		// Remove before dispatch, so exec can prepend to the remainder.
		c.used = copy(c.queue[:],c.queue[min(i+1,c.used):c.used])
		execute_line(c,string(line[:i])) or_return
	}
	return .None
}

// Tokens borrow their source and remain valid only as long as that text.
tokenize :: proc(text: string, dst: []string, ignore_quotes := false) -> []string {
	s := c_text(text)
	i,n := 0,0
	for i < len(s) && n < min(len(dst),1024) {
		if i8(s[i]) <= ' ' {
			i += 1
			continue
		}
		if strings.has_prefix(s[i:],"//") do break
		if strings.has_prefix(s[i:],"/*") {
			end := strings.index(s[i:],"*/")
			if end < 0 do break
			i += end+2
			continue
		}
		start := i
		if !ignore_quotes && s[i] == '"' {
			i += 1
			start = i
			for i < len(s) && s[i] != '"' do i += 1
			dst[n] = s[start:i]
			if i < len(s) do i += 1
		} else {
			for i < len(s) && i8(s[i]) > ' ' {
				if !ignore_quotes && s[i] == '"' do break
				if s[i] == '/' && i+1 < len(s) && (s[i+1]=='/' || s[i+1]=='*') do break
				i += 1
			}
			dst[n] = s[start:i]
		}
		n += 1
	}
	return dst[:n]
}

// Cmd_Args_Sanitize, written into caller storage for the VM boundary.
sanitize :: proc(arg: string, dst: []byte) -> string {
	n := copy(dst[:min(255,len(dst))],arg)
	for &ch in dst[:n] {
		if ch == '\n' || ch == '\r' || ch == ';' do ch = ' '
	}
	return string(dst[:n])
}
