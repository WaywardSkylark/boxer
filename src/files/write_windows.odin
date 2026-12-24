// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:strings"
import w "core:sys/windows"

// Hold a folder without delete sharing, so it cannot be moved or replaced.
// Sharing is only enforced for handles with some data access, and the final
// rename needs write sharing. Inspect the handle itself, never the target of
// a junction.
hold :: proc(path: string) -> (h: w.HANDLE, ok: bool) {
	wide := w.utf8_to_utf16(path, context.allocator)
	defer delete(wide)
	if len(wide) == 0 { return nil, false }
	h = w.CreateFileW(w.wstring(raw_data(wide)), w.FILE_LIST_DIRECTORY,
	                  w.FILE_SHARE_READ | w.FILE_SHARE_WRITE, nil, w.OPEN_EXISTING,
	                  w.FILE_FLAG_OPEN_REPARSE_POINT | w.FILE_FLAG_BACKUP_SEMANTICS, nil)
	if h == w.INVALID_HANDLE_VALUE { return nil, false }
	info: w.BY_HANDLE_FILE_INFORMATION
	if !w.GetFileInformationByHandle(h, &info) ||
	   info.dwFileAttributes & w.FILE_ATTRIBUTE_REPARSE_POINT != 0 ||
	   info.dwFileAttributes & w.FILE_ATTRIBUTE_DIRECTORY == 0 {
		w.CloseHandle(h)
		return nil, false
	}
	return h, true
}

release :: proc(h: w.HANDLE) {
	w.CloseHandle(h)
}

// Every ancestor stays held until the replacement completes.
replace_home :: proc(home, path: string, data: []byte) -> bool {
	h, held := hold(home)
	if !held { return false }
	defer release(h)
	if slash := strings.index_byte(path, '/'); slash >= 0 {
		child := strings.join([]string{home, path[:slash]},"\\")
		defer delete(child)
		_ = os.make_directory(child)
		return replace_home(child, path[slash+1:], data)
	}
	name := strings.join([]string{home, path},"\\")
	defer delete(name)
	dest := w.utf8_to_utf16(name, context.allocator)
	defer delete(dest)
	if len(dest) == 0 { return false }
	attr := w.GetFileAttributesW(w.wstring(raw_data(dest)))
	if attr != w.INVALID_FILE_ATTRIBUTES && attr & w.FILE_ATTRIBUTE_REPARSE_POINT != 0 { return false }
	tmp := strings.concatenate({name, ".writing"})
	defer delete(tmp)
	// An interrupted write leaves this behind.
	_ = os.remove(tmp)
	f, err := os.open(tmp, {.Write, .Create, .Excl})
	if err != nil { return false }
	n, write_err := os.write(f, data)
	closed := os.close(f)
	if write_err != nil || n != len(data) || closed != nil || os.rename(tmp, name) != nil {
		_ = os.remove(tmp)
		return false
	}
	return true
}
