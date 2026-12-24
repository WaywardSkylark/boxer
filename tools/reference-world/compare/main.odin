// SPDX-License-Identifier: GPL-2.0-or-later
package main

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import engine "../../../src/core"
import fs "../../../src/files"

print_list :: proc(s: ^fs.System, label: string, which: fs.Pak_List) {
	v := fs.pak_list(s, which)
	defer delete(v)
	fmt.printf("%s\t%s\n", label, v)
}

main :: proc() {
	if len(os.args) < 3 do os.exit(2)
	errors: engine.Errors
	s: fs.System
	fs.init(&s, &errors, "", 12345)
	s.dedicated = true
	defer fs.destroy(&s)
	if fs.add_game(&s, os.args[1],"baseq3") != .None do os.exit(1)
	sums: [dynamic]i32
	defer delete(sums)
	for a in os.args[3:] {
		n, ok := strconv.parse_int(a, 10)
		if !ok do os.exit(2)
		append(&sums, i32(n))
	}
	fs.set_pure(&s, sums[:])
	for m, i in s.order {
		if p := m.pak; p != nil {
			fmt.printf("search\t%d\t%s/%s.pk3 %d %d %d\n", i, m.game, m.name, len(p.entries), p.sum, p.pure)
		} else {
			fmt.printf("search\t%d\tdir %s\n", i, m.name)
		}
	}
	print_list(&s, "pure\tloaded", .Pure)
	print_list(&s, "loaded\tnames", .Names)
	print_list(&s, "loaded\tsums", .Checksums)
	data, err := os.read_entire_file(os.args[2], context.allocator)
	if err != nil do os.exit(2)
	defer delete(data)
	input := string(data)
	for line in strings.split_iterator(&input, "\n") {
		if len(line) < 2 do continue
		name := line[2:]
		if line[0] == 'F' {
			f, ok := fs.open(&s, name)
			if !ok {
				fmt.printf("file\t%s\tmissing\n", name)
				continue
			}
			defer fs.close(&f)
			sum, kind := fs.checksum(&s, &f)
			if kind != .None {
				fmt.eprintf("read failure: %s in %s\n", name, f.source)
				os.exit(1)
			}
			fmt.printf("file\t%s\t%s %d %08x\n", name, f.source, f.size, sum)
		} else {
			path, ext := name, ""
			if i := strings.index_byte(name, '\t'); i >= 0 {
				path, ext = name[:i], name[i+1:]
			}
			names := fs.list(&s, path, ext)
			defer fs.free_list(names)
			fmt.printf("directory\t%s\t%d\n", path, len(names))
			for v, i in names do fmt.printf("entry\t%d\t%s\n", i, v)
		}
	}
	print_list(&s, "referenced\tnames", .Referenced_Names)
	print_list(&s, "referenced\tsums", .Referenced_Checksums)
	print_list(&s, "pure\treferenced", .Referenced_Pure)
}
