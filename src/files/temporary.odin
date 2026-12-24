// SPDX-License-Identifier: GPL-2.0-or-later
package files

import engine "../core"

// Whole-file borrows have the FS_ReadFile lifetime. The caller must release
// them before a hunk clear, mark restore, or frame recovery.
Borrow :: struct {
	bytes: []byte,
	owner: ^engine.Engine,
	bank, before, after: int,
}

read_file :: proc(fs: ^System, e: ^engine.Engine, name: string) -> (file: Borrow, found: bool, kind: engine.Kind) {
	f, ok := open(fs, name)
	if !ok { return {}, false, .None }
	defer close(&f)
	data := read(fs, &f) or_return
	defer delete(data)
	storage: []byte
	file.owner = e
	if e.hunk.data == nil {
		engine.acquire(&storage, len(data)+1, &e.errors) or_return
		file.bank = -1
	} else {
		old := e.hunk.ends
		storage = engine.reserve(e, len(data)+1, true) or_return
		file.bank = 1-e.hunk.perm
		file.before = old[file.bank].temp
		file.after = e.hunk.ends[file.bank].temp
	}
	copy(storage, data[:])
	storage[len(data)] = 0
	file.bytes = storage[:len(data)]
	fs.borrows += 1
	return file, true, .None
}

free_file :: proc(fs: ^System, file: ^Borrow) -> engine.Kind {
	e := file.owner
	if e == nil || fs.borrows <= 0 {
		return engine.raise_error(fs.errors, .Drop, "Invalid file release")
	}
	fs.borrows -= 1
	if file.bank < 0 {
		storage := raw_data(file.bytes)[:len(file.bytes)+1]
		engine.release(&storage)
	} else {
		b := &e.hunk.ends[file.bank]
		if b.temp == file.after do b.temp = file.before
		if fs.borrows == 0 do b.temp = b.permanent
	}
	file^ = {}
	return .None
}
