// SPDX-License-Identifier: GPL-2.0-or-later
// Link against the unmodified GPL game movement code.
#include "q_shared.h"
#include "bg_public.h"
#include <math.h>
#include <stdlib.h>

typedef float (*sweep_fn)(void *,const float *,const float *,const float *,const float *,float *,float *,int *);
typedef int (*contents_fn)(void *,const float *);
static sweep_fn sweep;
static contents_fn contents;
static void *space;
static playerState_t ps;
gitem_t bg_itemlist[1]; // No items in the movement fixture.

void BG_AddPredictableEventToPlayerstate(int event,int parm,playerState_t *player) {}
void Com_Printf(const char *format,...) {}
void Com_Error(int code,const char *format,...) { abort(); }
void trap_SnapVector(float *v) {
    for(int i=0;i<3;i++) v[i]=nearbyintf(v[i]);
}
static int point(const vec3_t p,int pass) { return contents(space,p); }
static void trace(trace_t *t,const vec3_t a,const vec3_t lo,const vec3_t hi,
                  const vec3_t b,int pass,int mask) {
    int bits=0;
    memset(t,0,sizeof(*t));
    t->fraction=sweep(space,a,b,lo,hi,t->endpos,t->plane.normal,&bits);
    t->allsolid=bits&1;
    t->surfaceFlags=bits&2;
    t->entityNum=t->fraction<1 ? ENTITYNUM_WORLD : ENTITYNUM_NONE;
}
void reset_player(void *world,sweep_fn a,contents_fn b,const vec3_t start) {
    space=world; sweep=a; contents=b;
    memset(&ps,0,sizeof(ps));
    VectorCopy(start,ps.origin);
    ps.stats[STAT_HEALTH]=100;
    ps.speed=320; ps.gravity=800; ps.viewheight=26;
    ps.groundEntityNum=ENTITYNUM_NONE;
}
void run_input(int ms,int forward,int right,int up,int yaw,int pitch,vec3_t pos,vec3_t vel,int *flags) {
    pmove_t m={0};
    m.ps=&ps; m.trace=trace; m.pointcontents=point; m.tracemask=MASK_PLAYERSOLID;
    m.cmd.serverTime=ps.commandTime+ms;
    m.cmd.forwardmove=forward; m.cmd.rightmove=right; m.cmd.upmove=up;
    m.cmd.angles[YAW]=yaw; m.cmd.angles[PITCH]=pitch;
    Pmove(&m);
    flags[0]=!!(ps.pm_flags&PMF_DUCKED);
    flags[1]=!!(ps.pm_flags&PMF_JUMP_HELD);
    flags[2]=ps.groundEntityNum!=ENTITYNUM_NONE;
    flags[3]=m.waterlevel;
    flags[4]=(ps.pm_flags&PMF_TIME_WATERJUMP) ? ps.pm_time : 0;
    flags[5]=(ps.pm_flags&PMF_TIME_LAND) ? ps.pm_time : 0;
    VectorCopy(ps.origin,pos);
    VectorCopy(ps.velocity,vel);
}
