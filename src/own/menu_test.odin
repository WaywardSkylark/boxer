// SPDX-License-Identifier: GPL-2.0-or-later
package own

import "core:testing"
import "../core"
import c "../console"
import sh "../shell"

@(test)
menu_paths :: proc(t:^testing.T) {
    errors:core.Errors
    con:=new(c.Console)
    defer free(con)
    c.init(con,&errors)
    defer c.destroy(con)
    s:Session
    defer clear(&s)
    c.get(con,"sensitivity","5",c.ARCHIVE)
    testing.expect(t,!pointer(&s,400,16))
    key(&s,con,sh.key_number("MOUSE1"))
    testing.expect(t,s.page==.Main)
    key(&s,con,sh.key_number("PAD0_DPAD_DOWN"))
    key(&s,con,sh.key_number("PAD0_A"))
    key(&s,con,sh.key_number("LEFTARROW"))
    testing.expect(t,s.page==.Settings && c.find(con,"sensitivity").number==4.5)
    key(&s,con,27)
    key(&s,con,sh.key_number("UPARROW"))
    key(&s,con,13)
    testing.expect(t,s.page==.Maps && count(&s)==1)
    for _ in 0..<12 do append(&s.maps,Map{})
    select_row(&s,11)
    testing.expect(t,s.first==5)
    key(&s,con,sh.key_number("PAD0_B"))
    testing.expect(t,s.page==.Main && s.selected==0)
}
