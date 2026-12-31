// SPDX-License-Identifier: GPL-2.0-or-later
package upgrade

import "core:os"
import "core:sys/linux"
import "core:time"
import "core:path/filepath"

Lock :: ^os.File
lock :: proc(path:string)->Lock {
    f,e:=os.open(path)
    if e!=nil do return nil
    if linux.flock(linux.Fd(os.fd(f)),{.EX,.NB})!=nil { os.close(f); return nil }
    return f
}
unlock :: proc(l:Lock) { os.close(l) }

parent_gone :: proc(pid:int)->bool {
    for _ in 0..<200 {
        if os.get_ppid()!=pid do return true
        time.sleep(10*time.Millisecond)
    }
    return false
}

replace :: proc(from,to:string)->bool {
    if os.rename(from,to)!=nil do return false
    dir,e:=os.open(filepath.dir(to))
    if e==nil { os.sync(dir); os.close(dir) }
    return true
}
SUFFIX :: ".installing"
