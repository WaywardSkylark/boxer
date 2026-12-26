// SPDX-License-Identifier: GPL-2.0-or-later
package world

Counters :: struct { traces,brushes,patches,points:int }

options :: proc(w:^World,no_areas,no_curves,no_points,count:bool) {
    w.no_areas,w.no_curves,w.no_point_curves=no_areas,no_curves,no_points
    w.count=count
    if !count do w.counters={}
}
