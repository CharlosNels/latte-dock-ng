#version 440

// Liquid-glass surface for the dock background (Modern dock style).
//
// Ported from the reference "LiquidGlassOnQML" shader that was used to tune the
// dock look. The reference refracts a texture of the scene behind the glass:
// it displaces the sampled backdrop along the surface normal near the rim. A
// dock is its own Wayland window and is never handed the backdrop the
// compositor blurred behind it, so that displacement has nothing to sample.
// The frosted backdrop keeps coming from blur-behind and the tint from the fill
// underneath, and this shader contributes the part of the reference that is
// pure lighting: the directional glow, the glow edge mask, the brightness bias,
// the grain and a thin lens band on the silhouette.
//
// Reference parameter -> uniform, with the values taken from the tuned panel:
//
//   角度      -> glowAngle    light direction (radians)
//   发光模式  -> glowPattern  0 = banded, 1/2 = radial/directional mix
//   Pow因子   -> powFactor    silhouette lens falloff
//   因子      -> factor       silhouette lens strength
//   噪点      -> noise        grain amplitude
//   发光宽度  -> glowWeight   glow strength
//   发光偏置  -> glowBias     surface brightness bias, -1..1
//   发光边缘0 -> glowEdge0    glow band outer edge
//   发光边缘1 -> glowEdge1    glow band inner edge
//   发光聚焦  -> glowFocus    radial <-> directional balance
//   发光颜色  -> glowColorRGBA
//
// The reference lays its shape out in a normalised [-1,1] box, which is a disc
// only because its items are square. A dock is a long bar: a normalised box
// would stretch the corners with the aspect ratio and squeeze the whole rim
// treatment into a fraction of a pixel on the short axis, so the shape, the
// corner radius and the rim distance are all computed in pixels here.
//
// qt_TexCoord0 is item-local UV (0..1) with y growing downwards.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4  qt_Matrix;
    float qt_Opacity;
    vec2  size;         // surface size in px
    float radius;       // corner radius in px
    float roundness;    // superellipse exponent; 2 = circular corners
    float factor;       // silhouette lens strength
    float powFactor;    // silhouette lens falloff
    float noise;        // grain amplitude
    float glowAngle;    // light direction in radians
    float glowPattern;  // 0 = banded, otherwise radial/directional mix
    float glowWeight;   // glow strength
    float glowBias;     // surface brightness bias, -1..1
    float glowEdge0;    // glow band outer edge
    float glowEdge1;    // glow band inner edge
    float glowFocus;    // radial <-> directional balance
    float glowColorR;
    float glowColorG;
    float glowColorB;
    float glowColorA;
};

// Squircle / rounded-box SDF with analytic gradient. Returns vec3(d, nx, ny)
// where (nx, ny) is the unit outward normal and d is normalised by the gradient
// magnitude so the unit-gradient distance stays exact at the 45 degree corner
// apex - otherwise the anti-aliasing feather and the lens band visibly widen at
// the corners. Straight edges and the interior take fast paths that skip pow().
vec3 sceneSDFAndNormal(vec2 p) {
    vec2 b = size * 0.5;
    float n = max(roundness, 2.0);
    float r = clamp(radius, 0.0, min(b.x, b.y));

    vec2 q = abs(p) - b + vec2(r);
    float qx = max(q.x, 0.0);
    float qy = max(q.y, 0.0);

    float d;
    vec2 nrm;

    if (qx <= 0.0 && qy <= 0.0) {
        // Interior: the nearest silhouette is the straight edge.
        d = max(q.x, q.y) - r;
        nrm = q.x >= q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0);
    } else if (qx == 0.0) {
        d = qy - r;
        nrm = vec2(0.0, 1.0);
    } else if (qy == 0.0) {
        d = qx - r;
        nrm = vec2(1.0, 0.0);
    } else {
        // Corner wedge: both qx, qy > 0.
        float qxn = pow(qx, n);
        float qyn = pow(qy, n);
        float arc = pow(qxn + qyn, 1.0 / n);
        float gx = pow(qx / arc, n - 1.0);
        float gy = pow(qy / arc, n - 1.0);
        float gradLen = sqrt(gx * gx + gy * gy);
        d = (arc - r) / max(gradLen, 1e-3);
        nrm = vec2(gx, gy) / max(gradLen, 1e-3);
    }

    // q uses abs(p); flip the normal back to original-space signs.
    nrm *= sign(p + vec2(1e-20));
    return vec3(d, nrm);
}

