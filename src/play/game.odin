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
    place:proc(^Program)->(at,speed:[3]f32), // optional, asked before each step: what a map in cells follows, in units and units a second. While own.hold says so, the ground there isn't loaded yet and the game should wait
    moved:proc(^Program,[3]f32), // optional, for a world so wide that its centre goes along: add this to every position the game keeps. Without it the centre stays, and far out positions get coarse
    maker:^own.Maker, // optional, for a world whose cells are made on the way instead of read
    step:proc(^Program,int),
    view:proc(^Program)->core.Kind,
    overlay:proc(^Program)->core.Kind,
    sound:proc(^Program),
    views:proc(^Program)->int,
    live:proc(^Program)->bool,
    close:proc(^Program),
    destroy:proc(^Program),
}

// Without a place a game still plays, on maps in one piece.
step_game :: proc(p:^Program,elapsed:int)->core.Kind {
    if p.game.place!=nil {
        at,speed:=p.game.place(p)
        if p.game.moved!=nil {
            by:=own.centre_on(&p.own.session,at)
            if by!={} { p.game.moved(p,by); at+=by }
        }
        own.follow_cells(&p.own.session,&p.engine.errors,at,speed) or_return
    }
    p.game.step(p,elapsed)
    return p.game.view(p)
}

game_name :: proc(game:Game)->string {
    return game.name if game.name!="" else "Boxer"
}
