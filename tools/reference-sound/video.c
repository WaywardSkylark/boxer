// SPDX-License-Identifier: GPL-2.0-or-later
// Drive the pinned decoder's own interrupt, including its end-of-file test.
// Only trusted installed videos enter this executable.
#include "cl_cin.c"
clientStatic_t cls;
int s_soundtime, s_rawend[MAX_RAW_STREAMS];
static int frames, samples;
static void event(const char *kind,int id,const byte *p,int size) {
    static char hex[2*512*512*4];
    if(size<0 || size>sizeof hex/2) abort();
    for(int i=0;i<size;i++){
        hex[i*2]="0123456789abcdef"[p[i]>>4];
        hex[i*2+1]="0123456789abcdef"[p[i]&15];
    }
    printf("%s\t%d\t",kind,id);
    fwrite(hex,2,size,stdout);
    putchar('\n');
}
int CL_ScaledMilliseconds(void) { return 0; }
void Com_Printf(const char *fmt,...) {}
void Com_DPrintf(const char *fmt,...) {}
void S_Update(void) {}
void S_RawSamples(int stream,int n,int rate,int w,int channels,const byte *data,float vol,int entity) {
    event(channels==2?"stereo":"mono",samples++,data,n*w*channels);
}
int FS_Read(void *data,int n,fileHandle_t f) {
    if(n<0 || n>sizeof cin.file) abort();
    return fread(data,1,n,stdin);
}
void FS_FCloseFile(fileHandle_t f) { abort(); }
long FS_FOpenFileRead(const char *path,fileHandle_t *f,qboolean unique) { abort(); }
int main(int argc,char **argv) {
    currentHandle=0;
    cls.glconfig.maxTextureSize=512;
    cin_cache *c=cinTable;
    c->ROQSize=atol(argv[1]);
    if(FS_Read(cin.file,16,0)!=16) return 1;
    initRoQ();
    RoQ_init();
    c->status=FMV_PLAY;
    while(c->status==FMV_PLAY) {
        c->dirty=qfalse;
        RoQInterrupt();
        if(c->dirty) event("rgba",frames++,c->buf,c->screenDelta);
    }
    fprintf(stderr,"%d frames %d audio blocks\n",frames,samples);
    return frames==0;
}