float rand(vec2 co) {
    return fract(sin(dot(co, vec2(12.9898, 78.233))) * 43758.5453);
}

// Glow band along the silhouette, as a function of the normalised rim distance
// (0 at the silhouette, 1 at the end of the short axis). The reference calls
// smoothstep() with edge0 > edge1, which the GLSL spec leaves undefined; both
// orders are spelled out so a band can be expressed either way round.
float edgeRamp(float depth, float edge0, float edge1) {
    return edge0 >= edge1 ? 1.0 - smoothstep(edge1, edge0, depth)
                          : smoothstep(edge0, edge1, depth);
}

void main() {
    vec2 p = (qt_TexCoord0 - vec2(0.5)) * size;
    vec3 dn = sceneSDFAndNormal(p);
    float d = dn.x;
    vec2 nrm = dn.yz;

    // Silhouette mask, ~1px feather centred on the geometric edge. The fill
    // underneath is a rounded rectangle, so the corners outside it must stay
    // fully transparent instead of carrying the lens and the glow.
    float mask = 1.0 - smoothstep(-0.5, 0.5, d);
    if (mask <= 0.0) {
        fragColor = vec4(0.0);
        return;
    }

    // Radial coordinate of the reference, which is the distance to the
    // silhouette normalised by half the short side: 0 at the rim and 1 on the
    // centre line. On the reference's square disc this equals its distance from
    // the centre; on a bar only this form keeps the glow band and the edge mask
    // overlapping instead of parking the glow hundreds of pixels away from the
    // rim it is supposed to sit on.
    float dist = clamp(-d / max(min(size.x, size.y) * 0.5, 1.0), 0.0, 2.0);

    // Directional term from the local surface normal: on a bar the reference's
    // "direction away from the centre" is constant along the length, so the lit
    // edge would not follow the light at all.
    vec2 lightDir = vec2(cos(glowAngle), sin(glowAngle));
    float directional = dot(nrm, lightDir) * 0.5 + 0.5;
    float glow = glowPattern < 0.5 ? sin(dist * 10.0 + glowAngle) * 0.5 + 0.5
                                   : mix(1.0 - dist, directional, glowFocus);
    float glowA = clamp(glow, 0.0, 1.0) * glowWeight
                  * clamp(edgeRamp(dist, glowEdge0, glowEdge1), 0.0, 1.0);

    // Premultiplied accumulator. Each layer is composited "over" the previous
    // one, so a layer can both add light (glow, lens) and take it away (bias) in
    // the same pass.
    //
    // Grain is purely additive (alpha 0) because the reference adds it to the
    // backdrop's colour without touching the backdrop's alpha.
    vec4 acc = vec4(vec3((rand(gl_FragCoord.xy * 1e-3) - 0.5) * noise), 0.0);

    // Brightness bias. The reference multiplies the refracted backdrop by
    // (1 + bias) at constant alpha; a window cannot multiply what is behind it,
    // so the same gain is expressed as a black or white veil.
    float bias = clamp(glowBias, -1.0, 1.0);
    float biasA = abs(bias);
    vec3 biasCol = bias < 0.0 ? vec3(0.0) : vec3(1.0);
    acc = vec4(biasCol * biasA, biasA) + acc * (1.0 - biasA);

    // Silhouette lens: the reference compresses the backdrop into a band this
    // wide when the refracted ray grazes the edge. Without a backdrop the band
    // is lit instead, which is what reads as the thickness of the slab.
    float lens = clamp(factor, 0.0, 1.0)
                 * pow(clamp(1.0 - dist, 0.0, 1.0), max(powFactor, 1.0));
    acc = vec4(vec3(lens), lens) + acc * (1.0 - lens);

    // Glow. The reference scales the glow colour by its own alpha, so the colour
    // alpha is a second strength control on top of glowWeight.
    float g = clamp(glowA * glowColorA, 0.0, 1.0);
    acc = vec4(vec3(glowColorR, glowColorG, glowColorB) * g, g) + acc * (1.0 - g);

    fragColor = vec4(acc.rgb * mask, acc.a * mask) * qt_Opacity;
}
