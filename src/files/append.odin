// SPDX-License-Identifier: GPL-2.0-or-later
package files

import "core:sync"
import "core:thread"

// One producer on the game thread. The writer swaps buffers before doing
// I/O so a slow disk cannot hold the game thread's lock. Bound the number
// of workers even if a module opens every available handle for append.
@(private)
stream_count:i32
Append_Stream :: struct {
    file:Append_File,
    worker:^thread.Thread,
    mutex:sync.Mutex,
    ready:sync.Cond,
    blocks:[2][256*1024]byte,
    active,used:int,
    flush,failed,closing:bool,
}

open_append :: proc(fs:^System,path:string,truncate:=false,exclusive:=false)->^Append_Stream {
    if truncate && exclusive || fs.home=="" || !mutable(path) do return nil
    if sync.atomic_add(&stream_count,1)>=8 {
        sync.atomic_sub(&stream_count,1)
        return nil
    }
    opened:=false
    defer if !opened do sync.atomic_sub(&stream_count,1)
    if truncate && !replace_home(fs.home,path,nil) do return nil
    f,ok:=append_file(fs.home,path,exclusive)
    if !ok do return nil
    a:=new(Append_Stream)
    a.file=f
    a.worker=thread.create(drain)
    if a.worker==nil {
        close_writer(f)
        free(a)
        return nil
    }
    opened=true
    a.worker.data=a
    thread.start(a.worker)
    return a
}

append_bytes :: proc(a:^Append_Stream,data:[]byte,flush:=false)->bool {
    if a==nil do return false
    sync.mutex_lock(&a.mutex)
    defer sync.mutex_unlock(&a.mutex)
    if a.failed || a.closing do return false
    buf:=a.blocks[a.active][a.used:]
    if len(data)>len(buf) {
        a.failed=true
        return false
    }
    a.used+=copy(buf,data)
    a.flush=flush
    sync.cond_signal(&a.ready)
    // The sole producer waits only for FS_APPEND_SYNC. A prior async
    // write can still be in progress, so buffer ownership is not enough.
    for a.flush && !a.failed do sync.cond_wait(&a.ready,&a.mutex)
    return !a.failed
}

@(private)
drain :: proc(t:^thread.Thread) {
    a:=cast(^Append_Stream)t.data
    for {
        sync.mutex_lock(&a.mutex)
        for a.used==0 && !a.flush && !a.closing do sync.cond_wait(&a.ready,&a.mutex)
        if a.used==0 && !a.flush { sync.mutex_unlock(&a.mutex); return }
        data,flush:=a.blocks[a.active][:a.used],a.flush
        a.active,a.used=1-a.active,0
        sync.mutex_unlock(&a.mutex)
        ok:=write_block(a.file,data,flush)
        if flush || !ok {
            sync.mutex_lock(&a.mutex)
            if !ok do a.failed=true
            a.flush=false
            sync.cond_signal(&a.ready)
            sync.mutex_unlock(&a.mutex)
            if !ok do return
        }
    }
}

// Close is the synchronization point for map changes and recording stops.
close_append :: proc(a:^Append_Stream)->bool {
    if a==nil do return false
    sync.mutex_lock(&a.mutex)
    a.closing=true
    sync.cond_signal(&a.ready)
    sync.mutex_unlock(&a.mutex)
    thread.join(a.worker)
    thread.destroy(a.worker)
    ok:=close_writer(a.file) && !a.failed
    sync.atomic_sub(&stream_count,1)
    free(a)
    return ok
}
