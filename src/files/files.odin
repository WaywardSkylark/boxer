// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:crypto"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import engine "../core"
import c "../console"

PROFILE_NAME :: "q3config.cfg"

Reference :: enum { General, UI, CGame }
References :: bit_set[Reference]
Mount :: struct {
	path, game, name: string,
	pak: ^Pak,
	expanded: bool,
	allowed: bool,
}

// The folder to look for the games in: the current one if it has baseq3,
// otherwise the program's own.
default_base :: proc(allocator:=context.temp_allocator) -> string {
	if os.is_directory("baseq3") do return "."
	dir,err:=os.get_executable_directory(allocator)
	return err==nil ? dir : "."
}

System :: struct {
	console:^c.Console,
	mounts, order: [dynamic]^Mount,
	roots: [dynamic]string,
	borrows: int,
	feed: i32,
	pure, dedicated: bool,
	home: string,
	errors: ^engine.Errors,
}

// The caller owns the error latch and the trusted home directory.
init :: proc(fs: ^System, errors: ^engine.Errors, home: string, feed: i32 = 0) {
	fs^ = {errors = errors, home = strings.clone(home), feed = feed}
}

destroy :: proc(fs: ^System) {
	for m in fs.mounts {
		if m.pak != nil {
			close_pak(m.pak)
			free(m.pak)
		}
		delete(m.path)
		delete(m.game)
		delete(m.name)
		free(m)
	}
	delete(fs.home)
	delete(fs.mounts)
	for root in fs.roots do delete(root)
	delete(fs.roots)
	delete(fs.order)
	fs^ = {}
}

lower :: proc(b: byte) -> byte {
	return 'A' <= b && b <= 'Z' ? b+32 : b
}

same :: proc(a, b: string) -> bool {
	if len(a) != len(b) { return false }
	for i in 0..<len(a) {
		if lower(a[i]) != lower(b[i]) { return false }
	}
	return true
}

suffix :: proc(name, ext: string) -> bool {
	return len(name) >= len(ext) && same(name[len(name)-len(ext):], ext)
}

path_char :: proc(b: byte) -> i8 {
	if b == '\\' || b == ':' { return '/' }
	return i8('a' <= b && b <= 'z' ? b-32 : b)
}

before :: proc(a, b: os.File_Info) -> bool {
	for i in 0..<min(len(a.name), len(b.name)) {
		x, y := path_char(a.name[i]), path_char(b.name[i])
		if x != y { return x < y }
	}
	return len(a.name) < len(b.name)
}

mount :: proc(fs: ^System, path, game, name: string, pak: ^Pak, expanded := false) {
	m := new(Mount)
	m^ = {path = strings.clone(path), game = strings.clone(game), name = strings.clone(name),
	      pak = pak, expanded = expanded}
	append(&fs.mounts, m)
}

// Add roots and game directories from lowest to highest priority, then call
// set_pure with the server list. The loose game directory precedes its paks.
add_game :: proc(fs: ^System, root, game: string) -> engine.Kind {
	if !safe_path(game) || strings.contains_any(game, "/\\") || root == "" || fs.pure {
		return engine.raise_error(fs.errors, .Drop, "Invalid game directory or mount order")
	}
	dir := strings.join([]string{root, game}, "/")
	defer delete(dir)
	for m in fs.mounts {
		if m.pak == nil && same(m.path, dir) { return .None }
	}
	known := false
	for old in fs.roots {
		if same(old, root) { known = true }
	}
	if !known do append(&fs.roots, strings.clone(root))
	// The game folder and its packages may be links, the player placed them.
	if info, err := os.stat(dir, context.allocator); err == nil {
		defer os.file_info_delete(info, context.allocator)
		if info.type != .Directory {
			return engine.raise_error(fs.errors, .Drop, "Invalid game directory")
		}
	}
	items, err := os.read_all_directory_by_path(dir, context.allocator)
	if err == nil {
		defer os.file_info_slice_delete(items, context.allocator)
		slice.sort_by(items, before)
		for item in items {
			if item.type == .Directory && suffix(item.name, ".pk3dir") {
				mount(fs, item.fullpath, game, item.name, nil, true)
			} else if suffix(item.name, ".pk3") && os.is_file(item.fullpath) {
				p := new(Pak)
				if !open_pak(p, item.fullpath, fs.feed) {
					free(p)
					continue
				}
				mount(fs, item.fullpath, game, item.name[:len(item.name)-4], p)
			}
		}
	}
	mount(fs, dir, game, game, nil)
	set_pure(fs, nil)
	return .None
}

