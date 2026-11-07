// Aqua — the water.
// A 2D incompressible fluid on a grid ("stable fluids", Stam 1999): advect, add forces,
// keep vorticity, make the velocity divergence-free with a pressure solve.
// Grid coordinates: x right, y DOWN (same as the screen), units are cells; velocity is cells/second.

#include <metal_stdlib>
using namespace metal;

struct SimParams {
    float2 gridSize;
    float dt;
    float time;
    float vorticity;
    float buoyancy;
    float velocityKeep;
    float dyeKeep;
    float heatKeep;
    float scentKeep;
};

struct Splat {
    float2 pos;     // cells
    float2 force;   // cells / second, added as velocity
    float3 color;   // dye added
    float radius;   // cells
    float heat;     // warmth added
    float scent;    // food smell added
};

constexpr sampler gridSampler(coord::pixel, filter::linear, address::clamp_to_edge);

static inline bool inside(int2 c, int2 size) {
    return c.x >= 0 && c.y >= 0 && c.x < size.x && c.y < size.y;
}

// Velocity next to a wall: the wall reflects the normal component (no flow through the glass).
static inline float2 velAt(texture2d<float, access::read> v, int2 c, int2 size, float2 centre) {
    if (inside(c, size)) return v.read(uint2(c)).xy;
    return -centre;
}

// Scalar next to a wall: zero (for curl) or the centre value (for pressure: no jump at the glass).
static inline float scalarAt(texture2d<float, access::read> t, int2 c, int2 size, float outside) {
    return inside(c, size) ? t.read(uint2(c)).x : outside;
}

// MARK: - Advection (semi-Lagrangian, second-order backtrace)

kernel void advect(texture2d<float, access::sample> velocity [[texture(0)]],
                   texture2d<float, access::sample> source   [[texture(1)]],
                   texture2d<float, access::write>  dest     [[texture(2)]],
                   constant SimParams& p [[buffer(0)]],
                   constant float& keep  [[buffer(1)]],
                   uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dest.get_width() || gid.y >= dest.get_height()) return;
    float2 pos = float2(gid) + 0.5;
    float2 v1 = velocity.sample(gridSampler, pos).xy;
    float2 mid = pos - 0.5 * p.dt * v1;
    float2 v2 = velocity.sample(gridSampler, mid).xy;
    float2 back = pos - p.dt * v2;
    dest.write(source.sample(gridSampler, back) * keep, gid);
}

// MARK: - Forces: touches, warmth rising, the filter's outflow

kernel void addForces(texture2d<float, access::read>  velIn   [[texture(0)]],
                      texture2d<float, access::read>  heat    [[texture(1)]],
                      texture2d<float, access::write> velOut  [[texture(2)]],
                      constant SimParams& p        [[buffer(0)]],
                      constant Splat* splats       [[buffer(1)]],
                      constant uint& splatCount    [[buffer(2)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= velOut.get_width() || gid.y >= velOut.get_height()) return;
    float2 pos = float2(gid) + 0.5;
    float2 v = velIn.read(gid).xy;

    // Warm water is lighter: it rises (y is down, so up is negative).
    v.y -= p.dt * p.buoyancy * heat.read(gid).x;

    for (uint i = 0; i < splatCount; i++) {
        float2 d = pos - splats[i].pos;
        float r2 = splats[i].radius * splats[i].radius;
        float d2 = dot(d, d);
        if (d2 > 12.0 * r2) continue;   // e^-12: nothing reaches this far
        float w = exp(-d2 / r2);
        v += splats[i].force * w;
    }
    velOut.write(float4(v, 0, 0), gid);
}

kernel void addDyeAndHeat(texture2d<float, access::read>  dyeIn   [[texture(0)]],
                          texture2d<float, access::write> dyeOut  [[texture(1)]],
                          texture2d<float, access::read>  heatIn  [[texture(2)]],
                          texture2d<float, access::write> heatOut [[texture(3)]],
                          constant SimParams& p     [[buffer(0)]],
                          constant Splat* splats    [[buffer(1)]],
                          constant uint& splatCount [[buffer(2)]],
                          uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dyeOut.get_width() || gid.y >= dyeOut.get_height()) return;
    float2 pos = float2(gid) + 0.5;
    float4 dye = dyeIn.read(gid);
    // The warmth texture also carries food scent in .y. Scent lingers longer than warmth and
    // spreads a little on its own (diffusion), so it fades smoothly with distance.
    float2 hs = heatIn.read(gid).xy;
    int2 c = int2(gid), size = int2(heatIn.get_width(), heatIn.get_height());
    float around = 0;
    for (int k = 0; k < 4; k++) {
        int2 n = c + int2(k == 0 ? 1 : k == 1 ? -1 : 0, k == 2 ? 1 : k == 3 ? -1 : 0);
        around += inside(n, size) ? heatIn.read(uint2(n)).y : hs.y;
    }
    float h = hs.x * p.heatKeep;
    float scent = mix(hs.y, around * 0.25, 0.2) * p.scentKeep;
    for (uint i = 0; i < splatCount; i++) {
        float2 d = pos - splats[i].pos;
        float r2 = splats[i].radius * splats[i].radius;
        float d2 = dot(d, d);
        if (d2 > 12.0 * r2) continue;
        float w = exp(-d2 / r2);
        dye.rgb += splats[i].color * w;
        h += splats[i].heat * w;
        scent += splats[i].scent * w;
    }
    dyeOut.write(min(dye, float4(3.0)), gid);
    heatOut.write(float4(h, min(scent, 4.0), 0, 0), gid);
}

