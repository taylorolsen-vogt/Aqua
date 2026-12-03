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
    float daylight;   // 0 night .. 1 noon
    float senses;     // 1 = show the warmth, scent and current the swimmers feel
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
    if (pos.y > p.gridSize.y * 0.93) {                // settled (onto the sand) ones are stirred back up somewhere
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

constant float kFloorTop = 0.925;   // the sand starts here, as a fraction of the tank's height

// Caustics: the bright net that sunlight draws after bending through the ripples.
static inline float caustics(float2 uv, float t) {
    float2 q = uv * float2(9.0, 14.0);
    float a = sin(q.x * 1.7 + t * 0.6 + sin(q.y * 1.3 - t * 0.4) * 1.5);
    float b = sin(q.y * 1.9 - t * 0.5 + sin(q.x * 1.1 + t * 0.3) * 1.5);
    float c = sin((q.x + q.y) * 1.2 + t * 0.35);
    float n = 1.0 - abs(a * b + 0.5 * c);
    return pow(clamp(n, 0.0, 1.0), 5.0);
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
    // Night: the water goes deep blue and dim; the light shafts fade first.
    float day = mix(0.22, 1.0, p.daylight);
    col = mix(col * float3(0.45, 0.6, 1.1), col, smoothstep(0.0, 0.7, p.daylight)) * day;

    // Surface shimmer.
    col += exp(-depth * 60.0) * 0.18 * (0.6 + 0.4 * sin(uv.x * 90.0 + p.time * 2.0));

    // A bright line where the water meets the air, rippling a little.
    float ripple = 0.0035 * sin(uv.x * 40.0 + p.time * 1.7) + 0.0025 * sin(uv.x * 83.0 - p.time * 2.6);
    float line = exp(-pow((depth - 0.012 - ripple) * 230.0, 2.0));
    col += line * float3(0.7, 0.95, 1.0) * 0.55;
    col *= 1.0 - 0.25 * smoothstep(0.0, 0.004, 0.012 + ripple - depth);   // the air above is a touch darker

    // Heater bubbles: small beads rising from the warm spot on the floor, wobbling as they go.
    float hx = 0.3 + 0.08 * sin(p.time * 0.21);
    float aspect = p.gridSize.x / p.gridSize.y;
    for (int i = 0; i < 7; i++) {
        float fi = float(i);
        float period = 7.0 + fract(fi * 0.37) * 4.0;
        float ph = fract(p.time / period + fi * 0.173);
        float by = 1.0 - 0.03 - ph * 0.93;
        float bx = hx + (fract(fi * 0.618) - 0.5) * 0.05 + 0.012 * sin(ph * 25.0 + fi * 2.0) * ph
                      + v.x * 0.0;
        float r = 0.0045 + 0.0025 * fract(fi * 0.31);
        float2 dd = float2((uv.x - bx) * aspect, uv.y - by);
        float d2 = length(dd);
        float ring = smoothstep(r, r * 0.7, d2) - smoothstep(r * 0.7, r * 0.4, d2) * 0.7;
        float hl = smoothstep(r * 0.35, 0.0, length(dd - float2(-0.3, -0.3) * r));
        col += (ring * 0.35 + hl * 0.6) * float3(0.8, 0.97, 1.0) * (1.0 - ph * 0.5);
    }

    // Drifting motes: tiny specks of plankton sinking slowly and swaying, catching the light near the top.
    for (int i = 0; i < 18; i++) {
        float fi = float(i);
        float period = 40.0 + fract(fi * 0.731) * 30.0;
        float ph = fract(p.time / period + fi * 0.0917);
        float my = ph * 1.1 - 0.05;
        float mx = fract(fi * 0.6180339 + 0.37) + 0.02 * sin(p.time * 0.3 + fi * 3.1) + 0.01 * sin(p.time * 0.9 + fi);
        float2 dm = float2((uv.x - mx) * aspect, uv.y - my);
        float mr = 0.0014 + 0.0012 * fract(fi * 0.53);
        float tw = 0.6 + 0.4 * sin(p.time * 1.3 + fi * 5.0);
        float lit = (1.0 - clamp(my, 0.0, 1.0) * 0.6) * smoothstep(0.0, 0.05, ph) * smoothstep(1.0, 0.95, ph);
        col += smoothstep(mr * 2.0, 0.0, length(dm)) * float3(0.75, 0.95, 0.9) * 0.35 * tw * lit;
    }

    // Dye: colour carried by the water.
    float3 d = dye.sample(s, uv).rgb;
    col = col * (1.0 - clamp(dot(d, float3(0.25)), 0.0, 0.55)) + d * 0.85;

    // Warm water glows faintly; food scent tints it a faint green.
    float2 hs = heat.sample(s, uv).xy;
    col += float3(0.22, 0.07, 0.0) * clamp(hs.x * 0.12, 0.0, 0.4);
    col += float3(0.03, 0.10, 0.02) * clamp(log2(1.0 + hs.y * 40.0) * 0.18, 0.0, 0.6);

    // The floor: a bed of sand under the water, lit from above, with caustics playing over it
    // and a little way up the water.
    float floorTop = kFloorTop + 0.006 * sin(uv.x * 9.0 + 1.0) + 0.004 * sin(uv.x * 23.0);
    float caus = caustics(uv, p.time);
    col += float3(0.55, 0.85, 0.9) * caus * 0.05 * smoothstep(0.55, floorTop, depth) * (1.0 - smoothstep(floorTop, floorTop + 0.01, depth));
    if (depth > floorTop) {
        float below = (depth - floorTop) / (1.0 - floorTop);
        float2 px = floor(uv * float2(260.0, 520.0));
        float2 g = hash2(uint(px.x) + uint(px.y) * 977u, 0.0);
        float3 sand = mix(float3(0.62, 0.52, 0.36), float3(0.42, 0.34, 0.24), g.x);
        sand = mix(sand, float3(0.78, 0.72, 0.60), step(0.965, g.y) * 0.8);     // pale pebbles
        sand *= 0.35 + 0.65 * (1.0 - below * 0.75);                              // darker toward the glass
        sand *= float3(0.55, 0.80, 0.85);                                        // seen through water
        sand += float3(0.5, 0.8, 0.85) * caus * 0.22 * (1.0 - below * 0.6);
        // A soft, lighter lip where the sand meets the water.
        sand += float3(0.12, 0.14, 0.1) * exp(-below * 40.0);
        col = mix(col, sand, smoothstep(0.0, 0.004, depth - floorTop));
    }

    // A few rounded stones resting on the sand, lit from above, with moss on top and caustics on them.
    {
        float aspect = p.gridSize.x / p.gridSize.y;
        const float3 rock[3] = { float3(0.18, 0.045, 0.060), float3(0.62, 0.030, 0.045), float3(0.86, 0.055, 0.040) };
        for (int i = 0; i < 3; i++) {
            float2 d = float2((uv.x - rock[i].x) * aspect, depth - (floorTop + 0.012));
            float e = length(float2(d.x / (rock[i].y * 1.6), min(d.y, 0.0) / rock[i].z)) ;
            if (e < 1.0 && d.y < 0.004) {
                float h = sqrt(max(0.0, 1.0 - e * e));                              // dome height
                float2 n = normalize(float2(d.x / (rock[i].y * 1.6), min(d.y, 0.0) / rock[i].z) + 1e-4);
                float light = clamp(0.55 + 0.5 * (-n.y) * (1.0 - h * 0.4) - 0.25 * n.x, 0.2, 1.0);
                float grain = hash2(uint(uv.x * 400.0) + uint(depth * 800.0) * 613u, 1.0).x;
                float3 stone = mix(float3(0.30, 0.32, 0.34), float3(0.18, 0.20, 0.22), grain * 0.6 + (1.0 - light) * 0.5);
                stone = mix(stone, float3(0.16, 0.30, 0.18), smoothstep(0.55, 0.9, -n.y) * 0.6);  // moss on top
                stone *= light * float3(0.7, 0.95, 1.05);
                stone += float3(0.5, 0.8, 0.85) * caus * 0.10;
                col = mix(col, stone, smoothstep(1.0, 0.93, e));
            }
        }
    }

    // What the swimmers feel: the scenery dims, and the water shows its warmth (orange),
    // food scent (green, on the same log scale the nostrils use) and current (a pale blue haze).
    if (p.senses > 0.5) {
        float warm = clamp(hs.x, 0.0, 1.0);   // the warmth sense reads the same, capped at 1
        float smell = clamp(log10(1.0 + max(hs.y, 0.0) / 0.0005) / 4.0, 0.0, 1.0);
        float speed = smoothstep(8.0, 60.0, length(v));   // still water stays dark; only real currents show
        float3 feel = col * 0.3;
        feel += float3(1.0, 0.45, 0.1) * warm * 0.8;
        feel += float3(0.25, 0.95, 0.35) * smell * smell * 0.7;
        feel += float3(0.55, 0.7, 1.0) * speed * 0.3;
        col = feel;
    }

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

// A soft red ring around a hunter, so it can be picked out at a glance. It breathes slowly.
fragment float4 haloFragment(FoodOut in [[stage_in]], float2 pc [[point_coord]], constant float& fade [[buffer(0)]]) {
    float r = length(pc - 0.5) * 2.0;
    float ring = smoothstep(0.55, 0.8, r) * smoothstep(1.0, 0.85, r);
    float glow = smoothstep(1.0, 0.2, r) * 0.18;
    float a = max(ring * 0.6, glow) * fade;
    return float4(float3(0.95, 0.2, 0.15) * a, a);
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

struct BodyLook {
    float4 tint;     // rgb family colour, w energy (0 hungry … 1 fed)
    float4 pattern;  // x stripes, y spots, z shimmer, w dorsal height
    float4 accent;   // rgb pattern colour, w time (seconds)
    float4 night;    // x: 0 day .. 1 night
};

static inline float hash1(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

fragment float4 bodyFragment(BodyOut in [[stage_in]],
                             constant BodyLook& look [[buffer(0)]]) {
    float s = abs(in.side);
    float a = in.along;
    float3 tint = look.tint.rgb;
    float energy = look.tint.w;
    // The back takes the family's colour, the flanks are paler, a darker line runs down the
    // spine. A hungry creature (energy near 0) fades toward grey.
    float3 back  = mix(float3(0.55, 0.55, 0.58), tint * 0.85 + 0.1, 0.35 + 0.65 * energy);
    float3 flank = mix(back, float3(1.0, 0.95, 0.88), 0.6);
    float3 col = mix(back, flank, smoothstep(0.15, 0.95, s));
    col *= 1.0 - 0.25 * exp(-s * s * 60.0);
    col *= 0.78 + 0.22 * smoothstep(0.0, 0.25, a);           // head a little darker

    // Patterns, in the genome's accent colour. They stop short of the head and the tail fin.
    float3 ink = mix(float3(0.5), look.accent.rgb, 0.35 + 0.65 * energy) * 0.8;
    float body = smoothstep(0.12, 0.2, a) * (1.0 - smoothstep(0.7, 0.78, a));
    // Stripes: bands across the body, softer toward the belly.
    float band = smoothstep(0.35, 0.65, 0.5 + 0.5 * sin(a * 62.0));
    col = mix(col, ink, look.pattern.x * band * body * 0.7 * (1.0 - 0.5 * s));
    // Spots: a jittered grid of round dots.
    float2 gp = float2(a * 34.0, in.side * 3.2 + 7.0);
    float2 cell = floor(gp);
    float2 f = fract(gp) - 0.5 + 0.22 * (float2(hash1(cell), hash1(cell + 3.1)) - 0.5);
    float dot_ = smoothstep(0.3, 0.2, length(f)) * step(0.35, hash1(cell + 9.7));
    col = mix(col, ink * 0.8, look.pattern.y * dot_ * body * 0.85);
    // Shimmer: a bright sheen that slides along the flanks and glints.
    float sheen = 0.5 + 0.5 * sin(a * 9.0 - look.accent.w * 1.6 + in.side * 1.4);
    sheen = pow(sheen, 5.0) * smoothstep(0.1, 0.6, s) * (1.0 - smoothstep(0.85, 1.0, s));
    col += look.pattern.z * sheen * 0.45 * float3(0.9, 1.0, 1.0) * body;

    // At night the markings glow softly, as if lit from within, with a slow pulse along the body.
    float glow = look.night.x * (0.55 + 0.45 * sin(a * 7.0 - look.accent.w * 1.2));
    float marks = max(look.pattern.x * band, look.pattern.y * dot_) * body;
    col += look.accent.rgb * glow * (0.25 * body + 0.7 * marks) * (0.4 + 0.6 * energy);
    col += tint * look.night.x * 0.12 * exp(-s * s * 6.0);

    // Eyes, each with a bright highlight.
    float2 e = float2((a - 0.075) / 0.028, (s - 0.52) / 0.24);
    float eye = length(e);
    col = mix(col, float3(0.04, 0.03, 0.05), smoothstep(1.0, 0.75, eye));
    float glint = length((e - float2(-0.3, -0.35)) / float2(0.45, 0.4));
    col = mix(col, float3(1.0), smoothstep(1.0, 0.5, glint) * smoothstep(1.1, 0.7, eye));

    // Fins are thin: the tail fin lets light through.
    float fin = smoothstep(0.76, 0.86, a);
    col = mix(col, mix(back, float3(1.0), 0.3), fin * 0.5);
    float alpha = mix(0.96, 0.62, fin) * smoothstep(1.0, 0.82, s);   // soft edges
    return float4(col * alpha, alpha);
}

// MARK: - Plants
// Rooted in the sand. Every point of a leaf feels the water's velocity where it hangs, so the
// leaves lean with a current and swing back: stir the tank and the plants sway.

struct PlantOut {
    float4 position [[position]];
    float t;        // 0 root, 1 tip
    float side;     // -1 / +1 across the leaf
    float3 tint;
};

constant uint kPlantSegments = 14;

vertex PlantOut plantVertex(uint vid [[vertex_id]],
                            uint iid [[instance_id]],
                            const device float4* blades [[buffer(0)]],   // x frac, height frac, width, phase
                            const device float4* tints  [[buffer(1)]],   // rgb, lean
                            constant SimParams& p       [[buffer(2)]],
                            texture2d<float, access::sample> vel [[texture(0)]]) {
    float4 b = blades[iid];
    float4 tn = tints[iid];
    uint seg = vid / 2;
    float side = (vid & 1) ? 1.0 : -1.0;
    float t = float(seg) / float(kPlantSegments);
    float h = b.y * p.gridSize.y;
    float2 base = float2(b.x * p.gridSize.x, (kFloorTop + 0.012) * p.gridSize.y);

    float2 spine = base + float2(tn.w * t * t * h * 0.5, -t * h);
    // One reading per leaf (at its middle) so the whole leaf bends as one smooth curve.
    float2 mid = base + float2(0, -0.5 * h);
    float2 v = vel.sample(gridSampler, clamp(mid, float2(1.0), p.gridSize - 1.0)).xy;
    // Current bends it (soft-limited), plus a slow idle sway of its own.
    float push = v.x * 0.008 * h;
    float bend = (push / (1.0 + abs(push) / (0.45 * h))) + sin(p.time * 0.8 + b.w + t * 2.2) * 0.035 * h;
    spine.x += bend * t * t;
    spine.y += abs(bend) * t * t * 0.25;
    // Vertical flow lifts the tip a touch.
    spine.y -= clamp(-v.y * 0.004 * h, -0.05 * h, 0.05 * h) * t * t;

    float width = b.z * (1.0 - pow(t, 1.6)) * (0.55 + 0.45 * sin(3.14159 * min(1.0, t * 3.0 + 0.1)));
    float2 pos = spine + float2(side * width, 0);
    float2 g = pos / p.gridSize;
    PlantOut o;
    o.position = float4(g.x * 2.0 - 1.0, 1.0 - g.y * 2.0, 0, 1);
    o.t = t;
    o.side = side;
    o.tint = tn.rgb;
    return o;
}

fragment float4 plantFragment(PlantOut in [[stage_in]]) {
    // Dark and cool at the root, brighter and yellower toward the light.
    float3 col = mix(in.tint * 0.35, in.tint * 1.15 + float3(0.04, 0.08, 0.0), smoothstep(0.0, 0.9, in.t));
    col *= 0.85 + 0.15 * abs(in.side);
    // A paler midrib.
    col += float3(0.05, 0.1, 0.04) * exp(-in.side * in.side * 8.0);
    // Seen through water: tinted blue-green, fading a little at the root.
    col = mix(col, col * float3(0.7, 0.95, 1.0), 0.35);
    float a = 0.94 * smoothstep(0.0, 0.08, in.t + 0.06);
    return float4(col * a, a);
}

struct FinOut {
    float4 position [[position]];
    float lift;   // 0 at the body, 1 at the tip
    float along;
};

vertex FinOut finVertex(uint vid [[vertex_id]],
                        const device float4* strip [[buffer(0)]],
                        constant SimParams& p [[buffer(1)]]) {
    float4 v = strip[vid];
    float2 g = v.xy / p.gridSize;
    FinOut o;
    o.position = float4(g.x * 2.0 - 1.0, 1.0 - g.y * 2.0, 0, 1);
    o.lift = v.z;
    o.along = v.w;
    return o;
}

// The dorsal fin: translucent, deeper in colour at the base, with fine rays and a bright rim.
fragment float4 finFragment(FinOut in [[stage_in]],
                            constant BodyLook& look [[buffer(0)]]) {
    float energy = look.tint.w;
    float3 base = mix(float3(0.55, 0.55, 0.58), look.tint.rgb * 0.85 + 0.1, 0.35 + 0.65 * energy);
    float3 tipc = mix(base, look.accent.rgb, 0.5 * look.pattern.x + 0.25);
    float3 col = mix(base * 0.9, tipc, in.lift);
    float rays = 0.5 + 0.5 * sin(in.along * 260.0);
    col *= 0.85 + 0.2 * rays * in.lift;
    col = mix(col, float3(1.0), smoothstep(0.82, 1.0, in.lift) * 0.4);
    float alpha = mix(0.8, 0.28, in.lift);
    return float4(col * alpha, alpha);
}
