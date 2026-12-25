// SPDX-License-Identifier: GPL-2.0-or-later
#define main synthetic_packets
#include "../reference-client/reference.c"
#undef main
#undef USE_VOIP
#undef USE_MUMBLE
static cvar_t action={.string=""};
cvar_t *cl_activeAction=&action;
void Cbuf_AddText(const char *text) { abort(); }
#include "first.inc"

int main(void) {
    int h[13];
    clc.netchan.sock=NS_CLIENT;
    clc.netchan.outgoingSequence=1;
    clc.state=CA_CONNECTED;
    dup.integer=1;
    while(fread(h,sizeof(h),1,stdin)==1) {
        ++step;
        cl.serverId=h[0];
        clc.serverMessageSequence=h[1];
        clc.serverCommandSequence=h[2];
        clc.reliableSequence=h[3];
        clc.reliableAcknowledge=h[4];
        clc.checksumFeed=h[5];
        cl.cmdNumber=h[6];
        cl.snap.messageNum=h[7];
        cl.snap.valid=h[7]!=0;
        clc.demowaiting=h[8];
        port.integer=h[9];
        cl.snap.snapFlags=h[10];
        cls.realtime=h[11];
        clc.netchan.challenge=h[12];
        if(fread(cl.cmds,sizeof(cl.cmds),1,stdin)!=1) return 2;
        if(fread(clc.serverCommands[h[2]&63],1024,1,stdin)!=1) return 2;
        for(int i=h[4]+1;i<=h[3];i++) {
            if(fread(clc.reliableCommands[i&63],1024,1,stdin)!=1) return 2;
        }
        if(clc.state==CA_CONNECTED && h[1]) clc.state=CA_PRIMED;
        if(clc.state==CA_PRIMED && cl.snap.valid) CL_FirstSnapshot();
        printf("state\t%d\t%d\n",step,clc.state);
        CL_WritePacket();
    }
    return ferror(stdin) || !step;
}
