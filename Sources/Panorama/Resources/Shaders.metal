#include <metal_stdlib>
using namespace metal;

struct Frame {
    float4x4 viewProj, prevViewProj;     // camera-relative
    float4 camHi, camLo, camDelta;
    float4 right, up, fwd;               // right/up scaled by tan(fov/2)
    float4 res;                          // px, 1/px
    float4 p0;                           // focalPx, birth, smallest radius drawn (px), exposure
    float4 p1;                           // time, frame, -, spotlight (0..1)
    float4 p2;                           // -, -, bloom, warp
    uint4 sel;                           // spotlighted node range lo, hi
};
constexpr sampler noiseS(filter::linear, mip_filter::linear, address::repeat);
constexpr sampler linS(filter::linear, address::clamp_to_edge);

static float hash11(float p) { p = fract(p * .1031); p *= p + 33.33; p *= p + p; return fract(p); }
static float hash12(float2 p) { float3 q = fract(float3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
static float ign(float2 p) { return fract(52.9829189 * fract(dot(p, float2(0.06711056, 0.00583715)))); }

// ───────────────────────── Tileable 3D noise ─────────────────────────
static float3 h33(int3 c, int per, int seed) {
    c = ((c % per) + per) % per;
    uint3 v = uint3(c) * uint3(1597334673u, 3812015801u, 2798796415u) + uint(seed) * 2654435769u;
    uint h = v.x ^ v.y ^ v.z; h ^= h >> 15; h *= 2246822519u; h ^= h >> 13;
    uint3 r = uint3(h * 1664525u, h * 22695477u + 1u, h * 3266489917u + 7u); r ^= r >> 16;
    return float3(r) / 4294967295.0;
}
static float perlin(float3 p, int per, int seed) {
    int3 i = int3(floor(p)); float3 f = fract(p), u = f * f * f * (f * (f * 6 - 15) + 10);
    float n[8];
    for (int k = 0; k < 8; k++) { int3 o = int3(k & 1, (k >> 1) & 1, k >> 2); n[k] = dot(normalize(h33(i + o, per, seed) * 2 - 1 + 1e-4), f - float3(o)); }
    return mix(mix(mix(n[0], n[1], u.x), mix(n[2], n[3], u.x), u.y), mix(mix(n[4], n[5], u.x), mix(n[6], n[7], u.x), u.y), u.z);
}
static float worley(float3 p, int per, int seed) {
    int3 i = int3(floor(p)); float3 f = fract(p); float d = 9;
    for (int z = -1; z <= 1; z++) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int3 o = int3(x, y, z); float3 q = float3(o) + h33(i + o, per, seed) - f; d = min(d, dot(q, q));
    }
    return sqrt(d);
}
kernel void noiseGen(texture3d<float, access::write> out [[texture(0)]], uint3 id [[thread_position_in_grid]]) {
    float3 p = (float3(id) + .5) / float(out.get_width());
    float fbm = 0, rid = 0, fine = 0, a = .5, s = 0;
    for (int o = 0; o < 4; o++) { int f = 4 << o; float n = perlin(p * f, f, o); fbm += a * n; float r = 1 - abs(perlin(p * f, f, o + 20)) * 2.2; rid += a * r * r; s += a; a *= .52; }
    a = .5; for (int o = 0; o < 3; o++) { int f = 10 << o; fine += a * perlin(p * f, f, o + 40); a *= .5; }
    float w = worley(p * 12, 12, 60) * .65 + worley(p * 24, 24, 61) * .35;
    out.write(float4(saturate(.5 + fbm * .95), saturate(rid / s), saturate(.5 + fine * .95), saturate(w)), id);
}

// ───────────────────────── Backdrop ─────────────────────────
struct FS { float4 pos [[position]]; float2 uv; };
vertex FS fsV(uint v [[vertex_id]]) { float2 p = float2((v << 1) & 2, v & 2); FS o; o.pos = float4(p * 2 - 1, 0, 1); o.uv = float2(p.x, 1 - p.y); return o; }

fragment float4 skyF(FS in [[stage_in]], constant Frame &F [[buffer(0)]], texture3d<float> N [[texture(0)]]) {
    float2 q = float2(in.uv.x * 2 - 1, 1 - in.uv.y * 2); float3 d = normalize(F.fwd.xyz + F.right.xyz * q.x + F.up.xyz * q.y);
    float a = N.sample(noiseS, d * .55 + .2, level(2)).x, b = N.sample(noiseS, d * 1.7 + .6, level(1)).y;
    float neb = smoothstep(.42, .85, a) * (.4 + .8 * b);
    return float4(float3(.0026, .0034, .0062) + mix(float3(.006, .012, .034), float3(.026, .010, .032), b) * neb, 1);
}
struct BG { packed_float3 d; float e; packed_float3 c; float g; };   // g>0: galaxy size in px at 1400p
struct BV { float4 pos [[position]]; float size [[point_size]]; float3 col [[flat]]; float2 g [[flat]]; };
vertex BV bgV(uint vid [[vertex_id]], constant BG *S [[buffer(1)]], constant Frame &F [[buffer(0)]]) {
    BG s = S[vid]; BV o; o.pos = F.viewProj * float4(float3(s.d) * 1e5, 1); float sc = max(F.res.y / 1400, .75);
    o.size = s.g > 0 ? s.g * sc * 2 : 5 * sc; o.g = float2(s.g, hash11(float(vid)));
    if (o.pos.w <= 0) { o.pos = float4(2, 2, 2, 1); o.col = 0; return o; }
    o.col = float3(s.c) * s.e * .55; return o;
}
fragment float4 bgF(BV in [[stage_in]], float2 pc [[point_coord]], constant Frame &F [[buffer(0)]]) {
    float2 p = pc * 2 - 1; float sc = max(F.res.y / 1400, .75);
    if (in.g.x <= 0) { float2 q = (pc - .5) * 5 * sc; return float4(in.col * exp(-dot(q, q) / (2 * .5 * sc * sc)), 0); }
    float a = in.g.y * 6.28, c = cos(a), s = sin(a); p = float2(p.x * c - p.y * s, (p.x * s + p.y * c) * (1.3 + 4 * hash11(in.g.y * 91)));
    float r = length(p), th = atan2(p.y, p.x); float arm = .75 + .25 * cos(2 * th - 7 * log(r + .08));
    float w = saturate(1 - dot(pc * 2 - 1, pc * 2 - 1));
    return float4(in.col * (exp(-r * 13) * 1.4 + exp(-r * 4.2) * .5 * arm) * w, 0);
}

// ───────────────────────── Files ─────────────────────────
/// One shading for every size, so a file looks the same as it grows from a dot to a world.
static float3 shade(float3 base, float ndl, float mu, float grain) {
    float lit = .07 + 1.10 * pow(saturate(ndl * .60 + .40), 1.9);
    return base * lit * (.70 + .30 * mu) * grain * .80 + mix(base, float3(1), .35) * pow(1 - mu, 3.0) * .22 * (.35 + lit) + pow(saturate(ndl), 18.0) * .10;
}
struct Hero { float4 c; float4 col; float4 m; };    // camera-relative centre+radius; colour+dim; seed, alpha, hover, supernova
struct HV { float4 pos [[position]]; float3 ray; uint id [[flat]]; };
vertex HV heroV(uint v [[vertex_id]], uint i [[instance_id]], constant Hero *H [[buffer(1)]], constant Frame &F [[buffer(0)]]) {
    Hero h = H[i]; HV o; o.id = i; float2 q = float2(v & 1, v >> 1) * 2 - 1;
    float3 w = normalize(h.c.xyz), a = normalize(cross(w, abs(w.z) < .9 ? float3(0, 0, 1) : float3(1, 0, 0))), b = cross(w, a);
    float d = length(h.c.xyz), px = h.c.w / d * F.p0.x, R = h.c.w * (h.m.w > 0 ? 6 : 1.22 + 3 / px), e = R * d / sqrt(max(d * d - min(R * R, d * d * .96), 1e-12));
    o.ray = h.c.xyz + (a * q.x + b * q.y) * e; o.pos = F.viewProj * float4(o.ray, 1); return o;
}
struct HO { float4 col [[color(0)]]; float depth [[depth(any)]]; };
fragment HO heroF(HV in [[stage_in]], constant Hero *H [[buffer(1)]], constant Frame &F [[buffer(0)]], texture3d<float> N [[texture(0)]]) {
    Hero h = H[in.id]; HO o; float3 rd = normalize(in.ray), oc = h.c.xyz; float R = h.c.w, b = dot(oc, rd); float3 pc = rd * b - oc; float l = length(pc), q = l / R, w = fwidth(q);
    float4 cc = F.viewProj * float4(oc, 1); o.depth = cc.z / cc.w; float3 base = h.col.rgb * h.col.a;
    if (h.m.w > 0) {   // farewell of a deleted file
        float t = h.m.w, ring = t * 5.5, k = exp(-pow((q - ring) / (.10 + .5 * t), 2.0)) * (1 - t) * (1 - t); o.col = float4((base + .5) * (k * 1.6 + exp(-q * q * 2) * pow(1 - t, 6.0) * 5), 0); return o;
    }
    float cover = smoothstep(w * .7, -w * .7, q - 1), halo = exp(-max(q - 1, 0.0) * 14) * .16 * saturate(1 - (q - 1) / .2) * (1 - cover);
    if (cover + halo < .003) discard_fragment();
    float mu = sqrt(max(0.0, 1 - min(q, 1.0) * min(q, 1.0))); float3 n = normalize(pc / R * min(1.0, 1 / max(q, 1e-4)) - rd * mu);
    float3 L = normalize(-.424 * normalize(F.right.xyz) + .566 * normalize(F.up.xyz) - .707 * normalize(F.fwd.xyz));
    float px = R / length(oc) * F.p0.x, lod = max(0.0, log2(128 * .55 / max(px, 1.0)) + 1);
    float3 s = float3(n.x, n.y * 1.0, n.z * 2.6) * .16 + h.m.x * 7; float g = N.sample(noiseS, s, level(lod)).x, g2 = N.sample(noiseS, s * 3.1 + g * .25, level(lod + 1)).z;
    float grain = 1 + ((g - .5) * .55 + (g2 - .5) * .40) * smoothstep(9.0, 40.0, px);      // faint cloud bands: texture, never noise over the label
    bool folder = h.m.z > 1.5; float hot = folder ? h.m.z - 2 : h.m.z, body = cover; float3 c;
    if (folder) {   // a glass bubble: bright rim, clear middle, something inside
        float rim = pow(1 - mu, 2.2); c = base * (.10 + .10 * grain * saturate(dot(n, L) + .4) + rim * .95) + pow(saturate(dot(n, L)), 30.0) * .16; body *= .55 + .4 * rim;
    } else c = shade(base, dot(n, L), mu, grain);
    c *= 1 + .35 * hot; o.col = float4(c * cover + base * halo, body) * h.m.y; if (cover < .5) o.depth = 0; return o;
}

// ───────────────────────── Lines ─────────────────────────
struct LineV { packed_float3 a; float w; packed_float3 b; float gap; float4 col; };   // camera-relative, w px
struct LO { float4 pos [[position]]; float4 col [[flat]]; float2 q; float2 len [[flat]]; };
vertex LO lineV(uint v [[vertex_id]], uint i [[instance_id]], constant LineV *L [[buffer(1)]], constant Frame &F [[buffer(0)]]) {
    LineV l = L[i]; LO o; float4 a = F.viewProj * float4(float3(l.a), 1), b = F.viewProj * float4(float3(l.b), 1); const float nz = 1e-3;
    o.col = l.col; o.q = 0; o.len = 0;
    if (a.w < nz && b.w < nz) { o.pos = float4(2, 2, 2, 1); return o; }
    if (a.w < nz) a = mix(b, a, (b.w - nz) / (b.w - a.w)); if (b.w < nz) b = mix(a, b, (a.w - nz) / (a.w - b.w));
    float2 hs = F.res.xy * .5, pa = a.xy / a.w * hs, pb = b.xy / b.w * hs, d = pb - pa; float len = length(d); d = len > 1e-4 ? d / len : float2(1, 0);
    float sc = max(F.res.y / 1400, .75), hw = l.w * sc + 1.5, s = (v & 1) ? 1 : -1; bool end = v >> 1;
    float2 p = (end ? pb + d * hw : pa - d * hw) + float2(-d.y, d.x) * hw * s; float4 c = end ? b : a;
    o.q = float2(end ? len + hw : -hw, hw * s); o.len = float2(len, l.gap * sc);
    o.pos = float4(p / hs, c.z / c.w, 1); return o;
}
fragment float4 lineF(LO in [[stage_in]], constant Frame &F [[buffer(0)]]) {
    float sc = max(F.res.y / 1400, .75), g = min(in.len.y, in.len.x * .32);
    float e = min(in.q.x, in.len.x - in.q.x), a = g > 0 ? smoothstep(g * .5, g + 6 * sc, e) : 1;
    float w = in.col.a * sc, cap = max(0.0, -e); a *= exp(-(in.q.y * in.q.y + cap * cap) / (2 * w * w));
    return float4(in.col.rgb * a, 0);
}

// ───────────────────────── Swan ─────────────────────────
struct BirdV { packed_float3 p; float u; packed_float3 n; float t; float4 tint; };
struct BO { float4 pos [[position]]; float3 rel [[centroid_perspective]]; float3 n [[centroid_perspective]]; float2 ut [[centroid_perspective]]; float4 tint [[centroid_perspective]]; };
vertex BO birdV(uint v [[vertex_id]], constant BirdV *B [[buffer(1)]], constant Frame &F [[buffer(0)]]) {
    BirdV b = B[v]; BO o; o.rel = float3(b.p); o.pos = F.viewProj * float4(o.rel, 1); o.n = float3(b.n); o.ut = float2(b.u, b.t); o.tint = b.tint; return o;
}
struct Glow { float4 dir, col, air; };
/// Light on plumage: the glow of the centre, a cool sky above, the colour of the nearest sphere, and whatever shines through.
static float3 plume(float3 alb, float3 N, float3 V, float3 pos, float thin, float ao, constant Frame &F, constant Glow &G) {
    float3 core = -F.camHi.xyz; float dist = length(core); float3 Lk = normalize(core / max(dist, 1e-3) * .55 + float3(0, 0, .62) - normalize(F.fwd.xyz) * .22 - normalize(F.right.xyz) * .62);
    float3 key = mix(float3(1.0, .84, .66), float3(.88, .92, 1.0), saturate(dist / 1100)); key = mix(key, mix(float3(1), G.air.rgb, .35), G.air.w);
    float ndl = dot(N, Lk), up = N.z * .5 + .5; float3 sky = mix(float3(.060, .066, .10), float3(.32, .36, .47), up); sky = mix(sky, sky * .6 + G.air.rgb * (.10 + .16 * up), G.air.w);
    float3 c = alb * (key * pow(saturate(ndl * .86 + .14), 1.5) * 1.02 * mix(.30, 1.0, ao) + sky * ao * .62);
    c += alb * key * pow(saturate(-ndl * .8 + .2), 1.4) * thin * .42;                                                    // through the vane
    c += alb * G.col.rgb * pow(saturate(dot(N, G.dir.xyz) * .6 + .4), 2.0) * .52 * ao + alb * G.col.rgb * saturate(dot(-N, G.dir.xyz)) * thin * .35;
    float rim = pow(1 - saturate(dot(N, V)), 3.5); c += (key * .30 * saturate(ndl + .5) + sky * .45 + G.col.rgb * .25) * rim * (.35 + .65 * ao) * .6;
    return c;
}
fragment float4 birdF(BO in [[stage_in]], constant Frame &F [[buffer(0)]], constant Glow &G [[buffer(1)]]) {
    float3 V = -normalize(in.rel), N = normalize(in.n); if (dot(N, V) < 0) N = -N;
    if (in.tint.w > .5) {   // bill, eye and bare skin: smooth and a little wet
        float3 Lk = normalize(-normalize(F.camHi.xyz + 1e-3) * .55 + float3(0, 0, .62) - normalize(F.fwd.xyz) * .22 - normalize(F.right.xyz) * .62), H = normalize(Lk + V); float gl = in.tint.w > 1.5 ? 90 : 34;
        return float4(plume(in.tint.rgb, N, V, in.rel, 0, 1, F, G) + pow(saturate(dot(N, H)), gl) * (in.tint.w > 1.5 ? .9 : .30), 1);
    }
    // Down: soft strands along the body
    float a = in.ut.x * 220, y = in.ut.y * 420, s = hash12(floor(float2(a, y * .12 + a * .3))) - .5, fine = saturate(1.4 - max(fwidth(a), fwidth(y * .12)));
    return float4(plume(in.tint.rgb * (1 + s * .16 * fine), N, V, in.rel, .1, .66 + .3 * s * fine, F, G), 1);
}

// Each feather is a blade of 9 × 4 cells: arched, bent by the air, trembling at the tip.
struct Feather { float4 root, tip, side, col, form; };
struct FO { float4 pos [[position]]; float3 rel [[centroid_perspective]]; float3 n [[centroid_perspective]]; float2 ut [[centroid_perspective]]; float3 side [[flat]]; float3 axis [[flat]]; float4 col [[flat]]; float4 k [[flat]]; };
vertex FO featherV(uint v [[vertex_id]], uint i [[instance_id]], constant Feather *B [[buffer(1)]], constant Frame &F [[buffer(0)]]) {
    Feather f = B[i]; const uint2 cn[6] = {{0,0},{1,0},{0,1},{0,1},{1,0},{1,1}}; uint q = v / 6; uint2 g = uint2(q % 4, q / 4) + cn[v % 6];
    float u = float(g.x) * .5 - 1, t = float(g.y) / 9, seed = f.side.w, T = F.p1.x; float3 ax = f.tip.xyz - f.root.xyz; float len = length(ax); float3 A = ax / len, S = f.side.xyz, n = cross(S, A);
    float ph = T * (8 + seed * 7) + seed * 40, fl = (sin(ph - t * 3.5) + .55 * sin(ph * 2.37 + u * 1.7 - t * 6)) * t * t * f.form.y, tw = sin(ph * .83 + 1.3) * f.form.y * 2.2 * t;
    float w = f.root.w * (1 + f.form.x * u), bend = f.tip.w * 4 * t * (1 - t) + f.form.z * t * t + fl * len;
    FO o; o.rel = f.root.xyz + ax * t + n * (bend - u * u * w * (f.col.w > 1.5 ? .12 : .28) + u * tw * w) + S * u * w + S * sin(ph * .61) * f.form.y * .4 * len * t * t;
    float slope = (f.tip.w * 4 * (1 - 2 * t) + 2 * f.form.z * t) / len; o.n = normalize(n - A * slope + S * (u * (f.col.w > 1.5 ? .22 : f.col.w > .5 ? .42 : .60) - tw)); o.ut = float2(u, t); o.side = S; o.axis = A; o.col = f.col; o.k = float4(seed, f.form.x, f.form.w, len / max(f.root.w, 1e-6));
    o.pos = F.viewProj * float4(o.rel, 1); return o;
}
fragment float4 featherF(FO in [[stage_in]], constant Frame &F [[buffer(0)]], constant Glow &G [[buffer(1)]]) {
    float u = in.ut.x, t = in.ut.y, au = abs(u), kind = in.col.w, seed = in.k.x, sg = u < 0 ? -1.0 : 1.0; float du = fwidth(u), dt = fwidth(t);
    // Outline
    float tipAt = kind < .5 ? .87 : kind < 1.5 ? .70 : .52, tip = t > tipAt ? sqrt(max(0.0, 1 - pow((t - tipAt) / (1 - tipAt), kind < .5 ? 2.4 : 2.0))) : 1;
    float h = tip * mix(kind < .5 ? .42 : .75, 1.0, smoothstep(0.0, .30, t)); h *= 1 - in.k.z * smoothstep(.42, .62, t) * (sg * in.k.y < 0 ? .75 : .35);
    // Barbs leave the shaft at an angle; here and there the vane has come apart along one of them
    float ph = (t - au * .16 * 6 / in.k.w) * in.k.w * 5.5, cell = floor(ph / 5 + seed * 9), r = hash12(float2(cell + sg * 17, seed * 311)), fr = fract(ph / 5 + seed * 9); if (kind < .5 && r > .74) h *= 1 - (.16 + .30 * hash11(r * 91)) * (1 - smoothstep(0.0, .22, fr)) * smoothstep(.2, .4, t);
    float barb = ph * 6, bw = fwidth(barb), fine = saturate(1.3 - bw * .6), ragged = (hash12(float2(floor(barb), seed * 97 + sg)) - .5) * (kind < .5 ? .10 : kind < 1.5 ? .20 : .38) * saturate(1.5 - bw * .35);
    float edge = h + ragged * smoothstep(.1, .5, t) * h - au, a = saturate(edge / max(du, 1e-4) + .5); if (kind > .5) a *= saturate(edge / (kind < 1.5 ? .10 : .34));
    if (a < .02) discard_fragment();
    float3 V = -normalize(in.rel), N = normalize(in.n); bool under = dot(N, V) < 0; if (under) N = -N;
    float3 B = normalize(in.side * sg * .80 + in.axis * .60);
    float shaft = exp(-u * u / (.0060 * (1.15 - t) * (kind < .5 ? 1 : .35) + du * du * .3)) * saturate(.12 / max(du, 1e-3)) * (kind < .5 ? 1 : kind < 1.5 ? .45 : 0);
    N = normalize(N + in.side * sg * .16 * (1 - au) + (B * cos(barb * 6.283) * .10) * fine);
    // Covered by the row in front near the root, and darker where it slips under its neighbour
    float ao = mix(kind < .5 ? .22 : kind < 1.5 ? .42 : .78, 1.0, smoothstep(.05, kind < .5 ? .60 : .75, t)) * (1 - (kind < .5 ? .50 : kind < 1.5 ? .30 : .08) * smoothstep(.45, 1.0, au / max(h, .05))); if (under) ao = .35 + .40 * ao;
    float3 alb = in.col.rgb * (1 + (hash11(seed * 53) - .5) * .13) * (1 + (cos(barb * 6.283) * .07 + (hash12(float2(floor(barb), seed * 13)) - .5) * .07) * fine); float cl = ph * .9 + seed * 50, clump = mix(hash12(float2(floor(cl), seed * 71 + sg)), hash12(float2(floor(cl) + 1, seed * 71 + sg)), smoothstep(0.0, 1.0, fract(cl))) - .5; alb *= 1 + clump * (kind < .5 ? .30 : .20) * smoothstep(.05, .5, au) * saturate(1.6 - fwidth(cl)); alb *= 1 - .30 * exp(-pow((au - .16) / .07, 2.0)) * (kind < .5 ? 1 : .3); alb = mix(alb, float3(1.0, .93, .80), shaft * .8);
    float3 c = plume(alb, N, V, in.rel, kind < .5 ? smoothstep(.2, .7, t) * (1 - shaft * .8) : .25, ao, F, G);
    float3 Lk = normalize(-normalize(F.camHi.xyz + 1e-3) * .55 + float3(0, 0, .62) - normalize(F.fwd.xyz) * .22 - normalize(F.right.xyz) * .62), H = normalize(Lk + V); float th = dot(B, H); c += pow(sqrt(max(0.0, 1 - th * th)), 70.0) * .075 * ao * saturate(dot(N, Lk) + .3);      // silky, along the barbs
    c = select(max(c, 0.0), alb * .3, isnan(c)); return float4(c, a);
}

// ───────────────────────── Inside a bubble ─────────────────────────
struct Room { float4 c, col, face; };     // camera-relative centre + radius, colour + presence
static float3 turn(float3 c, float a) { const float3 k = float3(.57735); return max(c * cos(a) + cross(k, c) * sin(a) + k * dot(k, c) * (1 - cos(a)), 0.0); }
static float3 film(float x) { return .5 + .5 * cos(6.2832 * (x + float3(0, .33, .67))); }
struct EO { float4 col [[color(0)]]; float depth [[depth(any)]]; };
fragment EO etherF(FS in [[stage_in]], constant Frame &F [[buffer(0)]], constant Room &R [[buffer(1)]], texture3d<float> N [[texture(0)]]) {
    float2 q = float2(in.uv.x * 2 - 1, 1 - in.uv.y * 2); float3 rd = normalize(F.fwd.xyz + F.right.xyz * q.x + F.up.xyz * q.y); float r = R.c.w, b = dot(R.c.xyz, rd), h = r * r - (dot(R.c.xyz, R.c.xyz) - b * b);
    if (h <= 0) discard_fragment(); h = sqrt(h); float t0 = b - h, t1 = b + h; if (t1 <= 0) discard_fragment(); bool in_ = t0 <= 0; float s = max(t0, 0.0), T = F.p1.x; EO o; o.depth = in_ ? 1 : .001 / max(dot(rd, F.fwd.xyz) * t0, 1e-6);
    float3 hue = R.col.rgb / max(max(R.col.r, max(R.col.g, R.col.b)), .05), cool = turn(hue, -1.25) * .60 + float3(.03, .06, .24), warm = turn(hue, -.40) * .80 + float3(.10, .06, .12);
    // Slow veils of light hanging in the air
    const int M = 9; float dl = (t1 - s) / float(M), j = ign(in.pos.xy + 5.588 * fract(F.p1.y / 64) * 64); float3 col = 0; float tr = 1;
    for (int i = 0; i < M; i++) { float3 p = (rd * (s + dl * (float(i) + j)) - R.c.xyz) / r; float e = 1 - dot(p, p); float3 w = p * .42 + float3(T * .0035, -T * .0022, T * .0015); float4 n = N.sample(noiseS, w, level(1.5)); float4 m = N.sample(noiseS, w * 2.3 + n.xyz * .20 + float3(0, 0, T * .004), level(1.5));
        float veil = pow(saturate(m.y * 1.35 - .28), 2.6) * smoothstep(.34, .66, n.x) * saturate(e * 3), d = veil * dl / r * 1.35; col += tr * d * mix(cool, warm, saturate(n.z * 1.8 - .4)) * (.30 + 1.1 * m.z); tr *= exp(-d * 1.1); }
    // The skin itself: a film as thin as soap, full of moving colours
    float3 n1 = (rd * t1 - R.c.xyz) / r; float mu1 = saturate(dot(rd, n1)); float th = N.sample(noiseS, n1 * .33 + float3(0, T * .006, T * .003), level(1)).x + .4 * N.sample(noiseS, n1 * .9 + T * .004, level(1)).z;
    float3 wall = mix(cool * .022, film(th * 2.6 + .7 * (1 - mu1)) * .16 + cool * .10, pow(1 - mu1, 2.0)) + film(th * 3.1) * .007 + hue * .004; col += tr * wall;
    float alpha = mix(.80, .94, 1 - mu1);
    if (!in_) { float3 n0 = (rd * t0 - R.c.xyz) / r; float mu = saturate(-dot(rd, n0)), rim = pow(1 - mu, 2.4); col = col * .85 + film(th * 2.2 + 1.2 * rim) * rim * .30 + hue * rim * .55; alpha = mix(alpha, 1, rim); }
    o.col = float4(col, alpha) * R.col.w; return o;
}
struct Speck { packed_float3 p; float size; float4 col; };
struct SO { float4 pos [[position]]; float2 q; float3 col [[flat]]; };
vertex SO speckV(uint v [[vertex_id]], uint i [[instance_id]], constant Speck *S [[buffer(1)]], constant Room &R [[buffer(2)]], constant Frame &F [[buffer(0)]]) {
    Speck s = S[i]; float T = F.p1.x, k = float(i) * .7; float3 p = float3(s.p) + s.col.w * .012 * float3(sin(T * .31 + k), sin(T * .27 + k * 1.3), sin(T * .23 + k * 1.7)); float2 q = float2(v & 1, v >> 1) * 2 - 1; float3 c = R.c.xyz + p * R.c.w; float4 cc = F.viewProj * float4(c, 1); SO o; o.q = q;
    if (cc.w <= R.c.w * .0004) { o.pos = float4(2, 2, 2, 1); o.col = 0; return o; }
    float px = s.size * R.c.w / cc.w * F.p0.x * 2.2, lo = 1.5 * max(F.res.y / 1400, .75), sz = clamp(px, lo, 90.0), twinkle = .8 + .2 * sin(T * 1.7 + k * 2.1); o.col = s.col.rgb * R.col.w * twinkle * min(1.0, (px * px) / (lo * lo) * .75 + .25) * smoothstep(90.0, 45.0, px * .7);
    cc.xy += q * sz * F.res.zw * 2 * cc.w * .5; o.pos = cc; return o;
}
fragment float4 speckF(SO in [[stage_in]]) { float d = dot(in.q, in.q); if (d > 1) discard_fragment(); return float4(in.col * (exp(-d * 9) * 1.5 + exp(-d * 3) * .22 * (1 - d)), 0); }
/// The file's own picture, floating upright in the middle.
struct PO { float4 pos [[position]]; float2 uv; float2 q; };
vertex PO holoV(uint v [[vertex_id]], constant Room &R [[buffer(2)]], constant Frame &F [[buffer(0)]]) {
    float2 q = float2(v & 1, v >> 1) * 2 - 1; float asp = R.face.w, H = .36 / max(1.0, asp / 1.35), T = F.p1.x; float3 n = normalize(R.face.xyz), x = normalize(cross(float3(0, 0, 1), n)); float3 p = x * q.x * H * asp + float3(0, 0, 1) * (q.y * H + .012 * sin(T * .6)) + n * .018 * sin(q.x * 2 + T * .8);
    float3 c = R.c.xyz + p * R.c.w; PO o; o.pos = F.viewProj * float4(c, 1); bool behind = dot(-R.c.xyz, n) < 0; o.uv = float2(behind ? 1 - (q.x * .5 + .5) : q.x * .5 + .5, .5 - q.y * .5); o.q = q; return o;
}
fragment float4 holoF(PO in [[stage_in]], constant Frame &F [[buffer(0)]], constant Room &R [[buffer(1)]], texture2d<float> t [[texture(1)]]) {
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge); float4 c = t.sample(s, in.uv); float e = max(abs(in.q.x), abs(in.q.y)), a = smoothstep(1.0, .93, e) * R.col.w * .94;
    return float4(c.rgb * .85 * a + film(in.q.x * .3 + in.q.y * .2 + F.p1.x * .05) * exp(-pow((e - .975) / .02, 2.0)) * .30 * R.col.w, a * max(c.a, .15));
}

