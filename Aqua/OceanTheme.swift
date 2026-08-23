//
//  OceanTheme.swift
//  Aqua — Betta Reef, 3D
//
//  World dimensions (meters) and the day/night light, expressed in
//  SceneKit terms: fog, sun, ambient, caustics, rays.
//

import SceneKit

enum Ocean {
    /// Wide and shallow-ish: room to glide, surface always reachable.
    static let width: Float = 60      // x
    static let height: Float = 14     // y (floor 0 → surface 14)
    static let depth: Float = 26      // z

    static let surfaceY: Float = 14
    static let floorY: Float = 0

    static let wallCushion: Float = 3.2

    // Swim tuning — the honey, in 3D.
    static let cruiseSpeed: Float = 1.1       // m/s, always drifting
    static let swimSpeed: Float = 3.0         // m/s while touching
    static let accelRate: Float = 1.6         // how fast speed eases between the two
    static let yawRate: Float = 1.4           // rad/s at full drag
    static let pitchRate: Float = 1.0
    static let pitchLimit: Float = 0.9        // don't loop; you're a fish, not a jet
}

struct OceanLighting {
    var fog: UIColor            // water color = fog color = background
    var fogStart: CGFloat
    var fogEnd: CGFloat
    var sun: UIColor
    var sunIntensity: CGFloat
    var ambient: UIColor
    var ambientIntensity: CGFloat
    var causticTint: SCNVector3
    var causticStrength: CGFloat
    var rayAlpha: CGFloat

    static func current(date: Date = Date()) -> OceanLighting {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let t = Float(c.hour ?? 12) + Float(c.minute ?? 0) / 60

        let night = OceanLighting(
            fog: UIColor(red: 0.02, green: 0.05, blue: 0.14, alpha: 1),
            fogStart: 4, fogEnd: 26,
            sun: UIColor(red: 0.72, green: 0.82, blue: 1.0, alpha: 1),
            sunIntensity: 220,
            ambient: UIColor(red: 0.45, green: 0.55, blue: 0.85, alpha: 1),
            ambientIntensity: 90,
            causticTint: SCNVector3(0.6, 0.75, 1.0),
            causticStrength: 0.4,
            rayAlpha: 0.05)

        let morning = OceanLighting(
            fog: UIColor(red: 0.16, green: 0.42, blue: 0.52, alpha: 1),
            fogStart: 6, fogEnd: 34,
            sun: UIColor(red: 0.92, green: 0.98, blue: 1.0, alpha: 1),
            sunIntensity: 750,
            ambient: UIColor(red: 0.55, green: 0.75, blue: 0.85, alpha: 1),
            ambientIntensity: 260,
            causticTint: SCNVector3(0.95, 1.0, 0.95),
            causticStrength: 0.85,
            rayAlpha: 0.11)

        let afternoon = OceanLighting(
            fog: UIColor(red: 0.10, green: 0.38, blue: 0.50, alpha: 1),
            fogStart: 6, fogEnd: 38,
            sun: UIColor(red: 1.0, green: 0.97, blue: 0.86, alpha: 1),
            sunIntensity: 950,
            ambient: UIColor(red: 0.50, green: 0.72, blue: 0.82, alpha: 1),
            ambientIntensity: 300,
            causticTint: SCNVector3(1.0, 0.99, 0.86),
            causticStrength: 1.0,
            rayAlpha: 0.15)

        let dusk = OceanLighting(
            fog: UIColor(red: 0.13, green: 0.18, blue: 0.36, alpha: 1),
            fogStart: 5, fogEnd: 30,
            sun: UIColor(red: 1.0, green: 0.82, blue: 0.70, alpha: 1),
            sunIntensity: 480,
            ambient: UIColor(red: 0.55, green: 0.50, blue: 0.75, alpha: 1),
            ambientIntensity: 170,
            causticTint: SCNVector3(1.0, 0.86, 0.78),
            causticStrength: 0.6,
            rayAlpha: 0.09)

        let keys: [(Float, OceanLighting)] = [
            (0, night), (5, night), (8, morning), (13, afternoon),
            (18, afternoon), (20, dusk), (22.5, night), (24, night)
        ]
        for i in 0..<(keys.count - 1) {
            let (t0, a) = keys[i], (t1, b) = keys[i + 1]
            if t >= t0 && t <= t1 {
                return lerp(a, b, t1 == t0 ? 0 : CGFloat((t - t0) / (t1 - t0)))
            }
        }
        return afternoon
    }

    static func lerp(_ a: OceanLighting, _ b: OceanLighting, _ f: CGFloat) -> OceanLighting {
        OceanLighting(
            fog: mix(a.fog, b.fog, f),
            fogStart: a.fogStart + (b.fogStart - a.fogStart) * f,
            fogEnd: a.fogEnd + (b.fogEnd - a.fogEnd) * f,
            sun: mix(a.sun, b.sun, f),
            sunIntensity: a.sunIntensity + (b.sunIntensity - a.sunIntensity) * f,
            ambient: mix(a.ambient, b.ambient, f),
            ambientIntensity: a.ambientIntensity + (b.ambientIntensity - a.ambientIntensity) * f,
            causticTint: SCNVector3(
                a.causticTint.x + (b.causticTint.x - a.causticTint.x) * Float(f),
                a.causticTint.y + (b.causticTint.y - a.causticTint.y) * Float(f),
                a.causticTint.z + (b.causticTint.z - a.causticTint.z) * Float(f)),
            causticStrength: a.causticStrength + (b.causticStrength - a.causticStrength) * f,
            rayAlpha: a.rayAlpha + (b.rayAlpha - a.rayAlpha) * f)
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ f: CGFloat) -> UIColor {
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var br: CGFloat = 0, bg: CGFloat = 0, bb: CGFloat = 0, ba: CGFloat = 0
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return UIColor(red: ar + (br - ar) * f, green: ag + (bg - ag) * f,
                       blue: ab + (bb - ab) * f, alpha: 1)
    }
}
