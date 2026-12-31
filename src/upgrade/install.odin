// SPDX-License-Identifier: GPL-2.0-or-later
// An attached game can try a local update before bringing up its renderer.
// Only a verified child that presented a frame may replace the original.
package upgrade

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:strconv"
import "core:time"
import u "../lib/updates"

PARENT :: "PAKDIN_PARENT"
PATCH :: "PAKDIN_PATCH"
BUSY :: "Another copy is installing an update. This copy will continue without updating."
UNTRUSTED :: "This update is damaged or not from the makers of this game. Please download it again."
FAILED :: "The updated game did not start. This version will keep running."
BLOCKED :: "The game could not finish installing. It will try again on the next start."
Session :: struct {
    game,next,patch:string,
    pid:int,
    ready,installed:bool,
    version:string,
    title,destination:string, // borrowed during progress callbacks only
    stamp:u.Digest,
}
destroy :: proc(s:^Session) {
    delete(s.game)
    delete(s.next)
    delete(s.patch)
    delete(s.version)
    s^={}
}

regular :: proc(path:string)->bool {
    info,e:=os.lstat(path,context.temp_allocator)
    return e==nil && info.type==.Regular
}

fingerprint :: proc(path:string)->(d:u.Digest,ok:bool) {
    if !regular(path) do return
    f,e:=os.open(path)
    if e!=nil do return
    defer os.close(f)
    return u.digest(f)
}

mark :: proc(path:string,tag:string,d:u.Digest)->bool {
    digest:=d
    f,e:=os.open(path,{.Create,.Excl,.Write},{.Read_User,.Write_User})
    if e!=nil do return false
    ok:=u.write(f,transmute([]byte)tag) && u.write(f,digest[:]) && os.sync(f)==nil
    if os.close(f)!=nil || !ok { os.remove(path);return false }
    return true
}

marked :: proc(path,tag:string,d:u.Digest)->bool {
    digest:=d
    if !regular(path) do return false
    f,e:=os.open(path)
    if e!=nil do return false
    defer os.close(f)
    b:[96]byte
    n,err:=os.read(f,b[:])
    return err==nil && n==len(tag)+32 && string(b[:len(tag)])==tag && string(b[len(tag):n])==string(digest[:])
}

// The child derives its only permissible destination from its own executable.
// The update supplies no path. Environment variables are consumed before play.
child :: proc(s:^Session,path:string)->bool {
    a:=context.temp_allocator
    parent:=os.get_env(PARENT,a)
    patch:=os.get_env(PATCH,a)
    if parent=="" do return false
    os.unset_env(PARENT)
    os.unset_env(PATCH)
    pid,ok:=strconv.parse_int(parent)
    if !ok || pid<=0 || pid!=os.get_ppid() || !strings.has_suffix(path,SUFFIX) ||
       filepath.dir(patch)!=filepath.dir(path) || !strings.has_suffix(patch,".update") { return false }
    d,valid:=fingerprint(patch)
    if !valid || !marked(fmt.tprintf("%s.state",path),"Preparing",d) do return false
    s.pid=pid
    s.game=strings.clone(strings.trim_suffix(path,SUFFIX))
    s.next=strings.clone(path)
    s.patch=strings.clone(patch)
    s.stamp=d
    return true
}

ready_path :: proc(next:string)->string { return fmt.tprintf("%s.ready",next) }

// Called once at first presentation, then once more at exit if a scanner
// temporarily blocked the rename. Never wait for the parent before signalling.
presented :: proc(s:^Session,exiting:=false)->string {
    if s.pid==0 || s.installed do return ""
    if !s.ready {
        if exiting do return ""
        if !mark(ready_path(s.next),"Ready",s.stamp) do return ""
        s.ready=true
    }
    if !parent_gone(s.pid) do return BLOCKED
    for _ in 0..<(1 if exiting else 30) {
        if replace(s.next,s.game) {
            s.installed=true
            d,ok:=fingerprint(s.patch)
            if ok && d==s.stamp do os.remove(s.patch)
            os.remove(fmt.tprintf("%s.state",s.next))
            return ""
        }
        time.sleep(100*time.Millisecond)
    }
    return BLOCKED
}

TIMEOUT :: #config(UPDATE_TIMEOUT_MS,90000)
launch :: proc(next,patch:string,d:u.Digest,args:[]string)->bool {
    signal:=ready_path(next)
    if os.exists(signal) do return false
    defer if marked(signal,"Ready",d) do os.remove(signal)
    cmd:=make([]string,len(args)+1)
    defer delete(cmd)
    cmd[0]=next
    copy(cmd[1:],args)
    if os.set_env(PARENT,fmt.tprintf("%d",os.get_pid()))!=nil do return false
    defer os.unset_env(PARENT)
    if os.set_env(PATCH,patch)!=nil do return false
    defer os.unset_env(PATCH)
    p,e:=os.process_start({command=cmd})
    if e!=nil do return false
    start:=time.tick_now()
    for time.tick_since(start)<TIMEOUT*time.Millisecond {
        _,err:=os.process_wait(p,0)
        if err!=.Timeout do return false
        if marked(signal,"Ready",d) {
            return true
        }
        time.sleep(25*time.Millisecond)
    }
    _=os.process_kill(p)
    _,_=os.process_wait(p)
    return false
}

