// SPDX-License-Identifier: GPL-2.0-or-later
package main

import b "../../src/bots"
import "core:fmt"
import "core:strings"

test_ai :: proc(lib: ^b.Library,names: []string) {
    steer_records(lib)
    assert(b.load_weapons(lib))
    assert(b.load_items(lib))
    assert(b.load_dialog(lib))
    lib.nav.time = 10
    chat: b.Chat_State
    defer b.free_chat(&chat)
    copy(chat.name[:],"test")
    b.seed(lib,42)
    messages := []string{"hello test","help","test is strange","good game","bye","who are you","yes","no"}
    for msg in messages {
        out: [256]byte
        ok := b.reply_chat(lib,&chat,msg,1,1,{"a","b","c","d","e","f","g","h"})
        fmt.printf("reply %d %s\n",int(ok),b.take_chat(&chat,out[:]))
    }
    fmt.printf("draw %d\n",b.random_bits(lib))
    for name in names {
        if !strings.has_prefix(name,"bots/") do continue
        if strings.has_suffix(name,"_t.c") {
            cs: b.Chat_State
            defer b.free_chat(&cs)
            s: b.Source
            defer b.destroy(&s)
            if !b.load(&s,lib,name) || len(s.tokens)<2 || !b.load_chat(lib,&cs,name,b.inside(s.tokens[1])) { fmt.printf("rejected %s\n",name); continue }
            b.seed(lib,123)
            keys := []string{"game_enter","kill_insult","death_insult","random_misc","game_exit"}
            for key in keys {
                fmt.printf("chat %s %s %d\n",name,key,b.group_named(&cs.book,key).count)
                for j in 0..<4 {
                    text: [256]byte
                    b.initial_chat(lib,&cs,key,j%2,{"a","b","c","d","e","f","g","h"})
                    fmt.printf("%s\n",b.take_chat(&cs,text[:]))
                }
            }
            fmt.printf("draw %d\n",b.random_bits(lib))
        }
        if strings.has_suffix(name,"_c.c") {
            for j in 1..=5 {
                id := b.load_character(lib,name,f32(j))
                assert(id!=0)
                fmt.printf("char %s %d\n",name,j)
                for v,k in lib.ai.characters[id].traits {
                    switch v.kind {
                    case .Empty:
                    case .Float: fmt.printf("%d f %d\n",k,transmute(u32)v.number)
                    case .Int: fmt.printf("%d i %d\n",k,int(v.number))
                    case .Text: fmt.printf("%d s %s\n",k,v.text)
                    }
                }
            }
            for &c in lib.ai.characters {
                if c!=nil do b.free_character(c)
                c = nil
            }
        }
        weapon := strings.has_suffix(name,"_w.c")
        if !weapon && !strings.has_suffix(name,"_i.c") || name=="bots/cadaver_i.c" do continue
        w: b.Weights
        defer b.free_weights(&w)
        if !b.load_weights(lib,&w,name) do panic(name)
        fmt.printf("weights %s\n",name)
        b.seed(lib,123)
        for j in 0..<8 {
            inv: b.Inventory
            if j!=0 {
                for &x,k in inv do x = i32((k*31+j*17)%150)
            }
            for key,i in w.order {
                value := b.weight(lib,&w,&inv,w.indices[i])
                sampled := b.weight(lib,&w,&inv,w.indices[i],true)
                fmt.printf("%s %d %d\n",key,transmute(u32)value,transmute(u32)sampled)
            }
            if weapon do fmt.printf("weapon %d\n",b.choose_weapon(lib,&w,&inv))
        }
    }
}

steer_records :: proc(lib: ^b.Library) {
    nodes := [2]b.Node{{},{0,{-1,-1}}}
    planes := [1]b.Plane{{{1,0,0},0,0}}
    settings := [2]b.Settings{{},{presence=b.NORMAL|b.CROUCH,num_reach=1}}
    lib.nav.nodes,lib.nav.planes,lib.nav.settings = nodes[:],planes[:],settings[:]
    defer lib.nav = {}
    bi := b.input(lib,0)
    b.seed(lib,123)
    modes := []i32{2,3,4,6,8,9,10,18}
    for i in 0..<64 {
        ms := b.Move_State{}
        if i%2!=0 do ms.flags = 512
        for mode in modes {
            b.reset_input(bi)
            r := b.Reach{start={f32(i*2),3,4},end={8,12,30},area=1,travel=mode}
            res: b.Move_Result
            b.travel(lib,&ms,r,bi,&res,false)
            fmt.printf("move %d %d %d %d %d %d %d %d\n",i,mode,res.flags,bi.actions,
                transmute(u32)bi.speed,transmute(u32)res.dir.x,transmute(u32)res.dir.y,transmute(u32)res.dir.z)
        }
    }
}
