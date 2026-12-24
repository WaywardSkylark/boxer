// SPDX-License-Identifier: GPL-2.0-or-later
#include "server.h"
serverStatic_t svs;
server_t sv;
cvar_t *cl_shownet, *sv_padPackets=&(cvar_t){0};
void Com_Error(int code,const char *fmt,...) { abort(); }
void Com_Printf(const char *fmt,...) {}
void Com_DPrintf(const char *fmt,...) {}
static int k;
static void record(const char *name,byte *data,int n) {
    printf("%s\t%d\t",name,k);
    for(int i=0;i<n;i++) printf("%02x",data[i]);
    putchar('\n');
}
void SV_SendMessageToClient(msg_t *m,client_t *cl) {
    MSG_WriteByte(m,svc_EOF);
    record("gamestate",m->data,m->cursize);
}
void SV_SendServerCommand(client_t *cl,const char *fmt,...) {
    char text[1024];
    va_list ap;
    va_start(ap,fmt);
    int n=vsnprintf(text,sizeof text,fmt,ap);
    va_end(ap);
    record("config",(byte *)text,n);
}
#include "messages.inc"
int main(void) {
    static client_t cl;
    entityState_t ents[16]={0};
    svs.clients=&cl;
    svs.snapshotEntities=ents;
    svs.numSnapshotEntities=16;
    svs.snapFlagServerBit=4;
    sv.checksumFeed=123456;
    for(int j=0;j<1024;j++) sv.configstrings[j]="";
    cl.netchan.outgoingSequence=2;
    cl.reliableSequence=1;
    strcpy(cl.reliableCommands[1],"print \"hello\"");
    clientSnapshot_t *a=&cl.frames[1],*b=&cl.frames[2];
    a->num_entities=b->num_entities=2;
    b->first_entity=2;
    ents[0].number=7; ents[1].number=9;
    ents[2].number=7; ents[3].number=12;
    b->areabytes=2;
    sv.svEntities[12].baseline.number=12;
    for(k=0;k<128;k++) {
        char value[2200];
        int length=(int[]){0,1,999,1000,1999,2111}[k%6];
        memset(value,'x',length);
        value[length]=0;
        sv.configstrings[9]=value;
        sv.time=50*k;
        cl.lastClientCommand=k;
        SV_SendConfigstring(&cl,9);
        SV_SendClientGameState(&cl);
        cl.state=CS_ACTIVE;
        cl.deltaMessage=k%2;
        b->ps.commandTime=k;
        b->ps.stats[2]=-k;
        b->areabits[0]=k;
        ents[2].pos.trBase[0]=k*0.25f;
        ents[3].frame=k;
        byte data[MAX_MSGLEN]={0};
        msg_t m;
        MSG_Init(&m,data,sizeof data);
        MSG_WriteLong(&m,k);
        SV_UpdateServerCommandsToClient(&cl,&m);
        SV_WriteSnapshotToClient(&cl,&m);
        MSG_WriteByte(&m,svc_EOF);
        record("snapshot",data,m.cursize);
    }
}
