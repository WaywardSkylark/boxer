// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:os"
import "core:strings"
import w "core:sys/windows"

// Hold every ancestor without delete sharing until the replacement completes.
// Inspect the directory handle itself, never the target of a junction.
replace_home :: proc(home, path: string, data: []byte) -> bool {
	wide := w.utf8_to_utf16(home, context.allocator)
	defer delete(wide)
	if len(wide) == 0 { return false }
	h := w.CreateFileW(w.wstring(raw_data(wide)), 0, w.FILE_SHARE_READ, nil, w.OPEN_EXISTING,
	                   w.FILE_FLAG_OPEN_REPARSE_POINT | w.FILE_FLAG_BACKUP_SEMANTICS, nil)
	if h == w.INVALID_HANDLE_VALUE { return false }
	defer w.CloseHandle(h)
	info: w.BY_HANDLE_FILE_INFORMATION
	if !w.GetFileInformationByHandle(h, &info) ||
	   info.dwFileAttributes & w.FILE_ATTRIBUTE_REPARSE_POINT != 0 ||
	   info.dwFileAttributes & w.FILE_ATTRIBUTE_DIRECTORY == 0 { return false }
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
