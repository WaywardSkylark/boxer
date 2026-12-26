// SPDX-License-Identifier: GPL-2.0-or-later
package play

import "core:slice"
import c "../console"
import "../core"
import "../world"
import ms "../render/mapscene"

resource_list :: proc(con:^c.Console,args:[]string)->core.Kind {
    d:=owner(con.host).display
    if d==nil do return .None
    g:=&d.scene
    cmd:=args[0]
    switch {
    case c.same(cmd,"modellist"):
        total:=0
        for m in g.models {
            n:=0
            for &lod in m.levels.models[:m.levels.count] do n+=len(lod.data)
            c.say(con,"%8d : (%d) %s\n",n,m.levels.count,m.name)
            total+=n
        }
        c.say(con,"%8d : Total models\n",total)
        if len(g.bsp.data)>0 do c.say(con,"%8d : world BSP\n",len(g.bsp.data))
    case c.same(cmd,"skinlist"):
        c.say(con,"------------------\n")
        for skin,i in g.skins {
            c.say(con,"%3d:%s (%d surfaces)\n",i+1,skin.name,len(skin.skin.entries))
            for e in skin.skin.entries do c.say(con,"       %s = %s\n",e.surface,e.shader)
        }
        c.say(con,"------------------\n")
    case c.same(cmd,"imagelist"):
        c.say(con,"   id mips name\n")
        for src,i in g.scene.sources {
            levels:u32
            if i<len(d.gpu.level.pictures) {
                j:=d.gpu.level.pictures[i]
                if j>=0 && j<len(d.gpu.pictures) do levels=d.gpu.pictures[j].levels
            }
            c.say(con,"%5d %4d %s\n",i,levels,src.name)
        }
        c.say(con,"%d total images\n",len(g.scene.sources))
    case c.same(cmd,"shaderlist"):
        Shader :: struct { name:string, group:^ms.Group, order:int }
        rows:[dynamic]Shader
        defer delete(rows)
        s:=&g.scene
        if s.w!=nil {
            for &group in s.groups {
                name:=world.name(s.w.shaders[group.shader].name[:])
                append(&rows,Shader{name,&group,len(rows)})
            }
        }
        for m in g.materials do append(&rows,Shader{m.name,&m.group,len(rows)})
        if len(args)>1 {
            slice.sort_by(rows[:],proc(a,b:Shader)->bool {
                x,y:=a.group.program.sort,b.group.program.sort
                return x==y ? a.order<b.order : x<y
            })
        }
        c.say(con,"-----------------------\n")
        for row in rows {
            shader:=&row.group.program
            c.say(con,"%d %s : %s\n",shader.count,shader.sky ? "sky" : "gen",row.name)
        }
        c.say(con,"%d total shaders\n",len(rows))
    }
    return .None
}
