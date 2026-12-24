// SPDX-License-Identifier: GPL-2.0-or-later
#include "cl_input.c"
clientActive_t cl;
clientStatic_t cls;
vm_t *uivm,*cgvm;
int com_frameTime;
#define SETTING(name,n) static cvar_t v_##name={.value=n,.integer=(int)n}; cvar_t *name=&v_##name
SETTING(cl_debugMove,0);
void SCR_DebugGraph(float value) { abort(); }
SETTING(cl_freelook,1); SETTING(cl_sensitivity,5); SETTING(cl_mouseAccel,0);
SETTING(cl_mouseAccelStyle,0); SETTING(cl_mouseAccelOffset,5); SETTING(cl_showMouseRate,0);
SETTING(m_pitch,.022f); SETTING(m_yaw,.022f); SETTING(m_forward,.25f);
SETTING(m_side,.25f); SETTING(m_filter,0);
SETTING(j_pitch,.022f); SETTING(j_yaw,-.022f); SETTING(j_forward,-.25f);
SETTING(j_side,.25f); SETTING(j_up,.5f);
SETTING(j_pitch_axis,3); SETTING(j_yaw_axis,2); SETTING(j_forward_axis,1);
SETTING(j_side_axis,0); SETTING(j_up_axis,4);
void Com_Printf(const char *fmt,...) {}
void Com_Error(int code,const char *fmt,...) { abort(); }
intptr_t VM_Call(vm_t *vm,int num,...) { abort(); }
static char arg[3][32];
char *Cmd_Argv(int i) { return arg[i]; }

static void event(kbutton_t *b,int key,int down,int t) {
    sprintf(arg[1],"%d",key);
    sprintf(arg[2],"%d",t);
    if (down) IN_KeyDown(b); else IN_KeyUp(b);
    anykeydown+=down ? 1 : -1;
}

int main(void) {
    for(int k=0;k<MAX_KEYS;k++) {
        char *name=Key_KeynumToString(k);
        printf("key\t%d\t%s %d\n",k,name,Key_StringToKeynum(name));
    }
    cvar_t turn={.value=140},speed={.value=1.5f},run={0};
    cl_yawspeed=cl_pitchspeed=&turn;
    cl_anglespeedkey=&speed;
    cl_run=&run;
    kbutton_t *buttons[]={&in_forward,&in_forward,&in_back,&in_up,&in_down,&in_left,&in_right,
        &in_moveleft,&in_moveright,&in_strafe,&in_speed,&in_lookup,&in_lookdown,&in_buttons[0],&in_buttons[14]};
    int held[15]={0};
    for(int i=0;i<1024;i++) {
        int delta=i%37==0 ? 290 : 8+i%23;
        int b=i%15;
        held[b]^=1;
        event(buttons[b],'a'+b,held[b],com_frameTime+3);
        if(i%7==1) {
            event(&in_buttons[2],'z',1,com_frameTime+4);
            event(&in_buttons[2],'z',0,com_frameTime+5);
        }
        cl_run->integer=i/35%2;
        m_filter->integer=i/41%2;
        m_pitch->value=i/57%2 ? -.022f : .022f;
        cl_freelook->integer=i/61%2;
        in_mlooking=i/51%2;
        cl_mouseAccel->value=i/80%3;
        cl_mouseAccelStyle->integer=i/33%2;
        cl.cgameSensitivity=i%4 ? 1 : .5f;
        cl.cgameUserCmdValue=i%10;
        CL_MouseEvent(i%37-18,i%91==0 ? 1200 : i%31-15,com_frameTime);
        CL_JoystickEvent(i%5,i*37%1200-600,com_frameTime);
        cls.frametime=delta;
        frame_msec=delta>200 ? 200 : delta;
        com_frameTime+=delta;
        cl.serverTime=com_frameTime+700;
        usercmd_t cmd=CL_CreateCmd();
        printf("cmd\t%d\t%d %d %d %d %d %d %d %d %d\n",i,cmd.serverTime,cmd.angles[0],
            cmd.angles[1],cmd.angles[2],cmd.buttons,cmd.weapon,cmd.forwardmove,cmd.rightmove,cmd.upmove);
    }
}
