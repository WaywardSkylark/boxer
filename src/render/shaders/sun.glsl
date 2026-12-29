// Specialized away on frames without local light.
layout(constant_id=1) const bool pulses = false;
struct Pulse { vec4 origin, colour, planes[6]; };
layout(set=1,binding=0,std140) uniform Sun {
    mat4 clip;
    vec4 direction, warmth, sky, ground, shade;
    vec4 feet[36];
    vec4 lamps[8];
    Pulse lights[2];
} sun;
layout(set=1,binding=1) uniform sampler2D shadowMap;
layout(location=3) in vec3 world;
layout(location=4) in vec3 normal;
layout(location=5) flat in float beam;
vec3 pulse_light(vec3 base) {
    vec3 sum=vec3(0.);
    for (int i=0;i<2;i++) {
        vec3 d=world-sun.lights[i].origin.xyz;
        float fall=1.-dot(d,d)*sun.lights[i].origin.w;
        if (fall<=0. || sun.lights[i].origin.w==0.) continue;
        for (int j=0;j<int(sun.lights[i].colour.w);j++)
            if (dot(vec4(world,1.),sun.lights[i].planes[j])<0.) fall=0.;
        sum+=sun.lights[i].colour.rgb*(fall*fall);
    }
    return base*sum;
}
// Nearest sampling is sufficient even on devices without filtered depth.
// Gather returns lower left, lower right, upper right, upper left.
float visibility(bool part) {
    if (sun.direction.w==0.) return 1.;
    vec3 p=(sun.clip*vec4(world,1.)).xyz;
    float edge=max(abs(p.x),abs(p.y));
    if (edge>=1. || p.z<0. || p.z>=1.) return 1.;
    vec2 uv=p.xy*.5+.5;
    vec2 texel=1./vec2(textureSize(shadowMap,0));
    vec2 f=fract(uv/texel-.5);
    vec4 depth=vec4(p.z-.0006);
    float seen;
    if (part || sun.shade.w>0.) {
        // Bilinear interpolation of a 3x3 tent, for narrow limbs and long toy shadows.
        vec4 x=vec4(1.-f.x,2.-f.x,1.+f.x,f.x)*.25;
        vec4 y=vec4(1.-f.y,2.-f.y,1.+f.y,f.y)*.25;
        seen=dot(x.xyyx*y.yyxx,step(depth,textureGather(shadowMap,uv-texel)))
            +dot(x.zwwz*y.yyxx,step(depth,textureGather(shadowMap,uv+texel*vec2(1,-1))))
            +dot(x.xyyx*y.wwzz,step(depth,textureGather(shadowMap,uv+texel*vec2(-1,1))))
            +dot(x.zwwz*y.wwzz,step(depth,textureGather(shadowMap,uv+texel)));
    } else {
        vec4 pass=step(depth,textureGather(shadowMap,uv));
        vec2 rows=mix(pass.wx,pass.zy,f.x);
        seen=mix(rows.x,rows.y,f.y);
    }
    return mix(seen,1.,smoothstep(.8,1.,edge));
}
// Only the actual receiver is shaded. A plane test keeps the mark
// off vertical edges and off lower terrain beyond a ledge.
float contact() {
    float shade=0.;
    for (int i=0; i<int(sun.warmth.w)*3; i+=3) {
        vec4 p=sun.feet[i];
        vec3 d=world-p.xyz;
        if (dot(d,d)>1024.) continue;
        vec4 n=sun.feet[i+1], x=sun.feet[i+2];
        vec2 q=vec2(dot(d,x.xyz)*x.w,dot(d,cross(n.xyz,x.xyz))*n.w);
        float plane=1.-smoothstep(.35,1.5,abs(dot(d,n.xyz)));
        shade=max(shade,p.w*plane*(1.-smoothstep(.03,1.,dot(q,q))));
    }
    return 1.-.50*shade;
}
vec3 light_surface(vec3 base) {
    bool part=dot(normal,normal)>.01;
    float seen=visibility(part);
    if (!part) return base*contact()*mix(sun.shade.rgb,vec3(1.),seen);
    vec3 n=normalize(normal);
    float d=dot(n,sun.direction.xyz);
    vec3 fill=mix(sun.ground.rgb,sun.sky.rgb,n.z*.5+.5);
    float ramp=.40*smoothstep(-.08,.16,d)+.35*smoothstep(.23,.49,d)+.25*smoothstep(.65,.9,d);
    return base*(fill+seen*beam*ramp*sun.warmth.rgb);
}
