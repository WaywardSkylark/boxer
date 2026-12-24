// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:fmt"
import "core:os"
import "core:strings"

Pak_List :: enum { Names, Checksums, Pure, Referenced_Names, Referenced_Checksums, Referenced_Pure }

// The spaces, including the trailing space on checksum lists, are on the wire.
pak_list :: proc(fs: ^System, which: Pak_List, base := "baseq3") -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	if which == .Referenced_Pure {
		for flag in ([]Reference{.CGame, .UI}) {
			for m in fs.order {
				if m.pak != nil && flag in m.pak.refs {
					fmt.sbprintf(&b, "%d ", m.pak.pure)
					break
				}
			}
		}
		strings.write_string(&b, "@ ")
	}
	sum, count := fs.feed, i32(0)
	for m in fs.order {
		p := m.pak
		if p == nil { continue }
		if which == .Referenced_Checksums || which == .Referenced_Names {
			if p.refs == {} && len(m.game) >= len(base) && same(m.game[:len(base)], base) { continue }
		}
		switch which {
		case .Names, .Referenced_Names:
			if len(strings.to_string(b)) > 0 do strings.write_string(&b, " ")
			if which == .Referenced_Names do fmt.sbprintf(&b, "%s/", m.game)
			strings.write_string(&b, m.name)
		case .Checksums, .Referenced_Checksums:
			fmt.sbprintf(&b, "%d ", p.sum)
		case .Pure:
			fmt.sbprintf(&b, "%d ", p.pure)
		case .Referenced_Pure:
			if .General in p.refs {
				fmt.sbprintf(&b, "%d ", p.pure)
				sum ~= p.pure
				count += 1
			}
		}
	}
	if which == .Referenced_Pure do fmt.sbprintf(&b, "%d ", sum ~ count)
	s := strings.to_string(b)
	return strings.clone(s[:min(8191, len(s))])
}

path_depth :: proc(path: string) -> (depth, last: int) {
	for i in 0..<len(path) {
		if path[i] == '/' || path[i] == '\\' {
			depth += 1
			last = i
		}
	}
	return
}

free_list :: proc(names: [dynamic]string) {
	for name in names do delete(name)
	delete(names)
}

add_name :: proc(out: ^[dynamic]string, seen: ^map[string]bool, name: string) {
	if len(out^) >= 4095 do return
	key := make([]byte, len(name))
	for &c, i in key do c = lower(name[i])
	if seen^[string(key)] {
		delete(key)
		return
	}
	seen^[string(key)] = true
	append(out, strings.clone(name))
}

// FS_ListFiles scans the central directory in archive order. C compares a
// prefix (without requiring a slash boundary) and allows two levels of depth.
list :: proc(fs: ^System, path, ext: string, allow_disk := false) -> (out: [dynamic]string) {
	prefix := path
	if suffix(path, "/") || suffix(path, "\\") do prefix = path[:len(path)-1]
	if prefix != "" && !safe_path(prefix) do return
	if prefix == "" && path != "" do return
	depth, _ := path_depth(path)
	skip := len(prefix) + (len(prefix)>0 ? 1 : 0)
	seen := make(map[string]bool)
	defer {
		for key in seen do delete(key)
		delete(seen)
	}
	for m in fs.order {
		if m.pak != nil {
			if !m.allowed { continue }
			for e in m.pak.entries {
				if e.depth-depth > 2 || len(prefix)>e.last || !same(e.name[:len(prefix)], prefix) ||
				   !suffix(e.name, ext) { continue }
				add_name(&out, &seen, e.name[skip:])
			}
		} else if !fs.pure || allow_disk {
			dir := strings.join([]string{m.path, prefix},"/")
			defer delete(dir)
			if prefix != "" && !disk_path(dir, len(m.path), .Directory) { continue }
			items, err := os.read_all_directory_by_path(dir, context.allocator)
			if err != nil { continue }
			defer os.file_info_slice_delete(items, context.allocator)
			if ext == "/" {
				add_name(&out, &seen, ".")
				add_name(&out, &seen, "..")
			}
			for item in items {
				if (ext == "/" && item.type == .Directory) ||
				   (item.type == .Regular && suffix(item.name, ext)) {
					add_name(&out, &seen, item.name)
				}
			}
		}
	}
	return
}

// The VM receives NUL-terminated names, with the same spare byte and strict
// inequality as FS_GetFileList. Mod entries are name/description pairs.
file_list :: proc(fs: ^System, path, ext: string, dst: []byte) -> (count: int) {
	if len(dst) == 0 { return 0 }
	dst[0] = 0
	if same(path, "$modlist") { return mod_list(fs, dst) }
	names := list(fs, path, ext)
	defer free_list(names)
	at := 0
	for name in names {
		if at + len(name)+2 >= len(dst) { break }
		at += copy(dst[at:], name)
		dst[at] = 0
		at += 1
		count += 1
	}
	return
}

mod_list :: proc(fs: ^System, dst: []byte) -> (count: int) {
	at := 0
	seen := make(map[string]bool)
	defer {
		for key in seen do delete(key)
		delete(seen)
	}
	#reverse for root in fs.roots {
		items, err := os.read_all_directory_by_path(root, context.allocator)
		if err != nil { continue }
		defer os.file_info_slice_delete(items, context.allocator)
		for item in items {
			name := item.name
			if item.type != .Directory || !safe_path(name) || name[0] == '.' || same(name, "baseq3") { continue }
			key := strings.to_lower(name)
			if seen[key] {
				delete(key)
				continue
			}
			seen[key] = true
			desc := name
			buf: [256]byte
			have_desc, have_pak := false, false
			#reverse for search in fs.roots {
				dir := strings.join([]string{search, name},"/")
				defer delete(dir)
				if !disk_path(dir, len(search), .Directory) { continue }
				entries, e := os.read_all_directory_by_path(dir, context.allocator)
				if e != nil { continue }
				defer os.file_info_slice_delete(entries, context.allocator)
				for ent in entries {
					if (ent.type == .Directory && suffix(ent.name, ".pk3dir")) ||
					   (ent.type == .Regular && suffix(ent.name, ".pk3")) {
						have_pak = true
					}
				}
				if !have_desc {
					file := strings.concatenate({dir, "/description.txt"})
					defer delete(file)
					if !disk_path(file, len(dir), .Regular) { continue }
					f, open_err := os.open(file)
					if open_err != nil { continue }
					defer os.close(f)
					have_desc = true
					n, _ := os.read(f, buf[:])
					if n > 0 {
						desc = string(buf[:n])
						if i := strings.index_byte(desc, 0); i >= 0 { desc = desc[:i] }
					}
				}
			}
			if !have_pak { continue }
			if at+len(name)+len(desc)+4 >= len(dst) { return }
			for part in ([]string{name, desc}) {
				at += copy(dst[at:], part)
				dst[at] = 0
				at += 1
			}
			count += 1
		}
	}
	return
}
