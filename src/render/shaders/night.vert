#version 450
layout(push_constant) uniform View {
    vec4 forward;
    vec4 right;
    vec4 down;
    vec4 window;
};
layout(location=0) out vec2 uv;
layout(location=1) out vec3 ray;
void main() {
    vec2 xy = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
    uv = window.xy + xy * window.zw;
    vec2 ndc = xy * 2. - 1.;
    ray = forward.xyz + right.xyz * ndc.x + down.xyz * ndc.y;
    gl_Position = vec4(ndc, 0., 1.);
}
