// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

/// Metal source, compiled when the saver starts because the offline compiler comes only with full Xcode.
/// The structures must match RainSimulation.PackedDrop, Skull.Cell, SkullRow, SkullParticle and those in FrameData.swift.
let rainShaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Drop { float head; float length; float brightness; float hasLead; };
struct SkullCell { float lit; float out; float flash; uint glyph; };
struct SkullRow { float shift; float gain; float line; };
struct Particle { packed_float2 start; packed_float2 target; float delay; float flight; float spin; uint glyph; };

struct SheetUniforms {
    float4 trailColor;
    float4 leadColor;
    float2 viewport;
    float2 atlasTiles;
    float2 cell;
    float2 origin;
    float tilePixels;
    float layerBrightness;
    float glow;
    uint rows;
};

/// Everything in pixels, except for the grid, which is in cells.
struct SkullUniforms {
    float2 origin;
    float2 cell;
    float2 grid;
    float2 mapCells;
    float now;
    float mix;
    float rainLight;
    uint first;
    uint falls;
};

struct Fragment {
    float4 position [[position]];
    float2 uv;
    float3 sharp [[flat]];
    float3 bloom [[flat]];
};

/// A character as large as its light reaches. `strength` dims all of it.
static Fragment character(uint corner, float2 center, uint glyph, float brightness, float lead, float strength,
                          constant SheetUniforms &sheet, const device float4 *bounds) {
    float trail = pow(brightness, 1.35), k = sheet.layerBrightness * strength;
    Fragment out;
    out.sharp = mix(sheet.trailColor.rgb * trail, sheet.leadColor.rgb, lead) * k;
    out.bloom = mix(sheet.trailColor.rgb, sheet.leadColor.rgb, lead * 0.25)
        * (sheet.glow * (0.45 * trail + 1.1 * lead) * k);
    float4 box = bounds[glyph];
    // Less than half a step of the screen's 256 cannot be seen, so do not draw it.
    float3 most = out.sharp + out.bloom;
    if (max(most.r, max(most.g, most.b)) < 0.5 / 255) box = 0;
    float2 unit = mix(box.xy, box.zw, float2(corner & 1, corner >> 1));
    float2 pixel = center + (unit - 0.5) * sheet.tilePixels;
    uint perRow = uint(sheet.atlasTiles.x);
    out.position = float4(pixel.x / sheet.viewport.x * 2 - 1, 1 - pixel.y / sheet.viewport.y * 2, 0, 1);
    out.uv = (float2(glyph % perRow, glyph / perRow) + unit) / sheet.atlasTiles;
    return out;
}

/// Brightness of the skull at a place in its grid; the middle of the first cell is (0, 0). The same as SkullMap.View.
static float maskAt(float2 place, constant SkullUniforms &skull, texture2d_array<float> maps) {
    float2 size = float2(maps.get_width(), maps.get_height());
    float2 inMap = (place + 0.5 - float2(skull.grid.x / 2, 0)) / skull.mapCells + float2(0.5, 0);
    float2 texel = inMap * size - 0.5;
    if (any(texel < 0) || any(texel >= size - 1)) return 0;
    uint2 at = uint2(texel);
    float2 f = texel - float2(at);
    float4 values;
    for (uint i = 0; i < 4; i++) {
        uint2 next = at + uint2(i & 1, i >> 1);
        values[i] = mix(maps.read(next, skull.first).r, maps.read(next, skull.first + 1).r, skull.mix);
    }
    return mix(mix(values[0], values[1], f.x), mix(values[2], values[3], f.x), f.y);
}

/// How far a cell is on, its flash, and from how many rows above it takes its picture. The same as SkullPicture.state.
static float3 stateOf(SkullCell cell, constant SkullUniforms &skull) {
    float age = skull.now - cell.lit, gone = max(0.0, skull.now - cell.out);
    if (age <= 0) return 0;
    float level = min(1.0, age / 0.15), fall = 0;
    if (skull.falls) {
        level *= 1 - smoothstep(0.0, 1.7, gone);
        fall = gone * gone * 34;
    } else {
        level *= max(0.0, 1 - gone / 0.35);
    }
    return float3(level, max(0.0, cell.flash - age / 0.3), fall);
}

struct RainCell { float2 center; uint glyph; float brightness; float lead; };

