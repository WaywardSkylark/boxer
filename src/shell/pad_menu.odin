// SPDX-License-Identifier: GPL-2.0-or-later
package shell

// Stock Controls scans only keys 0..255. Lend it unused JOY numbers for
// pad keys, keeping the real key codes everywhere outside the UI boundary.
JOY_FIRST :: 185
PAD_FIRST :: 340
PAD_LABELS := [?]string{
    "Pad A","Pad B","Pad X","Pad Y","Pad Back","Guide","Start","LS Click","RS Click",
    "LB","RB","D-Up","D-Down","D-Left","D-Right","LS Left","LS Right","LS Up","LS Down",
    "RS Left","RS Right","RS Up","RS Down","LT","RT","Misc","Paddle1","Paddle2","Paddle3","Paddle4","Touchpad",
}

scan_pad_keys :: proc(h:^Modules) {
    slots:=&h.ui.pad_keys
    slots^={}
    // Prefer already bound keys if fewer than 31 slots are free. Work
    // downwards because the stock menu also uses JOY1..4 as Enter.
    i:=len(slots^)-1
    for bound in ([2]bool{true,false}) {
        for _,j in PAD_LABELS {
            key:=PAD_FIRST+j
            if (h.shell.bindings[key]!="")!=bound do continue
            for i>=0 && h.shell.bindings[JOY_FIRST+i]!="" do i-=1
            if i<0 do return
            slots[i]=key
            i-=1
        }
    }
}

menu_key :: proc(h:^Modules,key:int)->int {
    if !h.ui.stock_modes || key<PAD_FIRST || key>=PAD_FIRST+len(PAD_LABELS) do return key
    for pad,i in h.ui.pad_keys {
        if pad==key && h.shell.bindings[JOY_FIRST+i]=="" do return JOY_FIRST+i
    }
    return key
}

engine_key :: proc(h:^Modules,key:int)->int {
    i:=key-JOY_FIRST
    if h.ui.stock_modes && i>=0 && i<len(h.ui.pad_keys) && h.ui.pad_keys[i]!=0 && h.shell.bindings[key]=="" {
        return h.ui.pad_keys[i]
    }
    return key
}
