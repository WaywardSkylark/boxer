// SPDX-License-Identifier: GPL-2.0-or-later
// Compare the movement decisions in isolation. All probes see empty space.
#include "botlib/be_ai_move.c"

extern bot_input_t *botinputs;
bsp_trace_t AAS_Trace(vec3_t a,vec3_t lo,vec3_t hi,vec3_t b,int pass,int mask) {
    bsp_trace_t t={0};
    t.ent=ENTITYNUM_NONE;
    t.fraction=1;
    VectorCopy(b,t.endpos);
    return t;
}
aas_trace_t AAS_TraceClientBBox(vec3_t a,vec3_t b,int presence,int pass) {
    aas_trace_t t={0};
    t.fraction=1;
    VectorCopy(b,t.endpos);
    return t;
}
int AAS_PointContents(vec3_t p) { return 0; }
int AAS_AreaReachability(int area) { return 1; }
int AAS_AreaPresenceType(int area) { return PRESENCE_NORMAL; }
void AAS_PresenceTypeBoundingBox(int p,vec3_t lo,vec3_t hi) {
    VectorSet(lo,-15,-15,-24);
    VectorSet(hi,15,15,32);
}
static unsigned raw(float v) { unsigned x; memcpy(&x,&v,4); return x; }
void steer_records(void) {
    bot_input_t bi={0};
    botinputs=&bi;
    sv_maxstep=LibVar("sv_step","18");
    sv_maxbarrier=LibVar("sv_maxbarrier","32");
    srand(123);
    int modes[]={2,3,4,6,8,9,10,18};
    for(int i=0;i<64;i++) {
        bot_movestate_t m={0};
        m.moveflags=i%2 ? MFL_WALK : 0;
        aas_reachability_t r={0};
        VectorSet(r.start,i*2,3,4);
        VectorSet(r.end,8,12,30);
        for(int j=0;j<8;j++) {
            EA_ResetInput(0);
            bot_moveresult_t out={0};
            switch(modes[j]) {
            case 2: out=BotTravel_Walk(&m,&r); break;
            case 3: out=BotTravel_Crouch(&m,&r); break;
            case 4: out=BotTravel_BarrierJump(&m,&r); break;
            case 6: out=BotTravel_Ladder(&m,&r); break;
            case 8: out=BotTravel_Swim(&m,&r); break;
            case 9: out=BotTravel_WaterJump(&m,&r); break;
            case 10: out=BotTravel_Teleport(&m,&r); break;
            case 18:
                // id be_ai_move.c BotTravel_JumpPad normalizes before
                // checking the path and calling EA_Move. io omits this.
                VectorSubtract(r.start,m.origin,out.movedir);
                out.movedir[2]=0;
                VectorNormalize(out.movedir);
                BotCheckBlocked(&m,out.movedir,qtrue,&out);
                EA_Move(m.client,out.movedir,400);
                break;
            }
            printf("move %d %d %d %d %u %u %u %u\n",i,modes[j],out.flags,bi.actionflags,
                   raw(bi.speed),raw(out.movedir[0]),raw(out.movedir[1]),raw(out.movedir[2]));
        }
    }
    botinputs=NULL;
}
