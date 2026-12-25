// SPDX-License-Identifier: GPL-2.0-or-later
// Fixed submissions matching jobs.odin. All resources come from the
// installed game through the real renderer's registration functions.
static void axis(vec3_t *a,float yaw) {
    float r=yaw*(float)(M_PI/180),c=cosf(r),s=sinf(r);
    VectorSet(a[0],c,s,0);
    VectorSet(a[1],-s,c,0);
    VectorSet(a[2],0,0,1);
}
static void fixed_model(refEntity_t *e,const char *name,const char *skin,
                        float x,float y,float z,float yaw) {
    e->hModel=gl.RegisterModel(name);
    if(skin) e->customSkin=gl.RegisterSkin(skin);
    if(!e->hModel || (skin && !e->customSkin)) exit(6);
    VectorSet(e->origin,x,y,z);
    VectorCopy(e->origin,e->oldorigin);
    axis(e->axis,yaw);
}
static void attach(refEntity_t *p,refEntity_t *e,const char *key) {
    orientation_t tag;
    if(!gl.LerpTag(&tag,p->hModel,0,0,0,key)) exit(7);
    for(int i=0;i<3;i++) {
        e->origin[i]=p->origin[i]+p->axis[0][i]*tag.origin[0]+p->axis[1][i]*tag.origin[1]+p->axis[2][i]*tag.origin[2];
        for(int k=0;k<3;k++)
            e->axis[k][i]=p->axis[0][i]*tag.axis[k][0]+p->axis[1][i]*tag.axis[k][1]+p->axis[2][i]*tag.axis[k][2];
    }
    VectorCopy(e->origin,e->oldorigin);
}
static void fixed_scene(const char *job,refdef_t *r) {
    refEntity_t e[4]={0};
    int n=0;
    if(!strcmp(job,"weapon")) {
        fixed_model(e,"models/weapons2/machinegun/machinegun.md3",NULL,2102,70,610,180);
        fixed_model(e+1,"models/weapons2/machinegun/machinegun_flash.md3",NULL,0,0,0,0);
        attach(e,e+1,"tag_flash");
        for(int i=0;i<2;i++) {
            e[i].renderfx=RF_DEPTHHACK|RF_FIRST_PERSON|RF_NOSHADOW;
            gl.AddRefEntityToScene(e+i);
        }
        gl.AddLightToScene(e[1].origin,200,1,1,0);
        return;
    }
    if(!strcmp(job,"fog")) {
        fixed_model(e,"models/powerups/armor/armor_yel.md3",NULL,
                    r->vieworg[0]-80,r->vieworg[1],r->vieworg[2]-10,45);
        gl.AddRefEntityToScene(e);
        return;
    }
    if(!strcmp(job,"metal") || !strcmp(job,"lava") || !strcmp(job,"curve")) return;
    if(!strcmp(job,"world") || !strcmp(job,"sky") || !strcmp(job,"flare")) return;
    int lit=!strcmp(job,"lit");
    if(!lit) {
        axis(r->viewaxis,180);
        VectorSet(r->vieworg,2112,64,616);
    }
    if(lit || !strcmp(job,"player")) {
        vec3_t pos={2032,64,606};
        if(lit && sscanf(getenv("VIEW_PLAYER"),"%f %f %f",pos,pos+1,pos+2)!=3) exit(8);
        const char *part[]={"lower","upper","head"};
        for(int i=0;i<3;i++) {
            char name[64],skin[64];
            snprintf(name,sizeof name,"models/players/sarge/%s.md3",part[i]);
            snprintf(skin,sizeof skin,"models/players/sarge/%s_default.skin",part[i]);
            fixed_model(&e[i],name,skin,pos[0],pos[1],pos[2],lit?110:25);
        }
        fixed_model(&e[3],"models/weapons2/machinegun/machinegun.md3",NULL,0,0,0,0);
        attach(e,e+1,"tag_torso");attach(e+1,e+2,"tag_head");attach(e+1,e+3,"tag_weapon");
        n=4;
        if(lit) {
            vec3_t light={pos[0]+48,pos[1]+40,pos[2]+96};
            for(int i=0;i<n;i++) {
                e[i].renderfx|=RF_SHADOW_PLANE;
                e[i].shadowPlane=pos[2]-23;
            }
            gl.AddLightToScene(light,180,1,0.7f,0.3f);
#ifdef VIEW_HD
            if(host.Cvar_VariableIntegerValue("cg_shadows")==1) {
                polyVert_t v[4]={0};
                for(int i=0;i<4;i++) {
                    v[i].st[0]=(i==1 || i==2); v[i].st[1]=(i>=2);
                    VectorSet(v[i].xyz,pos[0]+(v[i].st[0]-0.5f)*48,pos[1]+(v[i].st[1]-0.5f)*48,pos[2]-23.9f);
                    memset(v[i].modulate,207,4);
                }
                gl.AddPolyToScene(gl.RegisterShader("markShadow"),4,v,1);
            }
#endif
        }
    } else if(!strcmp(job,"items")) {
        const char *path[]={"models/powerups/armor/armor_yel.md3","models/weapons2/rocketl/rocketl.md3",
                            "models/powerups/health/medium_cross.md3"};
        for(int i=0;i<3;i++) fixed_model(e+i,path[i],NULL,2032,24+40*i,616,45);
        n=3;
    } else if(!strcmp(job,"menu")) {
        fixed_model(e,"models/mapobjects/banner/banner5.md3",NULL,300,0,-32,180+5*sinf(0.275f));
        qhandle_t bg=gl.RegisterShaderNoMip("menuback");
        gl.SetColor(NULL);
        gl.DrawStretchPic(0,0,W,H,0,0,1,1,bg);
        r->rdflags=RDF_NOWORLDMODEL;
        r->x=80;r->width=800;r->height=150;
        VectorClear(r->vieworg);
        axis(r->viewaxis,0);
        r->fov_x=60;r->fov_y=19.6875;
        n=1;
    } else {
        int mirror=!strcmp(job,"mirror");
        VectorSet(r->vieworg,-1152,mirror?-1240:-1760,56);
        axis(r->viewaxis,-90);
        e->reType=RT_PORTALSURFACE;
        VectorSet(e->origin,-1152,mirror?-1316:-1816,mirror?56:48);
        if(mirror) {VectorCopy(e->origin,e->oldorigin);}
        else {VectorSet(e->oldorigin,188,-376,72);}
        axis(e->axis,45);
        n=1;
    }
    for(int i=0;i<n;i++) gl.AddRefEntityToScene(&e[i]);
#ifdef VIEW_HD
    if(lit) {
        qhandle_t quad=gl.RegisterShader("powerups/quad");
        if(!quad) exit(9);
        for(int i=0;i<n;i++) {
            e[i].customShader=quad;
            e[i].renderfx=RF_NOSHADOW;
            gl.AddRefEntityToScene(e+i);
        }
    }
#endif
}
