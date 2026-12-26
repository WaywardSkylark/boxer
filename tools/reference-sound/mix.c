// SPDX-License-Identifier: GPL-2.0-or-later
#include "snd_dma.c"
#include "resample.inc"
clientStatic_t cls;
static int ms;
int Com_Milliseconds(void) { return ms; }
void Com_Error(int code,const char *fmt,...) { abort(); }
void Com_Printf(const char *fmt,...) {}
void Com_DPrintf(const char *fmt,...) {}
qboolean S_LoadSound(sfx_t *s) { abort(); }
sndBuffer *SND_malloc(void) { return calloc(1,sizeof(sndBuffer)); }
short mulawToShort[256],*sfxScratchBuffer;
sfx_t *sfxScratchPointer;
int sfxScratchIndex;
void S_AdpcmGetSamples(sndBuffer *a,short *b) { abort(); }
void decodeWavelet(sndBuffer *a,short *b) { abort(); }
void CL_WriteAVIAudioFrame(const byte *p,int n) { abort(); }
qboolean CL_VideoRecording(void) { return qfalse; }
static cvar_t zero,volume={.value=0.73f},one={.integer=1};
cvar_t *s_volume=&volume,*s_muted=&zero,*s_doppler=&one;
static short output[32768][2];
static void block(int n) {
    int t=s_paintedtime;
    S_ScanChannelStarts();
    S_PaintChannels(t+n);
    for(int i=t;i<t+n;i++)
        printf("mix\t%d\t%04x%04x\n",i,(unsigned short)output[i][0],(unsigned short)output[i][1]);
    s_soundtime=s_paintedtime;
}
int main(void) {
    byte data[8192];
    for(int i=0;i<sizeof data;i++) data[i]=(i*37+i/13)&255;
    dma.speed=22050; dma.channels=2; dma.samplebits=16;
    dma.buffer=(byte*)output; dma.fullsamples=32768;
    s_testsound=s_show=&zero; s_soundStarted=1; s_numSfx=3;
    S_ChannelSetup();
    for(int i=0;i<2;i++){
        sfx_t *s=&s_knownSfx[i];
        s->soundLength=ResampleSfx(s,1,i?32000:11025,i+1,4096,data,0);
        s->soundChannels=1; s->inMemory=1;
        sndBuffer *chunk=s->soundData;
        for(int j=0;j<s->soundLength;j++){
            if(j && !(j&1023)) chunk=chunk->next;
            printf("pcm%d\t%d\t%04x\n",i,j,(unsigned short)chunk->sndChunk[j&1023]);
        }
    }
    vec3_t origin={13,9,4},axis[3]={{1,0,0},{0,1,0},{0,0,1}},src={320,-174,26};
    S_Base_UpdateEntityPosition(1,src);
    S_Base_StartSound(NULL,1,2,0);
    S_Base_StartLocalSound(1,1);
    S_Base_Respatialize(0,origin,axis,0);
    block(113);
    S_Base_AddLoopingSound(2,(vec3_t){20,3,0},(vec3_t){240,38,0},0);
    S_Base_AddRealLoopingSound(3,src,vec3_origin,1);
    S_Base_AddLoopingSound(4,origin,vec3_origin,1);
    S_Base_Respatialize(0,origin,axis,0);
    // io applies s_volume to every stream. Use unity for the original
    // nonspatial raw gain, retaining the effects setting for spatial audio.
    float effects=volume.value;
    for(int i=0;i<4;i++){
        volume.value=i==1?effects:1;
        S_Base_RawSamples(i,512,12000+i*3000,1+i/2,1+i%2,data,0.4f,i==1?1:-1);
    }
    volume.value=effects;
    block(941); block(5017);
    S_Base_ClearLoopingSounds(qfalse);
    S_Base_Respatialize(0,src,axis,0);
    block(3251);
    for(int i=0;i<104;i++){
        ms+=51;
        S_Base_StartSound(src,i%93,i%8,i%2);
    }
    for(int i=0;i<MAX_CHANNELS;i++)
        printf("slot\t%d\t%d %d\n",i,s_channels[i].entnum,s_channels[i].allocTime);
    S_Base_Respatialize(0,origin,axis,0);
    block(200);
    sfx_t *wide=&s_knownSfx[2];
    wide->soundLength=ResampleSfx(wide,2,44100,2,2048,data,0);
    wide->soundChannels=2; wide->inMemory=1;
    ms+=51;
    S_Base_StartLocalSound(2,1);
    S_Base_AddLoopingSound(5,(vec3_t){20,3,0},vec3_origin,2);
    S_Base_Respatialize(0,origin,axis,0);
    volume.value=0.05f; block(3000); block(3000);
    return 0;
}
