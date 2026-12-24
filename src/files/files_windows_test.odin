// SPDX-License-Identifier: GPL-2.0-or-later
#+build windows
package files

import "core:os"
import "core:strings"
import "core:testing"

// A folder held by a write cannot be moved away underneath it.
@(test)
held_folder :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("", "held-*", context.allocator)
	testing.expect(t, err == nil)
	if err != nil { return }
	defer delete(root)
	defer os.remove_all(root)
	dir := strings.concatenate({root, "\\a"})
	other := strings.concatenate({root, "\\b"})
	defer delete(dir)
	defer delete(other)
	testing.expect(t, os.make_directory(dir) == nil)
	h, ok := hold(dir)
	testing.expect(t, ok && os.rename(dir, other) != nil)
	if ok do release(h)
	testing.expect(t, os.rename(dir, other) == nil)
	_, ok = hold(dir)
	testing.expect(t, !ok)
}
