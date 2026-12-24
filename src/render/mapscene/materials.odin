// SPDX-License-Identifier: GPL-2.0-or-later
package mapscene

import "core:strings"
import fs "../../files"
import engine "../../core"
import world "../../world"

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

parse_material :: proc(src: ^string) -> (m: Material) {
	depth := 1
	for depth > 0 {
		t := token(src)
		if t.kind == .End { break }
		if t.kind == .Open { depth += 1; continue }
		if t.kind == .Close { depth -= 1; continue }
		k := t.text
		if depth == 1 {
			if strings.equal_fold(k,"skyparms") {
				sky := token(src).text
				if sky != "-" do m.sky = sky
			}
			if strings.equal_fold(k,"cull") {
				mode := token(src).text
				m.two_sided = strings.equal_fold(mode,"none") || strings.equal_fold(mode,"disable") || strings.equal_fold(mode,"twosided")
			}
			if strings.equal_fold(k,"nopicmip") || strings.equal_fold(k,"nomipmaps") do m.no_mip = true
		}
		if depth != 2 || m.picture != "" { continue }
		anim := strings.equal_fold(k,"animmap")
		if !anim && !strings.equal_fold(k,"map") && !strings.equal_fold(k,"clampmap") { continue }
		if anim do _ = token(src)
		pic := token(src).text
		if len(pic) > 0 && pic[0] != '$' && pic[0] != '*' do m.picture = pic
	}
	return
}

read_materials :: proc(s: ^Scene, files: ^fs.System) -> engine.Kind {
	s.materials = make([]Material,len(s.w.shaders))
	// The same picture name can have several BSP entries with different
	// contents flags. Resolve the script once, then copy its result.
	canonical := make([]int,len(s.materials))
	defer delete(canonical)
	wanted := make(map[string]int)
	defer {
		for k in wanted do delete(k)
		delete(wanted)
	}
	for &shader,i in s.w.shaders {
		k := strings.to_lower(world.name(shader.name[:]))
		if index,exists := wanted[k]; exists {
			canonical[i] = index
			delete(k)
			continue
		}
		canonical[i] = i
		wanted[k] = i
	}
	names := fs.list(files,"scripts",".shader")
	defer fs.free_list(names)
	#reverse for name in names {
		path := strings.concatenate({"scripts/",name})
		defer delete(path)
		f,found := fs.open(files,path)
		if !found { continue }
		defer fs.close(&f)
		bytes := fs.read(files,&f) or_return
		defer delete(bytes)
		src := string(bytes[:])
		for len(src)>0 {
			label := token(&src)
			if label.kind != .Word || token(&src).kind != .Open { break }
			mat := parse_material(&src)
			key := strings.to_lower(label.text)
			defer delete(key)
			i,ok := wanted[key]
			if !ok || s.materials[i].picture != "" { continue }
			if mat.picture == "" do mat.picture = world.name(s.w.shaders[i].name[:])
			mat.picture = strings.clone(mat.picture)
			mat.sky = strings.clone(mat.sky)
			s.materials[i] = mat
		}
	}
	for &m,i in s.materials {
		if i != canonical[i] {
			m = s.materials[canonical[i]]
			m.picture = strings.clone(m.picture)
			m.sky = strings.clone(m.sky)
		} else if m.picture == "" {
			m.picture = strings.clone(world.name(s.w.shaders[i].name[:]))
		}
	}
	return .None
}