/// Each instance is one lit cell: its column in the low half and its row in the high one.
static RainCell rainCell(uint instance, constant SheetUniforms &sheet, const device Drop *drops, const device uchar *glyphs) {
    uint column = instance & 0xffff, row = instance >> 16;
    Drop drop = drops[column];
    float distance = drop.head - row;
    RainCell cell = { sheet.origin + (float2(column, row) + 0.5) * sheet.cell, glyphs[column * sheet.rows + row], 0, 0 };
    if (distance >= 0 && distance < drop.length) {
        // The first cell is fully lit; behind it both values fall smoothly as the head moves on.
        float behind = max(0.0, distance - 1);
        cell.brightness = drop.brightness * (1 - behind / max(1.0, drop.length - 1));
        cell.lead = drop.hasLead * max(0.0, 1 - behind / 1.5);
    }
    return cell;
}

vertex Fragment rainVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                           const device uint *instances [[buffer(0)]],
                           constant SheetUniforms &sheet [[buffer(1)]],
                           const device float4 *bounds [[buffer(2)]],
                           const device Drop *drops [[buffer(3)]],
                           const device uchar *glyphs [[buffer(4)]]) {
    RainCell cell = rainCell(instances[index], sheet, drops, glyphs);
    return character(corner, cell.center, cell.glyph, cell.brightness, cell.lead, 1, sheet, bounds);
}

/// The same while there is a skull, which dims the rain in front of it. See SkullPicture.rainLight.
vertex Fragment dimmedRainVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                                 const device uint *instances [[buffer(0)]],
                                 constant SheetUniforms &sheet [[buffer(1)]],
                                 const device float4 *bounds [[buffer(2)]],
                                 const device Drop *drops [[buffer(3)]],
                                 const device uchar *glyphs [[buffer(4)]],
                                 constant SkullUniforms &skull [[buffer(5)]],
                                 const device SkullCell *cells [[buffer(6)]],
                                 const device SkullRow *rows [[buffer(7)]],
                                 texture2d_array<float> maps [[texture(0)]]) {
    RainCell cell = rainCell(instances[index], sheet, drops, glyphs);
    float strength = 1;
    float2 place = (cell.center - skull.origin) / skull.cell;
    if (all(place >= 0) && all(place < skull.grid)) {
        SkullRow look = rows[uint(place.y)];
        float3 state = stateOf(cells[uint(place.y) * uint(skull.grid.x) + uint(place.x)], skull);
        if (look.gain > 0 && state.x > 0) {
            float mask = maskAt(place - 0.5 - float2(look.shift, state.z), skull, maps);
            // The darkest parts of the skull are about 0.03, and those cover the rain too.
            strength = 1 - (1 - skull.rainLight) * min(1.0, mask * 34) * state.x;
        }
    }
    return character(corner, cell.center, cell.glyph, cell.brightness, cell.lead, strength, sheet, bounds);
}

/// Each instance is one cell of the grid. The same as SkullPicture.forEachLitCell.
vertex Fragment skullVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                            constant SheetUniforms &sheet [[buffer(1)]],
                            const device float4 *bounds [[buffer(2)]],
                            constant SkullUniforms &skull [[buffer(5)]],
                            const device SkullCell *cells [[buffer(6)]],
                            const device SkullRow *rows [[buffer(7)]],
                            texture2d_array<float> maps [[texture(0)]]) {
    uint columns = uint(skull.grid.x), column = index % columns, row = index / columns;
    SkullCell cell = cells[index];
    SkullRow look = rows[row];
    float light = 0, lead = 0;
    float3 state = look.gain > 0 ? stateOf(cell, skull) : 0;
    if (state.x > 0) {
        float mask = maskAt(float2(column, row) - float2(look.shift, state.z), skull, maps);
        if (mask > 0.02) {
            light = min(1.0, mask * (0.55 + 0.95 * mask)) * state.x * look.gain;
            lead = state.y * min(1.0, mask + 0.2);
        }
    }
    if (look.line > 0 && column >= 4 && column < columns - 4) {
        light = max(0.5, light);
        lead = 0.8;
    }
    float2 center = sheet.origin + (float2(column, row) + 0.5) * sheet.cell;
    return character(corner, center, cell.glyph, light, lead, light > 0 ? 1 : 0, sheet, bounds);
}