// ───────────────────────── Bloom ─────────────────────────
fragment float4 downF(FS in [[stage_in]], texture2d<float> t [[texture(0)]], constant float &first [[buffer(0)]]) {
    float2 h = 1 / float2(t.get_width(), t.get_height()); float3 c = 0; float ws = 0;
    const float2 o[13] = {{0,0},{-1,-1},{1,-1},{-1,1},{1,1},{-2,-2},{0,-2},{2,-2},{-2,0},{2,0},{-2,2},{0,2},{2,2}};
    const float w[13] = {.125,.125,.125,.125,.125,.03125,.0625,.03125,.0625,.0625,.03125,.0625,.03125};
    for (int i = 0; i < 13; i++) {
        float3 s = min(t.sample(linS, in.uv + o[i] * h).rgb, 60.0); float k = w[i];
        if (first > .5) k /= 1 + .25 * max(s.r, max(s.g, s.b));   // Karis weighting: no fireflies when stars cross pixels
        c += s * k; ws += k;
    }
    return float4(c / ws, 1);
}
fragment float4 upF(FS in [[stage_in]], texture2d<float> t [[texture(0)]]) {
    float2 h = 1 / float2(t.get_width(), t.get_height()); float3 c = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) c += t.sample(linS, in.uv + float2(x, y) * h).rgb * float((2 - abs(x)) * (2 - abs(y))) / 16;
    return float4(c, 1);
}
static float3 tonemap(float3 x) {
    // Filmic curve on the peak channel, with highlights desaturating like real film
    float m = max(x.r, max(x.g, x.b)); if (m <= 1e-6) return 0;
    float y = m * (2.51 * m * .62 + .03) / (m * (2.43 * m * .62 + .59) + .14);
    float3 c = x / m; float k = smoothstep(1.0, 9.0, m); c = mix(c, float3(1), k * .72);
    return saturate(c * saturate(y));
}
fragment float4 finalF(FS in [[stage_in]], constant Frame &F [[buffer(0)]], texture2d<float> hdr [[texture(0)]], texture2d<float> bloom [[texture(1)]], texture2d<float> bird [[texture(2)]], constant float &birdOn [[buffer(1)]]) {
    float2 c = in.uv - .5; float r2 = dot(c, c), warp = F.p2.w;
    float3 col;
    if (warp > .01) {   // speed: gentle radial streak and dispersion towards the edge
        col = 0; float amt = warp * r2 * .055;
        for (int i = 0; i < 8; i++) { float k = (float(i) + hash12(in.pos.xy + F.p1.y)) / 8 * amt; float2 u = .5 + c * (1 - k);
            col += float3(hdr.sample(linS, u + c * amt * .05).r, hdr.sample(linS, u).g, hdr.sample(linS, u - c * amt * .05).b); }
        col /= 8;
    } else col = hdr.sample(linS, in.uv).rgb;
    col += bloom.sample(linS, in.uv).rgb * F.p2.z;
    if (birdOn > 0) { float4 b = bird.read(uint2(in.pos.xy)); col = col * (1 - b.a * birdOn) + b.rgb * birdOn; }
    col *= F.p0.w * (1 - r2 * .55);
    col = tonemap(col);
    col = select(1.055 * pow(col, 1 / 2.4) - .055, 12.92 * col, col < .0031308);
    float2 s = in.pos.xy + fract(F.p1.y * .0137) * 400; float n = hash12(s) + hash12(s + 71.3) - 1;
    return float4(col + n / 255.0, 1);
}

