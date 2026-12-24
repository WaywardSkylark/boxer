// SPDX-License-Identifier: GPL-2.0-or-later
#include "client.h"
clientActive_t cl;
clientConnection_t clc;
clientStatic_t cls;
static cvar_t zero,port={.integer=2456},dup;
cvar_t *cl_shownet=&zero,*cl_showSend=&zero,*cl_packetdup=&dup,*cl_nodelta=&zero;
cvar_t *showpackets=&zero,*net_qport=&port,*cl_paused=&zero;
static const char *netsrcString[]={"client","server"};
static int step;
int Sys_Milliseconds(void) { return step*50; }
void Com_Error(int code,const char *fmt,...) { abort(); }
void Com_Printf(const char *fmt,...) {}
void Com_DPrintf(const char *fmt,...) {}
void Cvar_Set(const char *key,const char *value) { abort(); }
static void dump(const char *kind,const void *data,int n) {
    printf("%s\t%d\t",kind,step);
    for(int i=0;i<n;i++) printf("%02x",((const byte*)data)[i]);
    putchar('\n');
}
void NET_SendPacket(netsrc_t sock,int n,const void *data,netadr_t to) { dump("packet",data,n); }
#define SHOWNET(m,s) ((void)0)
#undef LEGACY_PROTOCOL
#include "client.inc"

int main(void) {
    FILE *f=fopen("build/client/stream","wb");
    if(!f) return 1;
    clc.netchan.sock=NS_CLIENT;
    clc.netchan.challenge=123456;
    clc.netchan.outgoingSequence=1;
    char info[1024]="\\name\\test\\rate\\25000\\snaps\\20\\model\\sarge\\color1\\4\\color2\\5\\cl_anonymous\\0\\handicap\\100\\team_model\\james",buf[1100];
    Info_SetValueForKey(info,"protocol","71");
    Info_SetValueForKey(info,"qport","2456");
    Info_SetValueForKey(info,"challenge","123456");
    sprintf(buf,"connect \"%s\"",info);
    NET_OutOfBandData(NS_CLIENT,clc.netchan.remoteAddress,(byte*)buf,strlen(buf));
    cl.serverId=42;
    clc.checksumFeed=753;
    clc.serverCommandSequence=1;
    strcpy(clc.serverCommands[1],"print hello");
    clc.reliableSequence=1;
    strcpy(clc.reliableCommands[1],"say test");
    playerState_t prev={0};
    entityState_t old={0};
    for(step=1;step<=512;step++) {
        cls.realtime=Sys_Milliseconds();
        clc.serverMessageSequence=step;
        byte data[MAX_MSGLEN];
        msg_t msg;
        MSG_Init(&msg,data,sizeof(data)); MSG_Bitstream(&msg);
        MSG_WriteLong(&msg,0); MSG_WriteByte(&msg,svc_snapshot);
        int delta=step%17!=1;
        MSG_WriteLong(&msg,cls.realtime); MSG_WriteByte(&msg,delta);
        MSG_WriteByte(&msg,0); MSG_WriteByte(&msg,1); MSG_WriteByte(&msg,step&255);
        playerState_t ps=prev;
        ps.commandTime=step*50;
        ps.origin[0]=step*0.75f;
        ps.stats[step&15]=step;
        MSG_WriteDeltaPlayerstate(&msg,delta?&prev:NULL,&ps);
        entityState_t ent={0};
        ent.number=7; ent.pos.trBase[1]=step*1.25f;
        MSG_WriteDeltaEntity(&msg,delta?&old:&cl.entityBaselines[7],&ent,qtrue);
        MSG_WriteBits(&msg,ENTITYNUM_NONE,GENTITYNUM_BITS);
        MSG_WriteByte(&msg,svc_EOF);
        fwrite(&msg.cursize,4,1,f); fwrite(data,1,msg.cursize,f);
        MSG_BeginReading(&msg); MSG_ReadLong(&msg); MSG_ReadByte(&msg);
        CL_ParseSnapshot(&msg);
        dump("player",&cl.snap.ps,sizeof(ps));
        dump("entity",&cl.parseEntities[cl.snap.parseEntitiesNum&(MAX_PARSE_ENTITIES-1)],sizeof(ent));
        prev=ps; old=ent;
        dup.integer=step%6;
        for(int j=0;j<step%9;j++) {
            usercmd_t *cmd=&cl.cmds[++cl.cmdNumber&CMD_MASK];
            cmd->serverTime=step*50+j; cmd->angles[1]=step*31+j;
            cmd->forwardmove=step%127; cmd->weapon=5; cmd->buttons=j;
        }
        CL_WritePacket();
    }
    return fclose(f);
}
