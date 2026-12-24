#version 450
layout(set=0,binding=0) uniform sampler2D base;
layout(location=0) in vec2 uv;
layout(location=1) in vec4 color;
layout(location=2) flat in uint test;
layout(location=0) out vec4 out_color;
void main() {
    vec4 c = texture(base,uv)*color;
    if ((test==1u && c.a<=0.0) || (test==2u && c.a>=0.5) || (test==4u && c.a<0.5)) discard;
    out_color=c;
}
