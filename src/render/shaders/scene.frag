#version 450
layout(set=0,binding=0) uniform sampler2D picture;
layout(location=0) in vec2 uv;
layout(location=1) in float light;
layout(location=0) out vec4 color;
void main() {
    vec4 texel = texture(picture,uv);
    color = vec4(texel.rgb * light,texel.a);
}
