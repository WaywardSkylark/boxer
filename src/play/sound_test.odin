// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:encoding/base64"
import "core:os"
import "core:testing"
import c "../console"
import "../files"
import "../own"
import s "../sound"
import "../sound/vorbis"

@(test)
sound_files :: proc(t:^testing.T) {
    home,err:=os.make_directory_temp("","sound-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(home)
    defer os.remove_all(home)
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    files.init(&p.fs,&p.engine.errors,home)
    defer files.destroy(&p.fs)

    ogg,_:=base64.decode(vorbis.TEST_TONE)
    defer delete(ogg)
    // Four frames of 16-bit mono at 22050 Hz.
    wav:=transmute([]byte)string("RIFF\x2c\x00\x00\x00WAVEfmt \x10\x00\x00\x00\x01\x00\x01\x00\x22\x56\x00\x00\x44\xac\x00\x00\x02\x00\x10\x00data\x08\x00\x00\x00\x01\x02\x03\x04\x05\x06\x07\x08")
    for f in ([]struct { name:string, data:[]byte }{
        {"both.wav",wav},{"both.ogg",ogg},{"only.ogg",ogg},{"wave.wav",wav},
        {"bad.wav",wav[:20]},{"bad.ogg",ogg},{"broken.ogg",ogg[:900]},{"broken.wav",wav},
        {"noise.ogg",wav},{"dot.x.ogg",ogg},{"UP.OGG",ogg},
    }) {
        path:[64]byte
        n:=copy(path[:],"baseq3/sound/")
        n+=copy(path[n:],f.name)
        testing.expect(t,files.try_write_home(&p.fs,string(path[:n]),f.data))
    }
    testing.expect(t,files.add_game(&p.fs,home,"baseq3")==.None)

    // The rate tells the two apart. 0 is not found.
    for want in ([]struct { name:string, rate:int }{
        {"sound/both",22050},{"sound/both.wav",22050},{"sound/both.ogg",8000},{"sound/UP.OGG",8000},
        {"sound/only",8000},{"sound/only.wav",8000},{"sound/wave.ogg",22050},
        {"sound/bad",8000},{"sound/bad.wav",8000},{"sound/broken.ogg",22050},
        {"sound/noise.ogg",0},{"sound/dot.x",8000},{"sound/none",0},{"*pain",0},{"",0},{".ogg",0},
    }) {
        f,ok:=sound_file(p,want.name)
        testing.expectf(t,ok==(want.rate!=0) && f.source.rate==want.rate,"%q has rate %d",want.name,f.source.rate)
        close_sound(&f)
    }

    a:=&p.audio
    s.init(&a.mixer)
    defer release_audio(a)
    id:=register_sound(p,"sound/only.wav")
    testing.expect(t,id==1 && s.frames(effect(a,id))==1102 && register_sound(p,"sound/only.wav")==id)
    testing.expect(t,register_sound(p,"sound/noise.ogg")==0)

    // An intro of 400 frames at 8 kHz, then the loop for as long as it is asked.
    a.mixer.music_gain,a.mixer.music=1,1
    music(p,"sound/only","sound/both.wav")
    testing.expect(t,a.track.playing && a.track.current.rate==8000 && a.track.loop.rate==22050)
    testing.expect(t,s.refill(&a.mixer,&a.track,0) && a.track.current.rate==22050)
    music(p,"sound/only","")
    for i in 0..<4 do testing.expect(t,s.refill(&a.mixer,&a.track,i*s.RING) && a.track.playing)
    music(p,"sound/none","")
    testing.expect(t,!a.track.playing)
}

@(test)
menu_song_plays_outside_maps :: proc(t:^testing.T) {
    home,err:=os.make_directory_temp("","song-*",context.allocator)
    testing.expect(t,err==nil)
    if err!=nil do return
    defer delete(home)
    defer os.remove_all(home)
    p:=new(Program)
    defer free(p)
    con:=&p.shell.console
    c.init(con,&p.engine.errors)
    defer c.destroy(con)
    files.init(&p.fs,&p.engine.errors,home)
    defer files.destroy(&p.fs)
    defer stop_music(&p.audio)
    ogg,_:=base64.decode(vorbis.TEST_TONE)
    defer delete(ogg)
    for name in ([]string{"baseq3/music/first.ogg","baseq3/music/round.ogg","baseq3/music/other.ogg"}) do testing.expect(t,files.try_write_home(&p.fs,name,ogg))
    testing.expect(t,files.add_game(&p.fs,home,"baseq3")==.None)
    a:=&p.audio

    menu_song(p)
    testing.expect(t,!a.song && !a.track.playing) // a game without one
    style:=own.Style{song={"music/first","music/round"}}
    p.game.options.style=&style
    menu_song(p)
    testing.expect(t,a.song && a.track.playing && a.tracks[1].source.rate==8000)
    p.own.walking=true
    menu_song(p)
    testing.expect(t,!a.song && !a.track.playing)
    music(p,"music/other","")
    menu_song(p)
    testing.expect(t,a.track.playing) // a map's own music goes on
    p.own.walking=false
    menu_song(p)
    testing.expect(t,a.track.playing && !a.song) // so does what the console asked for
    stop_music(a)
    menu_song(p)
    testing.expect(t,a.song && a.track.playing)
    stop_music(a)
    style.song.intro,style.song.loop="music/none","music/none"
    menu_song(p)
    testing.expect(t,a.song && !a.track.playing) // missing files are looked for once
}
