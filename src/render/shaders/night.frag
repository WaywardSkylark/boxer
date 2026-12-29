#version 450
// Low resolution buffers belong to one view. Clamp the *source* footprint
// as well so no part of the other view (including its HUD) leaks in.
layout(location=0) in vec2 uv;
layout(location=1) in vec3 ray;
layout(location=0) out vec4 result;
layout(push_constant) uniform Params {
    layout(offset=68) float gain;
    float zScale;
    float zOffset;
    vec4 a;
    vec4 b;
    vec4 rect;
};
#ifdef AIR
struct Beam { vec4 source, axis; };
layout(std140,set=3,binding=0) uniform Beams { Beam lights[8]; };
#ifdef MULTI
layout(set=3,binding=1) uniform sampler2DMS src;
#else
layout(set=3,binding=1) uniform sampler2D src;
#endif
#else
layout(set=0,binding=0) uniform sampler2D src;
#endif
#ifdef BRIGHT
vec3 bright(vec2 st) {
    vec3 c = texture(src,clamp(st,rect.xy,rect.zw)).rgb * zScale;
    float peak = max(c.r,max(c.g,c.b));
    // Soft knee. Preserve saturated flashes even when luminance is low.
    return c*c * smoothstep(.77,1.,peak) * mix(.25,1.,smoothstep(.62,.95,c.g+c.b*.25));
}
void main() {
    vec2 d=1./textureSize(src,0);
    result=vec4(.25*gain*(bright(uv+d)+bright(uv-d)+bright(uv+vec2(d.x,-d.y))+bright(uv+vec2(-d.x,d.y))),1.);
}
#elif defined(BLUR)
vec3 tap(vec2 p) {
    return texture(src,clamp(uv+p*rect.xy,rect.zw,a.xy)).rgb;
}
vec3 ring(vec2 d) {
    return tap(d)+tap(-d)+tap(vec2(d.y,-d.x))+tap(vec2(-d.y,d.x));
}
void main() {
    vec3 halo = .12*ring(vec2(1.,1.))+.08*ring(vec2(3.,.5))+.05*ring(vec2(3.,3.));
    result=vec4(halo*vec3(.76,.54,.39),1.);
}
#elif defined(AIR)
void main() {
#ifdef MULTI
    float depth=texelFetch(src,ivec2(uv*textureSize(src)),0).r;
#else
    float depth=texture(src,uv).r;
#endif
    float farZ=clamp(zOffset/(depth-zScale),0.,64000.);
    float len=length(ray);
    float dist=farZ*len;
    vec3 dir=ray/len;
    vec3 light=vec3(0.);
    float transmission=1.;
    if (gain>0.) {
        // A low violet layer collects in the well below the field.
        float altitude=a.z+dir.z*min(dist,3600.)*.6;
        float low=1.-smoothstep(-320.,450.,altitude);
        float haze=1.-exp2(-gain*dist*(.00009+.00021*low));
        // Leave nearby play surfaces clear. Keep the far-field extinction.
        haze *= smoothstep(1280.,2200.,dist);
        vec3 tint=mix(vec3(.027,.021,.035),vec3(.11,.09,.14),low);
        light=tint*(haze*b.w);
        transmission=1.-haze;
    }
    for (int i=0; i<int(a.w); ++i) {
        Beam lamp=lights[i];
        // Closest approach between the view ray and the finite light axis.
        // Approximate the lit chord by a Gaussian, truncated at scene depth.
        vec3 source=lamp.source.xyz-a.xyz;
        vec3 axis=lamp.axis.xyz;
        float along=dot(dir,axis);
        float slant=1.-along*along;
        float sin2=max(.015,slant);
        // Looking along the axis every point is as near: lean to the middle of the beam.
        float at=clamp((along*dot(dir,source)-dot(source,axis)+.0075*lamp.axis.w)/(slant+.015),0.,lamp.axis.w);
        vec3 centre=source+axis*at;
        float t=dot(centre,dir);
        float width=94.+at*lamp.source.w;
        float extent=width*inversesqrt(sin2);
        vec3 delta=centre-dir*t;
        float fall=exp2(-2.2*dot(delta,delta)/(width*width));
        float vis=smoothstep(-extent,extent,dist-t)*smoothstep(-extent,extent,t);
        float weight=fall*vis*exp2(-4.2*at/lamp.axis.w-.00036*max(0.,t));
        // Keep the original per-light UNORM rounding.
        light += roundEven(vec3(1.,.53,.22)*(255.*b.x*weight))/255.;
    }
    result=vec4(light,transmission);
}
#elif defined(EXPOSE)
void main() { result=vec4(gain); }
#else
void main() {
    vec4 fog=texture(src,clamp(uv,rect.xy,rect.zw));
    result=vec4(fog.rgb,gain*fog.a);
}
#endif
