// SPDX-License-Identifier: GPL-2.0-or-later
// Derived from be_ai_char.c, be_ai_gen.c and be_ea.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package bots

import "core:strings"
import "core:fmt"

AI :: struct {
    rng: Random,
    dialog: Dialog,
    inputs: [64]Input,
    brushes: [256]Brush,
    command: proc(host: rawptr,client: int,text: string),
    characters: [65]^Character,
    chats: [65]^Chat_State,
    moves: [65]^Move_State,
    goals: [65]^Goal_State,
    fights: [65]^Weights,
    weapons: [32]Weapon,
    items: [dynamic]Item,
    level: [dynamic]Level_Item,
    initial_items, gametype: int,
}

free_ai :: proc(ai: ^AI) {
    for i in 1..=64 {
        release(&ai.chats,i)
        release(&ai.moves,i)
        release(&ai.goals,i)
        release(&ai.fights,i)
    }
    free_dialog(&ai.dialog)
    delete(ai.items)
    delete(ai.level)
    for ch in ai.characters {
        if ch!=nil do free_character(ch)
    }
}

// Private stream equivalent to the reference platform's srand/rand.
// The server may also supply its own sequence to share draws across clients.
Random :: struct {
    state: [31]u32,
    cursor: int,
    initialized: bool,
    draw: proc(host: rawptr) -> u32,
}

seed :: proc(lib: ^Library,value: u32) {
    r := &lib.ai.rng
    r^ = Random{initialized=true}
    r.state[0] = value
    when ODIN_OS!=.Windows {
        if value==0 do r.state[0] = 1
        for i in 1..<31 {
            x := (16807*i64(i32(r.state[i-1])))%2147483647
            if x<0 do x += 2147483647
            r.state[i] = u32(x)
        }
        r.cursor = 3
        for _ in 0..<310 do random_bits(lib)
    }
}

random_bits :: proc(lib: ^Library) -> u32 {
    r := &lib.ai.rng
    if r.draw!=nil do return r.draw(lib.host)
    if !r.initialized do seed(lib,1)
    when ODIN_OS==.Windows {
        r.state[0] = r.state[0]*214013+2531011
        return r.state[0]>>16 & 0x7fff
    } else {
        i := r.cursor
        r.cursor = (i+1)%31
        r.state[i] += r.state[(i+28)%31]
        return r.state[i]>>1
    }
}

random :: proc(lib: ^Library) -> f32 { return f32(random_bits(lib)&32767)/32767 }
crandom :: proc(lib: ^Library) -> f64 { return 2*(f64(random(lib))-0.5) }

genetic_selection :: proc(lib: ^Library,ranks: []f32) -> (int,int,int,bool) {
    if len(ranks)>256 do return 0,0,0,false
    buf: [256]f32
    scores := buf[:len(ranks)]
    copy(scores,ranks)
    count := 0
    for v in scores {
        if v>=0 do count += 1
    }
    if count<3 do return 0,0,0,false
    choose :: proc(lib: ^Library,scores: []f32) -> int {
        sum := f32(0)
        for v in scores {
            if v>=0 do sum += v
        }
        // The multiplication by random() in GeneticSelection is commented out.
        if sum>0 {
            for v,i in scores {
                if v<0 do continue
                sum -= v
                if sum<=0 do return i
            }
        }
        i := int(random(lib)*f32(len(scores)))%len(scores)
        for _ in scores {
            if scores[i]>=0 do return i
            i = (i+1)%len(scores)
        }
        return 0
    }
    a := choose(lib,scores)
    scores[a] = -1
    b := choose(lib,scores)
    scores[b] = -1
    top := f32(0)
    for v in scores do top = max(v,top)
    for &v in scores {
        if v>=0 do v = top-v
    }
    return a,b,choose(lib,scores),true
}

Input :: struct {
    think: f32,
    dir: Vec,
    speed: f32,
    view: Vec,
    actions,weapon: i32,
}
ATTACK :: 1
USE :: 2
RESPAWN :: 8
JUMP :: 16
MOVE_UP :: 32
CROUCH_ACTION :: 128
MOVE_DOWN :: 256
FORWARD :: 512
BACK :: 2048
LEFT :: 4096
RIGHT :: 8192
DELAYED_JUMP :: 32768
TALK :: 65536
GESTURE :: 131072
WALK :: 524288
JUMPED :: 0x10000000

input :: proc(lib: ^Library,client: int) -> ^Input {
    if client<0 || client>=len(lib.ai.inputs) do return nil
    return &lib.ai.inputs[client]
}
reset_input :: proc(bi: ^Input) {
    bi^ = Input{view=bi.view,weapon=bi.weapon,actions=bi.actions&JUMP!=0 ? JUMPED : 0}
}
action :: proc(bi: ^Input,flag: i32) {
    if (flag==JUMP || flag==DELAYED_JUMP) && bi.actions&JUMPED!=0 do bi.actions &= ~flag
    else do bi.actions |= flag
}
move_input :: proc(bi: ^Input,dir: Vec,speed: f32) {
    bi.dir,bi.speed = dir,clamp(speed,-400,400)
}
command :: proc(lib: ^Library,id: int,text: string) {
    if lib.ai.command!=nil && input(lib,id)!=nil do lib.ai.command(lib.host,id,text)
}
say :: proc(lib: ^Library,id: int,text: string,team := false) {
    buf: [1024]byte
    command(lib,id,fmt.bprintf(buf[:],"%s %s",team ? "say_team" : "say",text))
}