set_pure :: proc(fs: ^System, sums: []i32) {
	clear(&fs.order)
	fs.pure = len(sums) > 0
	#reverse for m in fs.mounts {
		m.allowed = !fs.pure
		if fs.pure && m.expanded { continue }
		append(&fs.order, m)
	}
	// Promote one matching pak per advertised checksum, retaining the order
	// of all others, including duplicates. All matching checksums are legal.
	next := 0
	for sum in sums[:min(4096, len(sums))] {
		found := -1
		for m, i in fs.order {
			if m.pak == nil || m.pak.sum != sum { continue }
			m.allowed = true
			if i >= next && found < 0 do found = i
		}
		if found >= 0 {
			match := fs.order[found]
			for i := found; i > next; i -= 1 do fs.order[i] = fs.order[i-1]
			fs.order[next] = match
			next += 1
		}
	}
}

restart :: proc(fs: ^System, feed: i32, sums: []i32) {
	fs.feed = feed
	for m in fs.mounts {
		if m.pak == nil { continue }
		set_feed(m.pak, feed)
		m.pak.refs = {}
	}
	set_pure(fs, sums)
}

clear_references :: proc(fs: ^System, flags: References = {}) {
	for m in fs.mounts {
		if m.pak == nil { continue }
		if flags == {} do m.pak.refs = {}
		else do m.pak.refs -= flags
	}
}

reference :: proc(p: ^Pak, name: string) {
	general := !same(name, "vm/qagame.qvm") && !strings.contains(name, "levelshots")
	for ext in ([]string{".shader",".txt",".cfg",".config",".bot",".arena",".menu"}) {
		if suffix(name, ext) do general = false
	}
	if general do p.refs += {.General}
	if strings.contains(name, "cgame.qvm") do p.refs += {.CGame}
	if strings.contains(name, "ui.qvm") do p.refs += {.UI}
}

pure_loose :: proc(name: string) -> bool {
	for ext in ([]string{".cfg",".menu",".game",".dat"}) {
		if suffix(name, ext) { return true }
	}
	i := strings.last_index_byte(name, '.')
	if i < 0 || len(name)-i < 6 || !same(name[i:i+4],".dm_") { return false }
	proto := 0
	for j := i+4; j < len(name) && name[j] >= '0' && name[j] <= '9'; j += 1 {
		proto = proto*10+int(name[j]-'0')
		if proto > 71 { return false }
	}
	return proto == 71 || proto == 68 || proto == 67 || proto == 66
}

File :: struct {
	source: string,
	size: int,
	loose: ^os.File,
	pak: ^Pak,
	entry: Entry,
}

// Close before destroying the filesystem. Pak entries borrow its index.
close :: proc(f: ^File) {
	if f.loose != nil do os.close(f.loose)
	f^ = {}
}

open :: proc(fs: ^System, qpath: string) -> (File, bool) {
	return lookup(fs,qpath,nil)
}

// A location query follows the same pure and loose path rules without
// marking the package as referenced by the current game.
which :: proc(fs:^System,qpath:string)->string {
	path:string
	if f,ok:=lookup(fs,qpath,&path);ok do close(&f)
	return path
}

