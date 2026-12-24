// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strings"
import fs "../../files"
import engine "../../core"
import world "../../world"
import sh "../script"

// Minimal stage selection for the viewer. Keep only the first real map and
// the outer sky name. Tokens borrow the current script while it is parsed.
Material :: struct {
	picture, sky: string,
	two_sided, no_mip: bool,
}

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

read_materials :: proc(s: ^Scene, files: ^fs.System) -> engine.Kind {
	lib: sh.Library
	defer sh.destroy(&lib)
	sh.load(&lib,files) or_return
	s.materials = make([]Material,len(s.w.shaders))
	for &shader,i in s.w.shaders {
		name := world.name(shader.name[:])
		m := &s.materials[i]
		program: sh.Shader
		if body,found := sh.lookup(&lib,name); found && sh.parse(body,&program) {
			sh.finish(&program)
			m.two_sided = program.cull == .Both
			m.no_mip = program.no_picmip
			m.sky = strings.clone(program.outer)
			for &stage in program.stages[:program.count] {
				image := stage.images[0]
				if len(image)>0 && image[0]!='$' && image[0]!='*' {
					name = image
					break
				}
			}
		}
		m.picture = strings.clone(name)
	}
	return .None
}
