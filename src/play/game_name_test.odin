// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:strings"
import "core:testing"

@(test)
game_profile :: proc(t:^testing.T) {
    game:=Game{name="Example"}
    original:=home_directory(nil)
    defer delete(original)
    other:=home_directory(nil,game)
    defer delete(other)
    testing.expect(t,strings.has_suffix(original,"/boxer"))
    testing.expect(t,strings.has_suffix(other,"/example"))
    explicit:=home_directory({"+set","fs_homepath","My Profile"},game)
    defer delete(explicit)
    testing.expect_value(t,explicit,"My Profile")
}