lookup :: proc(fs:^System,qpath:string,location:^string)->(File,bool) {
	name := qpath
	if len(name) > 0 && (name[0] == '/' || name[0] == '\\') do name = name[1:]
	if len(name) == 0 || len(name) >= 256 || strings.contains(name, "..") ||
	   strings.contains_any(name, ":\x00") { return {}, false }
	key, disk: [256]byte
	for i in 0..<len(name) {
		disk[i] = name[i] == '\\' ? '/' : name[i]
		key[i] = lower(disk[i])
	}
	// Any letter case, since a disk on Windows ignores it.
	normalized := string(key[:len(name)])
	if strings.contains(normalized, "q3key") do return {}, false
	path := string(disk[:len(name)])
	// Both startup paths read the same profile. Keep the legacy server name local too.
	local_config := normalized == "autoexec.cfg" || normalized == PROFILE_NAME ||
	                (fs.dedicated && normalized == "q3config_server.cfg")
	allow_disk := (!fs.pure || pure_loose(name)) && safe_path(path)
	for m in fs.order {
		if m.pak != nil {
			if !m.allowed || local_config { continue }
			i, ok := m.pak.index[normalized]
			if !ok { continue }
			e := m.pak.entries[i]
			if location!=nil {location^=m.path} else {reference(m.pak, name)}
			if fs.console!=nil && fs.console.debug.fs!=0 do c.say(fs.console,"FS_FOpenFileRead: %s (found in %s)\n",path,m.path)
			return {source = m.name, size = e.size, pak = m.pak, entry = e}, true
		}
		if !allow_disk { continue }
		full := strings.join([]string{m.path, path},"/")
		defer delete(full)
		if !disk_path(full, len(m.path), .Regular) { continue }
		f, err := os.open(full)
		if err != nil { continue }
		info, stat_err := os.fstat(f, context.allocator)
		defer os.file_info_delete(info, context.allocator)
		if stat_err != nil || info.type != .Regular || info.size < 0 || info.size > 0x7fffffff {
			os.close(f)
			continue
		}
		if location!=nil do location^=m.path
		if fs.console!=nil && fs.console.debug.fs!=0 do c.say(fs.console,"FS_FOpenFileRead: %s (found in %s)\n",path,m.path)
		return {source = "loose", size = int(info.size), loose = f}, true
	}
	if fs.console!=nil && fs.console.debug.fs!=0 do c.say(fs.console,"Can't find %s\n",path)
	return {}, false
}

read :: proc(fs: ^System, f: ^File) -> ([dynamic]byte, engine.Kind) {
	if f.pak != nil {
		data, ok := extract(f.pak, f.entry)
		if ok { return data, .None }
	} else if f.loose != nil && f.size <= MAX_MEMBER {
		data := make([dynamic]byte, f.size)
		if read_at(f.loose, 0, data[:]) { return data, .None }
		delete(data)
	}
	return nil, engine.raise_error(fs.errors, .Drop, "Invalid or unreadable game file")
}

// Stream large loose files (including the archives themselves).
checksum :: proc(fs: ^System, f: ^File) -> (value: u32, kind: engine.Kind) {
	if f.loose == nil {
		data := read(fs, f) or_return
		defer delete(data)
		return block_checksum(data[:]), .None
	}
	c := checksum_begin()
	buf := make([]byte, min(f.size, 256<<10))
	defer delete(buf)
	for i := 0; i < f.size; i += len(buf) {
		part := buf[:min(f.size-i, len(buf))]
		if !read_at(f.loose, i, part) { return 0, engine.raise_error(fs.errors, .Drop, "Short read") }
		checksum_update(&c, part)
	}
	return checksum_end(&c), .None
}

// Only the writer that exclusively created this sibling may remove it.
save_sibling :: proc()->string {
    nonce:u64
    crypto.rand_bytes((cast(^[8]byte)&nonce)[:])
    return fmt.aprintf(".save-%016x.writing",nonce)
}
