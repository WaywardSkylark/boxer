// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:strings"
import "core:os"
import "core:unicode/utf8"
import engine "../core"

safe_path :: proc(path: string) -> bool {
	if len(path) == 0 || path[0] == '/' || strings.contains(path, "//") || len(path) >= 256 || path[len(path)-1] == '/' ||
	   strings.contains(path, "..") || strings.contains_any(path, "\\:\"<>|?*") { return false }
	for i in 0..<len(path) {
		if path[i] < 32 { return false }
	}
	rest := path
	for part in strings.split_iterator(&rest, "/") {
		if len(part) == 0 || suffix(part, ".") || suffix(part, " ") { return false }
		stem := part
		if dot := strings.index_byte(part, '.'); dot >= 0 do stem = part[:dot]
		stem = strings.trim_right(stem, " ")
		for reserved in ([]string{"con","nul","prn","aux","conin$","conout$"}) {
			if same(stem, reserved) { return false }
		}
		if len(stem) >= 4 && (same(stem[:3],"com") || same(stem[:3],"lpt")) {
			for digit in ([]string{"0","1","2","3","4","5","6","7","8","9","¹","²","³"}) {
				if stem[3:] == digit { return false }
			}
		}
	}
	return true
}

// Writes have no caller-supplied root. Forbid executable and archive targets
// across platforms even when the host would not load them itself.
mutable :: proc(path: string) -> bool {
	if !safe_path(path) || !utf8.valid_string(path) { return false }
	for ext in ([]string{".dll",".dylib",".so",".pk3",".qvm",".exe"}) {
		if suffix(path, ext) { return false }
	}
	for i := len(path)-1; i >= 0; i -= 1 {
		if path[i] == '.' && suffix(path[:i],".so") { return false }
		if path[i] != '.' && (path[i] < '0' || path[i] > '9') { break }
	}
	return true
}

// The first line of a config file that a game module wrote.
MODULE_MARK :: "// written by a game module\n"

// Whether a script is not the player's own: from a package, or written by a
// game module.
foreign_script :: proc(fs: ^System, name, text: string) -> bool {
	return strings.has_prefix(text,MODULE_MARK) || suffix(which(fs,name),".pk3")
}

// What a module's append to a config file starts from.
marked_script :: proc(fs: ^System, path: string) -> (data: [dynamic]byte, ok: bool) {
	full := strings.join([]string{fs.home,path},"/")
	defer delete(full)
	old: []byte
	defer delete(old)
	if os.exists(full) {
		if !disk_path(full,len(fs.home),.Regular) do return
		err: os.Error
		old,err = os.read_entire_file(full,context.allocator)
		if err != nil do return
	}
	if !strings.has_prefix(string(old),MODULE_MARK) do append(&data,MODULE_MARK)
	append(&data,..old)
	return data,true
}

write_home :: proc(fs: ^System, path: string, data: []byte) -> engine.Kind {
	if fs.home == "" || !mutable(path) {
		return engine.raise_error(fs.errors, .Drop, "Refused home file path")
	}
	if !replace_home(fs.home, path, data) {
		return engine.raise_error(fs.errors, .Drop, "Cannot safely write home file")
	}
	return .None
}

// Refuse loose reads through symlinks and devices. The trusted mount prefix
// is supplied by the engine. Writes use independent handle-based checks.
disk_path :: proc(full: string, prefix: int, want: os.File_Type) -> bool {
	for i := prefix+1; i <= len(full); i += 1 {
		if i < len(full) && full[i] != '/' { continue }
		info, err := os.lstat(full[:i], context.allocator)
		if err != nil { return false }
		defer os.file_info_delete(info, context.allocator)
		if info.type != (i == len(full) ? want : os.File_Type.Directory) { return false }
	}
	return true
}

// Optional output such as screenshots must not disconnect the player.
try_write_home :: proc(fs:^System,path:string,data:[]byte)->bool {
	return fs.home!="" && mutable(path) && replace_home(fs.home,path,data)
}

// Remove a regular file under the profile only. Never follow a link,
// remove a directory, or fall back to a file in the installation.
remove_home :: proc(fs:^System,path:string)->bool {
    return fs.home!="" && mutable(path) && remove_regular(fs.home,path)
}
