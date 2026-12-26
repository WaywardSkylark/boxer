// SPDX-License-Identifier: GPL-2.0-or-later
// Portions adapted from Quake III Arena. Copyright (C) 1999-2005 Id Software, Inc.
package shell

import "core:math"
import "core:time"
import c "../console"
import "../client"
import "../core"
import "../files"
import sv "../server"
import "../vm"

string_at :: sv.guest_string
ptr :: sv.pointer
put :: sv.put_text

// Normalize UI imports whose ABI is identical to a cgame import.
// UI-only operations are handled separately to avoid number collisions.
ui_common :: proc(op:i32) -> i32 {
    switch op {
    case 0,1: return 1-op
    case 2,100..=108: return op
    case 3: return 5
    case 5: return 6
    case 10,11: return op-3
    case 13..=16: return op-3
    case 36: return 60
    case 40,41: return op+21
    case 43: return 49
    case 50,51: return op-47
    case 52: return 58
    case 57..=61: return op+7
    case 64: return 70
    case 86: return 89
    }
    return -1
}

dispatch :: proc(h:^Modules,m:^vm.Module,a:[16]i32) -> (result:i32,err:core.Kind) {
    s:=h.shell
    con:=&s.console
    untrusted:=con.untrusted
    defer con.untrusted=untrusted
    con.untrusted=true
    ui:=m==&h.ui.image
    mod:=ui ? &h.ui : &h.cg
    op,x,y,z:=a[0],a[1],a[2],a[3]
    if is_media(ui,op) do return media_call(h,m,ui,a)
    if ui {
        if op==36 do x=i32(engine_key(h,int(x)))
        op=ui_common(op)
        if op<0 do return ui_service(h,m,a)
    }
    switch op {
    case 0,1:
        msg:=string_at(m,x) or_return
        if op==1 do return 0,fault(h,msg)
        c.say(con,"%s",msg)
    case 2:
        if h.replay_clock do return s.realtime,.None
        return i32(time.tick_since(h.started_at)/time.Millisecond),.None
    case 3:
        dst:=ptr(m,x,c.VM_Var,true) or_return
        name:=string_at(m,y) or_return
        initial:=string_at(m,z) or_return
        return 0,c.vm_register(con,dst,name,initial,u32(a[4]))
    case 4:
        dst:=ptr(m,x,c.VM_Var) or_return
        return 0,c.vm_update(con,dst)
    case 5,6:
        name:=string_at(m,x) or_return
        if op==5 {
            val:=string_at(m,y) or_return
            if ui && c.same(name,"cl_allowDownload") do return 0,allow_download(con,f32(c.integer(val)))
            c.set(con,name,val,.Restricted) or_return
        } else {
            v:=c.find(con,name)
            return 0,put(m,y,z,v!=nil ? v.value : "")
        }
    case 7: return i32(len(h.args)),.None
    case 8: return 0,put(m,y,z,arg(h,x))
    case 9:
        args:=args_text(h)
        defer delete(args)
        return 0,put(m,x,y,args)
    case 10..=13,89:
        file_args:=a
        file_args[0]=op==89 ? 45 : op
        return sv.vm_files(h.fs,c.find(con,"fs_game").value,mod.handles[:],m,file_args)
    case 14,15,16,72:
        cmd:=string_at(m,x) or_return
        switch op {
        case 14: c.add(con,cmd)
        case 15: c.register(con,cmd,nil)
        case 16:
            if s.connection!=nil && !client.queue(s.connection,cmd) do return 0,fault(h,"Client command overflow")
        case 72: return 0,c.remove_command(con,cmd,true)
        }
    case 18..=26,82..=84,86: return collision_call(h,m,a)
    case 49:
        cfg:=ptr(m,x,GL_Config) or_return
        cfg^=h.media.config
    case 50..=56: return snapshot_call(h,m,a)
    case 58:
        bank:=&h.runtime.engine.hunk
        return i32(len(bank.data)-bank.ends[0].temp-bank.ends[1].temp),.None
    case 60: return i32(x>=0 && x<KEY_COUNT && s.down[x]),.None
    case 61: return i32(s.catcher),.None
    case 62: set_catcher(s,int(x)|(s.catcher&1))
    case 63:
        binding:=string_at(m,x) or_return
        return i32(binding_key(s,binding)),.None
    case 64..=68: return parser_call(h,mod,m,op,a)
    case 70,71,100..=102:
        b:=a
        b[0]=op<100 ? op-29 : op
        if op>=100 && z!=0 && (x==0 || (op!=100 && y==0)) do return 0,fault(h,"Null memory argument")
        return sv.vm_builtin(m,b)
    case 103..=108:
        b:=a
        if op>=107 do b[0]+=3
        return sv.math_service(m,b)
    case 111: return transmute(i32)math.acos(clamp(transmute(f32)x,-1,1)),.None
    case 90..=92: return 0,.None
    case: return 0,fault(h,"Bad cgame system trap")
    }
    return 0,.None
}

