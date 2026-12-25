// SPDX-License-Identifier: GPL-2.0-or-later
// Included only by the local comparison executable after sv_main.c.
#include <time.h>
void SV_Frame(int unused) {
    if (!com_sv_running->integer || !sv.gentities) exit(2);
    const char *names[]={"sarge","visor","major","grunt"};
    vec3_t old[4]={{0}};
    int moved[4]={0},fire[4]={0},received[4]={0};
    srand(1);
    for (int i=0;i<4;i++) Cmd_ExecuteString(va("addbot %s 4",names[i]));
    int start=sv.time;
    clock_t cpu=clock();
    for (int frame=1;frame<=6000;frame++) {
        Cbuf_Execute();
        SampleFrame(50);
        for (int i=0;i<4;i++) {
            client_t *cl=svs.clients+i;
            playerState_t *ps=SV_GameClientNum(i);
            if (cl->state!=CS_ACTIVE || cl->netchan.remoteAddress.type!=NA_BOT) exit(3);
            if (!VectorCompare(old[i],ps->origin)) moved[i]++;
            VectorCopy(ps->origin,old[i]);
            if (cl->lastUsercmd.buttons & BUTTON_ATTACK) fire[i]++;
            if (cl->lastUsercmd.serverTime>0) received[i]++;
            {
                usercmd_t *u=&cl->lastUsercmd;
                printf("input %d %d %d %d %d %d %d %d %d %d\n",frame,i,u->serverTime,u->angles[0],u->angles[1],
                    u->buttons,u->weapon,u->forwardmove,u->rightmove,u->upmove);
            }
            if (frame%1200==0 || frame==1) {
                printf("sample %d %d %d %d %d %d %.1f %.1f %.1f\n",sv.time-start,i,
                    ps->persistant[0],moved[i],fire[i],received[i],ps->origin[0],ps->origin[1],ps->origin[2]);
            }
        }
    }
    printf("reference cpu seconds %.6f\n",(double)(clock()-cpu)/CLOCKS_PER_SEC);
    exit(sv.time-start!=300000);
}