// ───────────────────────── Overlay text ─────────────────────────
struct Glyph { float4 rect; float4 uv; float4 col; };    // px
struct GO { float4 pos [[position]]; float2 uv; float4 col [[flat]]; float2 half_ [[flat]]; };
vertex GO textV(uint v [[vertex_id]], uint i [[instance_id]], constant Glyph *G [[buffer(1)]], constant Frame &F [[buffer(0)]]) {
    Glyph g = G[i]; float2 q = float2(v & 1, v >> 1); float2 p = (g.rect.xy + q * g.rect.zw) * F.res.zw; GO o;
    o.pos = float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1); o.uv = mix(g.uv.xy, g.uv.zw, q); o.col = g.col; o.half_ = g.rect.zw * .5; return o;
}
fragment float4 textF(GO in [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
    if (in.uv.x < 0) {   // ring reticle
        float2 p = in.uv + float2(2, 0); p = p * 2 - 1; float r = length(p), w = fwidth(r);
        float a = smoothstep(w * 1.6, w * .4, abs(r - (1 - 2.5 * w))); return float4(in.col.rgb, 1) * a * in.col.a;
    }
    if (in.uv.x > 2.5) {   // pill behind a folder name
        float2 h = in.half_, p = abs((in.uv - float2(3, 0)) * 2 - 1) * h; float r = min(h.y, h.x), d = length(max(p - h + r, 0.0)) - r;
        float a = saturate(.5 - d) * in.col.a; return float4(in.col.rgb * a, a);
    }
    float2 t = atlas.sample(linS, in.uv).rg;             // r = glyph, g = soft shadow
    float a = t.r, s = t.g * .80 * (1 - a); return float4(in.col.rgb * a, a + s) * in.col.a;
}
