// SPDX-License-Identifier: GPL-2.0-or-later
#include "client.h"

static FILE *calls, *schedule, *details;
static int serial;
void enter_module(const char *name,int op,int *a) {
    int ui=!strcmp(name,"ui");
    if(!ui && strcmp(name,"cgame")) return;
    if(!calls) {
        calls=fopen(getenv("SHELL_CALLS"),"w");
        schedule=fopen(getenv("SHELL_SCHEDULE"),"w");
        details=fopen(getenv("SHELL_DETAILS"),"w");
        if(!calls || !schedule || !details) abort();
        fprintf(stderr,"sizes %zu %zu %zu %zu %zu %zu %zu\n",sizeof(glconfig_t),sizeof(refEntity_t),
                sizeof(refdef_t),sizeof(fontInfo_t),sizeof(snapshot_t),sizeof(uiClientState_t),sizeof(polyVert_t));
    }
    // Save only the arguments that belong to the entry point.
    int count=ui ? (op==3||op==4 ? 2 : (op==1||op==5||op==7||op==8||op==9)) :
                   (op==0||op==3 ? 3 : (op==6||op==7 ? 2 : (op==2||op==8)));
    serial++;
    fprintf(schedule,"%d %d %d %d %d %d %d %d %d %d\n",serial,ui,op,
        count>0?a[0]:0,count>1?a[1]:0,count>2?a[2]:0,clc.serverMessageSequence,cls.realtime,Key_GetCatcher(),clc.state);
    fflush(schedule);
}

static void words(void *p,int n) {
    if(!p) { fputs(" null",details); return; }
    for(int i=0;i<n;i++) {
        unsigned word;
        memcpy(&word,(char *)p+4*i,4);
        fprintf(details," %08x",word);
    }
}

int record_media(int ui,intptr_t *args) {
    int op=args[0];
    if(op==2) return cls.realtime;
    if(op==(ui?43:49)) {
        glconfig_t *cfg=VMA(1);
        memset(cfg,0,sizeof(*cfg));
        cfg->vidWidth=640;
        cfg->vidHeight=480;
        cfg->windowAspect=640.f/480.f;
        return 0;
    }
    if(ui) {
        if(!((op>=18&&op<=32)||op==55||op==56||op==62||op==63||(op>=75&&op<=80))) return -1;
    } else {
        if(!(op==17||(op>=27&&op<=48)||op==57||op==59||op==69||(op>=73&&op<=81)||op==85||op==87||op==88)) return -1;
    }
    int reg=ui?((op>=18&&op<=20)||op==31):(op==34||(op>=37&&op<=39)||op==57);
    fprintf(calls,"%s\t%d\t%d",ui?"ui":"cg",serial,op);
    if(reg || (!ui && op==36)) fprintf(calls," %s",(char *)VMA(1));
    if(op==(ui?27:46)) for(int i=1;i<=9;i++) fprintf(calls," %08x",(unsigned)args[i]);
    if(op==(ui?32:29)) fprintf(calls," %d %d",(int)args[1],(int)args[2]);
    fputc('\n',calls);
    fprintf(details,"%s\t%d\t%d",ui?"ui":"cg",serial,op);
    if(op==(ui?22:41)) words(VMA(1),sizeof(refEntity_t)/4);
    if(op==(ui?25:44)) words(VMA(1),sizeof(refdef_t)/4);
    if(op==(ui?26:45)) words(VMA(1),4);
    if(op==(ui?29:48)) fprintf(details," %d %d %d %08x %s",(int)args[2],(int)args[3],
                               (int)args[4],(unsigned)args[5],(char *)VMA(6));
    if(op==(ui?56:47)||op==(ui?31:34)) fprintf(details," %d",(int)args[op==(ui?56:47)?1:2]);
    if(op==(ui?63:35)) fprintf(details," %s %s",(char *)VMA(1),(char *)VMA(2));
    if(!ui) switch(op) {
        case 27: words(VMA(2),3*args[1]); words(VMA(3),3); break;
        case 30: fprintf(details," %d",(int)args[1]); break;
        case 31: case 32: case 33: case 80:
            fprintf(details," %d",(int)args[1]);
            words(VMA(2),3);
            if(op!=32) {
                words(VMA(3),op==33?9:3);
                fprintf(details," %d",(int)args[4]);
            }
            break;
    }
    fputc('\n',details);
    if(op==(ui?56:47)) { memset(VMA(2),0,12); memset(VMA(3),0,12); }
    if(op==(ui?29:48)) memset(VMA(1),0,sizeof(orientation_t));
    if(op==(ui?55:59)) memset(VMA(3),0,sizeof(fontInfo_t));
    return reg;
}