// Only remove files reserved by this transaction. Unrelated collisions are
// refused, including links left at any of the output names.
tagged :: proc(path,tag:string)->bool {
    if !regular(path) do return false
    f,e:=os.open(path)
    if e!=nil do return false
    defer os.close(f)
    n,err:=os.file_size(f)
    b:[32]byte
    return err==nil && int(n)==len(tag)+32 && u.read(f,0,b[:len(tag)]) && string(b[:len(tag)])==tag
}

prepare :: proc(game:^u.Game,p:^u.Patch,next:string,d:u.Digest,progress:u.Progress,user:rawptr)->string {
    state:=fmt.tprintf("%s.state",next)
    if tagged(state,"Preparing") {
        if regular(next) {
            if marked(state,"Preparing",d) && u.verify(next,p) do return ""
            if os.remove(next)!=nil do return BUSY
        }
        if os.remove(state)!=nil do return BUSY
    }
    if os.exists(next) || !mark(state,"Preparing",d) do return u.message(.Write)
    if r:=u.apply(game,p,next,progress,user); r!=.OK {
        os.remove(state)
        return u.message(r)
    }
    return ""
}

// Returns true only in the old process after its child has presented a frame.
check :: proc(s:^Session,path:string,args:[]string,progress:u.Progress=nil,user:rawptr=nil)->(exit:bool,note:string) {
    when KEY=="" {
        return
    } else {
        validate()
    }
    if child(s,path) || strings.has_suffix(path,SUFFIX) do return
    dir:=filepath.dir(path)
    items,e:=os.read_all_directory_by_path(dir,context.allocator)
    if e!=nil do return
    defer os.file_info_slice_delete(items,context.allocator)
    next:=fmt.tprintf("%s%s",path,SUFFIX)
    state:=fmt.tprintf("%s.state",next)
    signal:=ready_path(next)
    failed:=fmt.tprintf("%s.failed",next)
    candidate:=""
    g:u.Game
    defer if g.file!=nil do u.close_game(&g)
    p:u.Patch
    defer if p.file!=nil do u.close_patch(&p)
    for item in items {
        if item.type!=.Regular || !strings.has_suffix(item.name,".update") do continue
        if g.file==nil && !u.open_game(&g,path) do return false,u.message(.Invalid)
        full,_:=filepath.join({dir,item.name},context.temp_allocator)
        found:u.Patch
        match:=u.select_patch(&found,full,g.name)
        if match==.Different do continue
        if candidate!="" {
            if match==.OK do u.close_patch(&found)
            return false,"There is more than one update. Please leave just one beside the game."
        }
        candidate=full
        p=found
    }
    if candidate=="" && !os.exists(state) && !os.exists(signal) && !os.exists(failed) do return
    l:=lock(path)
    if l==nil do return false,BUSY
    defer unlock(l)
    // A crash can leave a receipt after the child has already renamed itself.
    // Do not remove an ordinary stale update without proof of that exact swap.
    receipt:=!os.exists(next) && tagged(state,"Preparing")
    if candidate=="" {
        if receipt do os.remove(state)
        if tagged(signal,"Ready") do os.remove(signal)
        if tagged(failed,"Failed") do os.remove(failed)
        return
    }
    if p.file==nil do return false,UNTRUSTED
    r:=u.compatible(&g,&p)
    if r==.Current {
        if receipt {
            sum,read_ok:=u.digest(p.file)
            if read_ok && marked(state,"Preparing",sum) && u.authenticate(&p,KEY) && u.verify(path,&p) {
                u.close_patch(&p)
                os.remove(candidate)
            }
            os.remove(state)
        }
        return
    }
    if r!=.OK do return false,u.message(r)
    // Only a previous failure needs a full fingerprint before showing the bar.
    d:u.Digest
    retry:=tagged(failed,"Failed")
    if retry {
        ok:bool
        d,ok=u.digest(p.file)
        if !ok do return false,UNTRUSTED
        if marked(failed,"Failed",d) do return
    }
    s.title,s.destination=g.name,p.version
    defer { s.title="";s.destination="" }
    if progress!=nil && !progress(1,1,user) do return false,u.message(.Write)
    if !u.authenticate(&p,KEY) do return false,UNTRUSTED
    if !retry {
        ok:bool
        d,ok=u.digest(p.file)
        if !ok do return false,UNTRUSTED
    }
    if tagged(signal,"Ready") do os.remove(signal)
    if retry do os.remove(failed)
    if os.exists(failed) do return false,u.message(.Write)
    if progress!=nil && !progress(0,p.total,user) do return false,u.message(.Write)
    if reason:=prepare(&g,&p,next,d,progress,user); reason!="" do return false,reason
    if progress!=nil && !progress(0,0,user) do return false,u.message(.Write)
    if launch(next,candidate,d,args) do return true,""
    mark(failed,"Failed",d)
    os.remove(next)
    os.remove(fmt.tprintf("%s.state",next))
    return false,FAILED
}