// The one protected setting in the stock menus, Automatic Downloading. Saved
// like the player's own choice.
allow_download :: proc(con:^c.Console,x:f32) -> core.Kind {
    untrusted:=con.untrusted
    defer con.untrusted=untrusted
    con.untrusted=false
    return c.set_number(con,"cl_allowDownload",x)
}

ui_service :: proc(h:^Modules,m:^vm.Module,a:[16]i32) -> (result:i32,err:core.Kind) {
    s:=h.shell
    con:=&s.console
    op,x,y,z:=a[0],a[1],a[2],a[3]
    switch op {
    case 4,6,7,8:
        name:=string_at(m,x) or_return
        v:=c.find(con,name)
        // Start Server writes the dedicated selector even for a local
        // skirmish. This process selects its operating mode at startup.
        if op==6 && c.same(name,"dedicated") do return 0,.None
        // Stock Graphics maps negative modes to 3 and writes every field
        // on Accept. Its list ends in a null label (drawn blank). Keep that
        // index UI-only so a real selection of mode 3 still means 640x480.
        if h.ui.stock_modes && (op==4 || op==6) && c.same(name,"r_mode") {
            blank :: f32(12)
            if op==4 && v!=nil && (v.number== -2 || v.number== -1) do return transmute(i32)blank,.None
            if op==6 && transmute(f32)y==blank do return 0,.None
        }
        switch op {
        case 4: return v!=nil ? transmute(i32)v.number : 0,.None
        case 6:
            if c.same(name,"cl_allowDownload") do return 0,allow_download(con,transmute(f32)y)
            return 0,c.set_number(con,name,transmute(f32)y,true)
        case 7:
            if v!=nil do c.change(con,v,v.initial,false)
        case 8:
            initial:=string_at(m,y) or_return
            return 0,c.vm_register(con,nil,name,initial,u32(z))
        }
    case 9:
        text:=c.info(con,u32(x))
        defer delete(text)
        return 0,put(m,y,z,text)
    case 12:
        cmd:=string_at(m,y) or_return
        switch x {
        case 0:
            if cmd=="quit" || (len(cmd)>=11 && (cmd[:11]=="snd_restart" || cmd[:11]=="vid_restart")) {
                c.insert(con,cmd)
            } else {
                return 0,c.execute_line(con,cmd)
            }
        case 1: c.insert(con,cmd)
        case 2: c.add(con,cmd)
        case: return 0,fault(h,"Bad command mode")
        }
    case 17:
        dir:=string_at(m,x) or_return
        ext:=string_at(m,y) or_return
        if z==0 do return 0,fault(h,"Null file list")
        dst:=vm.span(m,z,int(a[4])) or_return
        if dir=="$modlist" do return i32(files.mod_list(h.fs,dst)),.None
        return i32(files.file_list(h.fs,dir,ext,dst)),.None
    case 33:
        key:=engine_key(h,int(x))
        // Two labels and " or " must fit the stock 32-byte name buffer.
        if h.ui.stock_modes && key>=PAD_FIRST && key<PAD_FIRST+len(PAD_LABELS) {
            return 0,put(m,y,z,PAD_LABELS[key-PAD_FIRST])
        }
        return 0,put(m,y,z,key_name(key))
    case 34:
        if h.ui.stock_modes && x==0 do scan_pad_keys(h)
        key:=engine_key(h,int(x))
        return 0,put(m,y,z,key>=0 && key<KEY_COUNT ? s.bindings[key] : "")
    case 35:
        cmd:=string_at(m,y) or_return
        key:=engine_key(h,int(x))
        // A console bind can claim a borrowed JOY slot while Controls is
        // still open. Ignore the stale write until the next binding scan.
        i:=int(x)-JOY_FIRST
        if h.ui.stock_modes && i>=0 && i<len(h.ui.pad_keys) && h.ui.pad_keys[i]!=0 && key==int(x) do return 0,.None
        bind_key(s,key,cmd)
    case 37: return i32(s.overwrite),.None
    case 38: s.overwrite=x!=0
    case 39: clear_keys(s)
    case 42: return 0,put(m,x,y,s.clipboard!=nil ? s.clipboard(s) : "")
    case 44,45: return client_state(h,m,a)
    case 46..=49,65..=74,82..=85: return lan_call(h,m,a)
    case 53,54:
        game:=""
        if h.ui.started {
            unique:=invoke(&h.ui.image,10) or_return
            if unique==1 do game=c.find(con,"fs_game").value
        }
        if op==53 {
            key:=h.product_key!=nil ? h.product_key(h,game) : ""
            return 0,put(m,x,y,key[:min(16,len(key))])
        }
        key:=string_at(m,x) or_return
        if h.save_product_key!=nil && len(key)==16 do h.save_product_key(h,game,key)
    case 81:
        key:=string_at(m,x) or_return
        checksum:string
        if y!=0 {
            checksum=string_at(m,y) or_return
            if len(checksum)!=2 do return 0,.None
        }
        return i32(h.check_product_key!=nil && h.check_product_key(h,key,checksum)),.None
    case 87:
    case: return 0,fault(h,"Bad UI system trap")
    }
    return 0,.None
}
