// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strings"
Token :: struct {
	kind: enum { End, Word, Open, Close },
	text: string,
}

token :: proc(src: ^string) -> Token {
	s := src^
	defer src^ = s
	for len(s) > 0 {
		if s[0] <= ' ' { s = s[1:]; continue }
		if strings.has_prefix(s,"//") {
			i := strings.index_byte(s,'\n')
			if i < 0 { s = ""; break }
			s = s[i+1:]
			continue
		}
		if strings.has_prefix(s,"/*") {
			i := strings.index(s,"*/")
			if i < 0 { s = ""; break }
			s = s[i+2:]
			continue
		}
		if s[0] == '{' || s[0] == '}' {
			part := s[:1]
			s = s[1:]
			return {part == "{" ? .Open : .Close, part}
		}
		if s[0] == '"' {
			s = s[1:]
			i := strings.index_byte(s,'"')
			if i < 0 { s = ""; break }
			part := s[:i]
			s = s[i+1:]
			return {.Word, part}
		}
		i := 1
		for i < len(s) && s[i] > ' ' && s[i] != '{' && s[i] != '}' do i += 1
		part := s[:i]
		s = s[i:]
		return {.Word, part}
	}
	return {}
}