string_token :: proc(s: ^Source) -> (string,bool) {
    t,ok := next(s)
    if !ok || t.kind!=.String do return "",fail(s,"expected quoted string")
    return t.text[1:len(t.text)-1],true
}
integer_token :: proc(s: ^Source) -> (int,bool) {
    t,ok := next(s)
    if !ok || t.kind!=.Number || t.subtype&INTEGER==0 || t.integer>u64(max(i32)) do return 0,fail(s,"expected index")
    return int(t.integer),true
}
float_token :: proc(s: ^Source) -> (f32,bool) {
    minus := check(s,"-")
    t,ok := next(s)
    if !ok || t.kind!=.Number do return 0,fail(s,"expected number")
    return minus ? -t.number : t.number,true
}

Trait :: struct { kind: enum { Empty,Float,Int,Text }, number: f32, text: string }
Character :: struct { path: string, skill: f32, traits: [80]Trait }

free_character :: proc(c: ^Character) {
    for v in c.traits do delete(v.text)
    delete(c.path)
    free(c)
}

read_skills :: proc(s: ^Source,levels: ^[6][80]Trait) -> bool {
    for s.cursor<len(s.tokens) {
        if !expect(s,"skill") do return false
        level,ok := integer_token(s)
        if !ok || level>5 || !expect(s,"{") do return false
        for !check(s,"}") {
            id,valid := integer_token(s)
            if !valid || id>=80 || levels[level][id].kind!=.Empty do return false
            trait := &levels[level][id]
            t,got := next(s)
            if !got do return false
            #partial switch t.kind {
            case .String: trait.kind,trait.text = .Text,t.text[1:len(t.text)-1]
            case .Number: trait.kind,trait.number = t.subtype&FLOAT!=0 ? .Float : .Int,t.number
            case: return false
            }
        }
    }
    return true
}

load_character :: proc(lib: ^Library,path: string,skill: f32) -> int {
    desired := clamp(skill,1,5)
    slot := 0
    for c,i in lib.ai.characters {
        if i==0 do continue
        if c==nil {
            if slot==0 do slot = i
        } else if c.path==path && abs(c.skill-desired)<0.01 do return i
    }
    if slot==0 do return 0
    source,defaults: Source
    defer destroy(&source)
    defer destroy(&defaults)
    own,base: [6][80]Trait
    if load(&defaults,lib,"bots/default_c.c") && !read_skills(&defaults,&base) do return 0
    if load(&source,lib,path) {
        if !read_skills(&source,&own) do return 0
    } else if defaults.problem!="" do return 0
    lo,hi := desired<4 ? 1 : 4,desired<4 ? 4 : 5
    if desired==5 do lo = 5
    scale := lo==hi ? f32(0) : (desired-f32(lo))/f32(hi-lo)
    c := new(Character)
    c.path,c.skill = strings.clone(path),desired
    for &v,i in c.traits {
        a,b := own[lo][i],own[hi][i]
        if a.kind==.Empty do a = base[lo][i]
        if b.kind==.Empty do b = base[hi][i]
        v = a
        if a.kind==.Text do v.text = strings.clone(a.text)
        if a.kind==.Float && b.kind==.Float do v.number += (b.number-a.number)*scale
    }
    lib.ai.characters[slot] = c
    return slot
}

characteristic :: proc(lib: ^Library,handle,index: int) -> Trait {
    if handle<=0 || handle>=len(lib.ai.characters) || index<0 || index>=80 do return {}
    ch := lib.ai.characters[handle]
    if ch==nil do return {}
    return ch.traits[index]
}

AFFIRMATIVE :: 0x100000
NEGATIVE :: 0x200000
GETFLAG :: 0x800000
GUARDBASE :: 0x1000000
PATROL :: 0x2000000
FOLLOWME :: 0x8000000

// Independent one-based handle spaces, as in the game imports.
allocate :: proc(pool: ^[65]^$T) -> int {
    for &p,i in pool {
        if i!=0 && p==nil {
            p = new(T)
            return i
        }
    }
    return 0
}
lookup :: proc(pool: ^[65]^$T,id: int) -> ^T {
    if id<=0 || id>=len(pool) do return nil
    return pool[id]
}
release :: proc(pool: ^[65]^$T,id: int) {
    p := lookup(pool,id)
    if p==nil do return
    when T==Chat_State do free_chat(p)
    else when T==Weights do free_weights(p)
    else when T==Goal_State do free_weights(&p.weights)
    else when T==Character {
        free_character(p)
        pool[id] = nil
        return
    }
    free(p)
    pool[id] = nil
}