/// The same as SkullParticle.look.
vertex Fragment swarmVertex(uint corner [[vertex_id]], uint index [[instance_id]],
                            const device Particle *particles [[buffer(0)]],
                            constant SheetUniforms &sheet [[buffer(1)]],
                            const device float4 *bounds [[buffer(2)]],
                            constant SkullUniforms &skull [[buffer(5)]]) {
    Particle particle = particles[index];
    float e = (skull.now - particle.delay) / particle.flight;
    bool isFlying = e > 0 && e < 1;
    float q = e * e * (3 - 2 * e), swirl = (1 - q) * q * 9 * particle.spin * 0.06;
    float2 from = (0.5 + float2(particle.start)) * sheet.viewport;
    float2 way = skull.origin + float2(particle.target) * skull.cell - from;
    float2 center = from + way * q + float2(-way.y, way.x) * swirl;
    return character(corner, center, particle.glyph, isFlying ? (90 + 130 * q) / 255 : 0, isFlying && q > 0.9 ? 1 : 0,
                     isFlying ? 1 : 0, sheet, bounds);
}

fragment float4 rainFragment(Fragment in [[stage_in]], texture2d<float> atlas [[texture(0)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 coverage = atlas.sample(linear, in.uv).rg;
    return float4(in.sharp * coverage.r + in.bloom * coverage.g, 1);
}

struct CaptionUniforms {
    float4 trailColor;
    float4 frame;
    float2 viewport;
    float2 atlasTiles;
    float2 cellPixels;
    float tilePixels;
    uint ticks;
    float tickPart;
    uint glyphCount;
    float light;
    uint2 unused;
};

struct CaptionFragment {
    float4 position [[position]];
    float2 uv;
};

vertex CaptionFragment captionVertex(uint corner [[vertex_id]], constant CaptionUniforms &uniforms [[buffer(1)]]) {
    float2 unit = float2(corner & 1, corner >> 1);
    float2 pixel = uniforms.frame.xy + unit * uniforms.frame.zw;
    CaptionFragment out;
    out.position = float4(pixel.x / uniforms.viewport.x * 2 - 1, 1 - pixel.y / uniforms.viewport.y * 2, 0, 1);
    out.uv = unit;
    return out;
}

/// What is behind is multiplied by `keep` and then `light` is added.
struct CaptionOutput {
    float4 light [[color(0), index(0)]];
    float4 keep [[color(0), index(1)]];
};

static float random(uint3 seed) {
    uint n = seed.x * 73856093u ^ seed.y * 19349663u ^ seed.z * 83492791u;
    n = (n ^ (n >> 13)) * 1274126177u;
    return float((n ^ (n >> 16)) & 0xffffffu) / 16777216.0;
}

fragment CaptionOutput captionFragment(CaptionFragment in [[stage_in]],
                                       texture2d<float> atlas [[texture(0)]],
                                       texture2d<float> letters [[texture(1)]],
                                       texture2d<float> haloes [[texture(2)]],
                                       texture2d<float> glows [[texture(3)]],
                                       constant CaptionUniforms &uniforms [[buffer(1)]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float letter = letters.sample(linear, in.uv).r;
    float halo = haloes.sample(linear, in.uv).r, glow = glows.sample(linear, in.uv).r;

    // The letters are filled with small changing characters on the same grid as the skull.
    float2 grid = in.position.xy / uniforms.cellPixels;
    uint2 cell = uint2(grid);
    uint tick = uniforms.ticks + uint(uniforms.tickPart + random(uint3(cell, 1)) * 8);
    uint glyph = min(uint(random(uint3(cell, tick + 2)) * uniforms.glyphCount), uniforms.glyphCount - 1);
    uint perRow = uint(uniforms.atlasTiles.x);
    float2 inTile = 0.5 + (fract(grid) - 0.5) * uniforms.cellPixels / uniforms.tilePixels;
    float ink = atlas.sample(linear, (float2(glyph % perRow, glyph / perRow) + inTile) / uniforms.atlasTiles).r;

    float3 trail = uniforms.trailColor.rgb, color = mix(trail, float3(1), 0.34);
    CaptionOutput out;
    out.light = float4((color * (0.62 + 0.34 * ink) * letter * 0.94 + trail * glow * 0.30) * uniforms.light, 0);
    out.keep = float4((1 - 0.72 * halo) * (1 - 0.94 * letter) + 0.94 * letter * color * uniforms.light, 1);
    return out;
}
"""
