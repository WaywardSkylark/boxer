// SPDX-License-Identifier: GPL-2.0-or-later
package play

import c "../console"
import "../core"
import "../own"
import "../upgrade"

// Optional local game. Its caller owns data until destroy returns. The
// engine still runs its own maps when the game declines a level.
Game :: struct {
    update:^upgrade.Session,
    name:string, // short application name and profile directory component
    data:rawptr,
    options:own.Options,
    settings:proc(^c.Console)->core.Kind,
    menu:proc(^Program),
    key:proc(^Program,int),
    pointer:proc(^Program,f32,f32),
    loading:proc(^Program,string)->core.Kind, // optional still page, 2D only, before world registration
    open:proc(^Program,string)->core.Kind, // sets session.match if accepted
    retry:proc(^Program),
    step:proc(^Program,int),
    view:proc(^Program)->core.Kind,
    overlay:proc(^Program)->core.Kind,
    sound:proc(^Program),
    views:proc(^Program)->int,
    live:proc(^Program)->bool,
    close:proc(^Program),
    destroy:proc(^Program),
}

game_name :: proc(game:Game)->string {
    return game.name if game.name!="" else "Boxer"
}
