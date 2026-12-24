// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package output

import sdl "vendor:sdl3"
import "core:testing"
import "core:os"
import s ".."

@(test)
device :: proc(t:^testing.T) {
    driver,ok:=os.lookup_env("SDL_AUDIODRIVER",context.allocator)
    defer delete(driver)
    if !ok || driver!="dummy" do return
    if !sdl.InitSubSystem(sdl.INIT_AUDIO) { testing.expect(t,false); return }
    defer sdl.QuitSubSystem(sdl.INIT_AUDIO)
    o:Output
    defer close(&o)
    m:s.Mixer
    s.init(&m)
    defer s.stop_all(&m)
    pos:=0
    if !pump(&o,&m,&pos,true) { testing.expect(t,false); return }
    testing.expect(t,pos>0 && o.started)
    sdl.ClearAudioStream(o.stream)
    testing.expect(t,pump(&o,&m,&pos,true) && o.underruns==1)
    testing.expect(t,pump(&o,&m,&pos,false) && o.muted)
    lost(&o,sdl.GetAudioStreamDevice(o.stream))
    testing.expect(t,o.stream==nil)
    testing.expect(t,pump(&o,&m,&pos,true) && !o.muted)
}
