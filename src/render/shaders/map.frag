#version 450
layout(set=0,binding=0) uniform sampler2D base;
layout(set=1,binding=0) uniform sampler2D lightmaps;
layout(location=0) in vec2 uv;
layout(location=1) in vec2 lm;
layout(location=2) in vec3 color;
layout(location=0) out vec4 out_color;
void main() {
    vec3 light = lm.x < 0 ? color : textureLod(lightmaps,lm,0).rgb;
    out_color = vec4(texture(base,uv).rgb * light,1);
}