// MARK: - Vorticity confinement (gives back the small swirls the grid smears out)

kernel void curl(texture2d<float, access::read>  vel [[texture(0)]],
                 texture2d<float, access::write> out [[texture(1)]],
                 uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(vel.get_width(), vel.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
    int2 c = int2(gid);
    float2 vc = vel.read(gid).xy;
    float2 l = velAt(vel, c + int2(-1, 0), size, vc);
    float2 r = velAt(vel, c + int2( 1, 0), size, vc);
    float2 t = velAt(vel, c + int2( 0,-1), size, vc);
    float2 b = velAt(vel, c + int2( 0, 1), size, vc);
    float w = 0.5 * ((r.y - l.y) - (b.x - t.x));
    out.write(float4(w, 0, 0, 0), gid);
}

kernel void vorticityForce(texture2d<float, access::read>  velIn  [[texture(0)]],
                           texture2d<float, access::read>  curlT  [[texture(1)]],
                           texture2d<float, access::write> velOut [[texture(2)]],
                           constant SimParams& p [[buffer(0)]],
                           uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(velIn.get_width(), velIn.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
    int2 c = int2(gid);
    float wl = abs(scalarAt(curlT, c + int2(-1, 0), size, 0)), wr = abs(scalarAt(curlT, c + int2(1, 0), size, 0));
    float wt = abs(scalarAt(curlT, c + int2(0, -1), size, 0)), wb = abs(scalarAt(curlT, c + int2(0, 1), size, 0));
    float wc = curlT.read(gid).x;
    float2 n = float2(wr - wl, wb - wt) * 0.5;
    n /= (length(n) + 1e-5);
    float2 f = p.vorticity * float2(n.y, -n.x) * wc;
    float2 v = velIn.read(gid).xy + p.dt * f;
    velOut.write(float4(v, 0, 0), gid);
}

// MARK: - Pressure projection (water doesn't compress)

kernel void divergence(texture2d<float, access::read>  vel [[texture(0)]],
                       texture2d<float, access::write> out [[texture(1)]],
                       uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(vel.get_width(), vel.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
    int2 c = int2(gid);
    float2 vc = vel.read(gid).xy;
    float2 l = velAt(vel, c + int2(-1, 0), size, vc);
    float2 r = velAt(vel, c + int2( 1, 0), size, vc);
    float2 t = velAt(vel, c + int2( 0,-1), size, vc);
    float2 b = velAt(vel, c + int2( 0, 1), size, vc);
    out.write(float4(0.5 * ((r.x - l.x) + (b.y - t.y)), 0, 0, 0), gid);
}

kernel void jacobi(texture2d<float, access::read>  pIn  [[texture(0)]],
                   texture2d<float, access::read>  div  [[texture(1)]],
                   texture2d<float, access::write> pOut [[texture(2)]],
                   uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(pIn.get_width(), pIn.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
    int2 c = int2(gid);
    float pc = pIn.read(gid).x;
    float sum = scalarAt(pIn, c + int2(-1, 0), size, pc) + scalarAt(pIn, c + int2(1, 0), size, pc)
              + scalarAt(pIn, c + int2(0, -1), size, pc) + scalarAt(pIn, c + int2(0, 1), size, pc);
    pOut.write(float4((sum - div.read(gid).x) * 0.25, 0, 0, 0), gid);
}

kernel void subtractGradient(texture2d<float, access::read>  pT     [[texture(0)]],
                             texture2d<float, access::read>  velIn  [[texture(1)]],
                             texture2d<float, access::write> velOut [[texture(2)]],
                             uint2 gid [[thread_position_in_grid]]) {
    int2 size = int2(pT.get_width(), pT.get_height());
    if (int(gid.x) >= size.x || int(gid.y) >= size.y) return;
    int2 c = int2(gid);
    float pc = pT.read(gid).x;
    float2 grad = 0.5 * float2(scalarAt(pT, c + int2(1, 0), size, pc) - scalarAt(pT, c + int2(-1, 0), size, pc),
                               scalarAt(pT, c + int2(0, 1), size, pc) - scalarAt(pT, c + int2(0, -1), size, pc));
    float2 v = velIn.read(gid).xy - grad;
    // The glass: nothing flows through the walls.
    if (c.x == 0 || c.x == size.x - 1) v.x = 0;
    if (c.y == 0 || c.y == size.y - 1) v.y = 0;
    velOut.write(float4(v, 0, 0), gid);
}

// MARK: - Specks drifting in the water (they show the flow)

static inline float2 hash2(uint n, float t) {
    uint s = n * 747796405u + uint(t * 1000.0) * 2891336453u;
    s ^= s >> 16; s *= 0x7feb352du; s ^= s >> 15; s *= 0x846ca68bu; s ^= s >> 16;
    uint s2 = s * 1664525u + 1013904223u;
    return float2(float(s & 0xffffu), float(s2 & 0xffffu)) / 65535.0;
}

kernel void moveSpecks(device float2* specks [[buffer(0)]],
                       constant SimParams& p [[buffer(1)]],
                       constant uint& count  [[buffer(2)]],
                       texture2d<float, access::sample> vel [[texture(0)]],
                       uint id [[thread_position_in_grid]]) {
    if (id >= count) return;
    float2 pos = specks[id];
    float2 v1 = vel.sample(gridSampler, pos).xy;
    float2 v2 = vel.sample(gridSampler, pos + 0.5 * p.dt * v1).xy;
    pos += p.dt * v2;
    pos += (hash2(id, p.time) - 0.5) * 0.12;          // a little Brownian drift
    pos.y += p.dt * 0.6;                              // and they slowly settle
    if (pos.y > p.gridSize.y - 1.0) {                 // settled ones are stirred back up somewhere
        pos = hash2(id + 17u, p.time) * (p.gridSize - 2.0) + 1.0;
    }
    specks[id] = clamp(pos, float2(0.5), p.gridSize - 0.5);
}

// MARK: - Drawing

struct VOut {
    float4 position [[position]];
    float2 uv;
};

vertex VOut fullscreenVertex(uint vid [[vertex_id]]) {
    float2 pos = float2((vid << 1) & 2, vid & 2);
    VOut o;
    o.position = float4(pos * 2.0 - 1.0, 0, 1);
    o.uv = float2(pos.x, 1.0 - pos.y);
    return o;
}

fragment float4 waterFragment(VOut in [[stage_in]],
                              texture2d<float> dye  [[texture(0)]],
                              texture2d<float> heat [[texture(1)]],
                              texture2d<float> vel  [[texture(2)]],
                              constant SimParams& p [[buffer(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 uv = in.uv;
    float depth = uv.y;

    // Light from above: bright near the surface, dark at the bottom.
    float3 shallow = float3(0.13, 0.50, 0.58);
    float3 deep    = float3(0.008, 0.045, 0.09);
    float3 col = mix(shallow, deep, smoothstep(0.0, 1.05, depth));

    // Shafts of light, bent a little by the current.
    float2 v = vel.sample(s, uv).xy;
    float x = uv.x + depth * 0.22 + v.x * 0.0004;
    float rays = (0.5 + 0.5 * sin(x * 21.0 + p.time * 0.45)) * (0.5 + 0.5 * sin(x * 37.0 - p.time * 0.7 + 1.3));
    rays = pow(rays, 3.0) * exp(-depth * 2.6) * 0.32;
    col += rays * float3(0.75, 0.95, 1.0);

    // Surface shimmer.
    col += exp(-depth * 60.0) * 0.18 * (0.6 + 0.4 * sin(uv.x * 90.0 + p.time * 2.0));

    // Dye: colour carried by the water.
    float3 d = dye.sample(s, uv).rgb;
    col = col * (1.0 - clamp(dot(d, float3(0.25)), 0.0, 0.55)) + d * 0.85;

    // Warm water glows faintly; food scent tints it a faint green.
    float2 hs = heat.sample(s, uv).xy;
    col += float3(0.22, 0.07, 0.0) * clamp(hs.x * 0.12, 0.0, 0.4);
    col += float3(0.03, 0.10, 0.02) * clamp(log2(1.0 + hs.y * 40.0) * 0.18, 0.0, 0.6);

    // Glass vignette.
    float2 c = uv - 0.5;
    col *= 1.0 - dot(c * float2(1.4, 0.9), c * float2(1.4, 0.9)) * 0.55;
    return float4(col, 1.0);
}

struct SpeckOut {
    float4 position [[position]];
    float size [[point_size]];
    float alpha;
};

vertex SpeckOut speckVertex(uint vid [[vertex_id]],
                            const device float2* specks [[buffer(0)]],
                            constant SimParams& p [[buffer(1)]],
                            constant float& pointSize [[buffer(2)]]) {
    float2 g = specks[vid] / p.gridSize;
    SpeckOut o;
    o.position = float4(g.x * 2.0 - 1.0, 1.0 - g.y * 2.0, 0, 1);
    o.size = pointSize * (0.6 + 0.8 * fract(float(vid) * 0.618));
    o.alpha = (0.18 + 0.3 * fract(float(vid) * 0.381)) * (1.0 - 0.6 * g.y);
    return o;
}

fragment float4 speckFragment(SpeckOut in [[stage_in]], float2 pc [[point_coord]]) {
    float r = length(pc - 0.5) * 2.0;
    float a = in.alpha * smoothstep(1.0, 0.2, r);
    return float4(float3(0.85, 0.97, 1.0) * a, a);
}

// MARK: - The swimmer

// What the water is like at each point the CPU asks about (body nodes, nostrils, food):
// velocity in .xy, warmth in .z, food scent in .w.
kernel void sampleWater(const device float2* points [[buffer(0)]],
                        device float4* out          [[buffer(1)]],
                        constant uint& count        [[buffer(2)]],
                        texture2d<float, access::sample> vel  [[texture(0)]],
                        texture2d<float, access::sample> heat [[texture(1)]],
                        uint id [[thread_position_in_grid]]) {
    if (id >= count) return;
    out[id] = float4(vel.sample(gridSampler, points[id]).xy, heat.sample(gridSampler, points[id]).xy);
}

// MARK: - Food

struct FoodOut {
    float4 position [[position]];
    float size [[point_size]];
};

vertex FoodOut foodVertex(uint vid [[vertex_id]],
                          const device float2* food [[buffer(0)]],
                          constant SimParams& p [[buffer(1)]],
                          constant float& pointSize [[buffer(2)]]) {
    float2 g = food[vid] / p.gridSize;
    FoodOut o;
    o.position = float4(g.x * 2.0 - 1.0, 1.0 - g.y * 2.0, 0, 1);
    o.size = pointSize;
    return o;
}

fragment float4 foodFragment(FoodOut in [[stage_in]], float2 pc [[point_coord]]) {
    float r = length(pc - 0.5) * 2.0;
    float core = smoothstep(0.55, 0.35, r);
    float glow = smoothstep(1.0, 0.3, r) * 0.35;
    float3 col = mix(float3(0.75, 0.9, 0.35), float3(0.45, 0.32, 0.12), core);
    float a = max(core, glow);
    return float4(col * a, a);
}

struct BodyOut {
    float4 position [[position]];
    float side;   // -1 one edge, +1 the other
    float along;  // 0 head, 1 tail
};

// Each vertex: x, y in cells; side; along.
vertex BodyOut bodyVertex(uint vid [[vertex_id]],
                          const device float4* strip [[buffer(0)]],
                          constant SimParams& p [[buffer(1)]]) {
    float4 v = strip[vid];
    float2 g = v.xy / p.gridSize;
    BodyOut o;
    o.position = float4(g.x * 2.0 - 1.0, 1.0 - g.y * 2.0, 0, 1);
    o.side = v.z;
    o.along = v.w;
    return o;
}

fragment float4 bodyFragment(BodyOut in [[stage_in]],
                             constant float4& tint [[buffer(0)]]) {
    float s = abs(in.side);
    float a = in.along;
    // The back takes the family's colour, the flanks are paler, a darker line runs down the
    // spine. A hungry creature (tint.w near 0) fades toward grey.
    float3 back  = mix(float3(0.55, 0.55, 0.58), tint.rgb * 0.85 + 0.1, 0.35 + 0.65 * tint.w);
    float3 flank = mix(back, float3(1.0, 0.95, 0.88), 0.6);
    float3 col = mix(back, flank, smoothstep(0.15, 0.95, s));
    col *= 1.0 - 0.25 * exp(-s * s * 60.0);
    col *= 0.78 + 0.22 * smoothstep(0.0, 0.25, a);           // head a little darker
    // Eyes.
    float eye = length(float2((a - 0.075) / 0.028, (s - 0.52) / 0.24));
    col = mix(col, float3(0.04, 0.03, 0.05), smoothstep(1.0, 0.75, eye));
    // Fins are thin: the tail fin lets light through.
    float fin = smoothstep(0.76, 0.86, a);
    col = mix(col, mix(back, float3(1.0), 0.3), fin * 0.5);
    float alpha = mix(0.96, 0.62, fin) * smoothstep(1.0, 0.82, s);   // soft edges
    return float4(col * alpha, alpha);
}
