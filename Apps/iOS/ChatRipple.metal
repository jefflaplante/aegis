// The water of the phone's left-edge pill ripple (ChatRippleWaves in
// AegisKit): drawn point by point over the home screen while a ripple runs.
// Each drop sends a short train of waves out from the pill; the crests catch
// light in the avatar's colour with a bright rim, the troughs darken faintly,
// and no ring is quite round. The tiles under it ride the same waves
// (ChatPillCue.surface in AegisCore is this water, on the CPU).
//
// A colour effect on a layer of its own, not a layer effect on the tiles: a
// layer effect cannot draw a scroll view, and left tiles with one empty.
//
// It lives in the app, not the package: Xcode builds it into the app's
// default.metallib, which SwiftUI's ShaderLibrary.default reads. Building it
// needs Xcode's Metal Toolchain (see the README's Build section).

#include <metal_stdlib>
using namespace metal;

namespace {

float hash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

// Smooth value noise, 0 to 1.
float noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash(i);
    float b = hash(i + float2(1, 0));
    float c = hash(i + float2(0, 1));
    float d = hash(i + float2(1, 1));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// One drop's surface at a point: x the height, y the slope along the
// radius. `age` in seconds; `amp` its height, 0 to 1, from the CPU.
float2 drop(float r, float angle, float age, float amp, float seed) {
    if (age <= 0.0 || amp <= 0.0) return float2(0);
    // Surface tension: the ring is never quite round. Its radius wanders a
    // little with the angle, slowly, differently for every drop.
    float wobble = noise(float2(angle * 2.2 + seed * 7.0, age * 0.9 + seed)) - 0.5;
    float rr = r + wobble * 18.0;
    // The front runs out quickly at first and slows, as a drop's does.
    float front = 380.0 * age / (1.0 + age * 0.9);
    float behind = front - rr;
    if (behind < 0.0) return float2(0);
    // Longer waves lead and shorter ones follow; the length drifts a little.
    float wavelength = 34.0 + rr * 0.05 + (noise(float2(rr * 0.015, seed * 3.0)) - 0.5) * 10.0;
    float phase = behind * 2.0 * M_PI_F / wavelength;
    // A short train of crests behind the front, smaller further out.
    float env = amp * exp(-behind / (wavelength * 1.8)) / (1.0 + rr / 140.0);
    return float2(sin(phase) * env, cos(phase) * env);
}

}

/// - origin: the pill's centre, in the layer's points.
/// - ages, amps: the three drops (ChatPillCue.drops in AegisCore).
/// - tint: the avatar's colour, for the light on the crests.
/// - seed: different for every ripple, so no two look alike.
[[ stitchable ]] half4 chatRippleWater(
    float2 position, half4 color, float2 origin, float3 ages, float3 amps, half4 tint, float seed
) {
    float2 d = position - origin;
    float r = length(d);
    float angle = atan2(d.y, d.x);
    float2 s = drop(r, angle, ages.x, amps.x, seed)
             + drop(r, angle, ages.y, amps.y, seed + 1.7)
             + drop(r, angle, ages.z, amps.z, seed + 3.1);

    // The crest's light in the pill's colour, broad and soft; a narrow
    // bright rim where the crest turns over; a faint shadow in the trough.
    // The waves are drawn brighter than they stand, so that they still
    // show once they have spread out.
    float h = s.x * 2.2;
    float crest = pow(saturate(h), 1.3);
    float rim = pow(saturate(h - 0.5), 3.0) * 0.7;
    float trough = saturate(-h) * 0.18;
    float3 light = float3(tint.rgb) * crest * 0.7 + float3(rim);
    float alpha = saturate(crest * 0.7 + rim + trough);
    // Premultiplied: light over the tiles, a little dark under the troughs.
    return half4(half3(light), half(alpha));
}
