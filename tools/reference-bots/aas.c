// SPDX-License-Identifier: GPL-2.0-or-later
#include "qcommon/q_shared.h"
#include "botlib/aasfile.h"
#include "botlib/botlib.h"
#include "botlib/be_aas.h"
#include "botlib/be_aas_funcs.h"
#include "botlib/be_aas_def.h"

aas_t aasworld;
int botDeveloper;
float AAS_Time(void) { return aasworld.time; }
botlib_import_t botimport;
static char *checksum, *entities;
static int size;
void *GetHunkMemory(unsigned long n) { return calloc(1,n); }
void *GetClearedHunkMemory(unsigned long n) { return calloc(1,n); }
void *GetMemory(unsigned long n) { return calloc(1,n); }
void *GetClearedMemory(unsigned long n) { return calloc(1,n); }
void FreeMemory(void *p) { free(p); }
char *LibVarGetString(const char *name) { return checksum; }
float LibVarValue(const char *name,const char *value) { return 65536; }
void QDECL Com_Error(int code,const char *fmt,...) { abort(); }
void QDECL Com_Printf(const char *fmt,...) {}
void QDECL AAS_Error(char *fmt,...) { abort(); }
static void QDECL message(int type,char *fmt,...) {
    if(type!=PRT_ERROR && type!=PRT_FATAL) return;
    va_list args;
    va_start(args,fmt);
    vfprintf(stderr,fmt,args);
    va_end(args);
    exit(1);
}
static int open_map(const char *name,fileHandle_t *file,fsMode_t mode) {
    *file=1;
    return size;
}
static int read_map(void *buffer,int n,fileHandle_t file) {
    if(fread(buffer,1,n,stdin)!=(size_t)n) abort();
    return n;
}
static void close_map(fileHandle_t file) {}
static char *entity_text(void) { return entities; }
static unsigned bits(float f) { unsigned u; memcpy(&u,&f,4); return u; }
static void vec(vec3_t p) { printf(" %u %u %u",bits(p[0]),bits(p[1]),bits(p[2])); }
static int face(aas_face_t *f) { return f ? f-aasworld.faces : 0; }

int main(int argc,char **argv) {
    if(argc!=5) return 1;
    size=atoi(argv[1]);
    checksum=argv[2];
    int textlen=atoi(argv[3]), count=atoi(argv[4]);
    entities=calloc(textlen+1,1);
    read_map(entities,textlen,0);
    botimport.Print=message;
    botimport.FS_FOpenFile=open_map;
    botimport.FS_Read=read_map;
    botimport.FS_FCloseFile=close_map;
    botimport.BSPEntityData=entity_text;
    if(AAS_LoadAASFile("map") || AAS_LoadBSPFile()) return 1;
    AAS_InitAASLinkHeap();
    AAS_InitAASLinkedEntities();
    for(int i=0;(i=AAS_NextBSPEntity(i))!=0;) {
        char classname[1024]; vec3_t origin;
        int ok=AAS_ValueForBSPEpairKey(i,"classname",classname,sizeof classname);
        int found=AAS_VectorForBSPEpairKey(i,"origin",origin);
        printf("b %d %d %s %d",i,ok,classname,found); vec(origin); puts("");
    }
    int num=aasworld.numareas-1;
    aasworld.maxentities=4;
    aasworld.entities=calloc(4,sizeof(*aasworld.entities));
    for(int frame=1;frame<=32;frame++) {
        aasworld.numframes=frame;
        aasworld.time=frame*0.125f;
        AAS_UnlinkInvalidEntities();
        AAS_InvalidateEntities();
        for(int id=1;id<=3;id++) {
            bot_entitystate_t state={0};
            state.solid=SOLID_BBOX;
            VectorSet(state.mins,-12,-15,-24);
            VectorSet(state.maxs,12,15,32);
            VectorCopy(aasworld.areas[1+(frame*83+id*37)%num].center,state.origin);
            if((frame+id)%5>1 && AAS_UpdateEntity(id,&state)) return 1;
            aas_entity_t *e=&aasworld.entities[id];
            printf("e %d %d %u",id,e->i.valid,bits(e->i.update_time));
            vec(e->i.lastvisorigin);
            for(aas_link_t *l=e->areas;l;l=l->next_area) printf(" %d",l->areanum);
            puts("");
        }
    }
    for(int i=1;i<=num;i++) {
        float *p=aasworld.areas[i].center;
        printf("p %d %d %d %d\n",i,AAS_PointAreaNum(p),AAS_PointPresenceType(p),face(AAS_AreaGroundFace(i,p)));
    }
    for(int i=0;i<count;i++) {
        float *a=aasworld.areas[1+(i*257+13)%num].center;
        float *b=aasworld.areas[1+(i*101+73)%num].center;
        vec3_t lo,hi,pts[64];
        for(int k=0;k<3;k++) { lo[k]=a[k]-24; hi[k]=a[k]+24; }
        int ids[64],n=AAS_BBoxAreas(lo,hi,ids,64);
        printf("b %d",n);
        for(int j=0;j<n;j++) printf(" %d",ids[j]);
        n=AAS_TraceAreas(a,b,ids,pts,64);
        printf(" a %d",n);
        for(int j=0;j<n;j++) { printf(" %d",ids[j]); vec(pts[j]); }
        aas_trace_t t=AAS_TraceClientBBox(a,b,i%2?2:4,-1);
        printf(" t %d %u %d %d %d %d %d",t.startsolid,bits(t.fraction),t.ent,t.lastarea,t.area,t.planenum,face(AAS_TraceEndFace(&t)));
        vec(t.endpos); puts("");
    }
    return 0;
}
