// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package vorbis

import "core:testing"
import "core:os"
import s ".."

@(test)
stream_and_rewind :: proc(t:^testing.T) {
    bad:=[4]byte{79,103,103,83}
    _,valid:=open(bad[:])
    testing.expect(t,!valid)
    path,ok:=os.lookup_env("TEST_VORBIS",context.allocator)
    defer delete(path)
    if !ok do return
    data,err:=os.read_entire_file(path,context.allocator)
    if err!=nil { testing.expect(t,false); return }
    defer delete(data)
    source,found:=open(data)
    if !found { testing.expect(t,false); return }
    defer close(&source)
    m:s.Mixer
    s.init(&m)
    defer s.stop_all(&m)
    track:s.Track
    s.start_track(&track,source)
    testing.expect(t,s.refill(&m,&track,0) && m.streams[0].end==s.RING)
}
