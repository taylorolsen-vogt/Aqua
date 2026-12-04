import Foundation
import simd

// Aqua — one swimmer.
//
// A body is a chain of nodes (head first) joined by stiff springs. A muscle at every joint
// bends the chain toward a target angle; the targets form a wave that runs from head to tail.
// Every force the body makes on itself comes in equal and opposite pairs, so on its own it can
// only wriggle in place. It moves only by pushing water: each piece of the body feels drag from
// the water around it (strong broadside, where its fin is flat to the flow; weak edge-on), and
// it sets the water beside it moving as it swings (the water's inertia), which is where most of
// the thrust comes from, at the tail fin. The body gives every push back to the water. No paths
// and no animation.
//
// Units are the fluid grid's: cells, seconds, and mass where one cell of water weighs 1.

/// What a body looks like and how its muscles beat. A creature's genome builds this
/// (`Genome.plan`); `firstSwimmer` is the hand-made founder.
struct BodyPlan {
    /// Half the body's width at each node, in cells, head first. This is the fin: the broader a
    /// piece of the body, the harder it pushes water broadside, and the heavier it is.
    var halfWidth: [Float]
    var segmentLength: Float = 2.0
    /// Muscle beats per second.
    var frequency: Float = 1.5
    /// How many waves fit along the body at once.
    var waves: Float = 0.9
    /// Largest joint bend, at the tail, in radians.
    var amplitude: Float = 0.42
    /// A steady bend at every joint, in radians. Non-zero makes it swim in circles.
    var turn: Float = 0

    var nodeCount: Int { halfWidth.count }
    var length: Float { segmentLength * Float(nodeCount - 1) }

    /// A small fish-like body: rounded head, slim tail stalk, a broad tail fin.
    static let firstSwimmer = BodyPlan(
        halfWidth: [1.3, 1.9, 2.2, 2.2, 2.0, 1.8, 1.5, 1.2, 0.9, 0.7, 0.6, 1.2, 2.2, 2.8])
}

/// What the brain tells the muscles, once a frame. The muscles still make the wave; the brain
/// only bends it (to steer) and scales it (to go faster or rest).
struct MuscleCommand {
    /// A steady bend added at every joint, in radians. Positive turns the swimmer toward its
    /// left side, which is `perp(heading)`.
    var turn: Float = 0
    /// How hard the muscles beat, 0 (rest) to 1 (the plan's full amplitude).
    var drive: Float = 1

    /// Largest steady bend the brain may ask for. Since the water's inertia came in, the same bend
    /// turns the body faster than with drag alone. At the old 0.12, the small turn biases mutated
    /// founders start with sometimes sent them round in tight circles until they starved; much
    /// below 0.09 it swims too fast to turn away from the glass in time. 0.09 was the best of
    /// 0.07, 0.09, 0.10 and 0.12 over eleven hour-long tanks (none died out).
    static let maxTurn: Float = 0.09

    /// What the muscles are told right now, for showing beside the senses: the turn (−1…1,
    /// negative toward the swimmer's left as seen on screen, like the current) and how hard they
    /// beat (0…1). A positive command turns toward `perp(heading)`, which on screen (y down) is
    /// the swimmer's right, so it shows as positive.
    var readings: [Senses.Reading] {
        [Senses.Reading(name: "turn", level: max(-1, min(1, turn / Self.maxTurn))),
         Senses.Reading(name: "beat", level: max(0, min(1, drive)))]
    }
}

struct Swimmer {
    /// Physics steps per frame; the springs are stiff.
    static let substeps = 24
    /// Water drag per cell of body length per cell of width, broadside and edge-on.
    static let broadsideDrag: Float = 2.0
    static let edgeDrag: Float = 0.12
    /// The water's inertia. Moving a fin sideways sets the water beside it moving too, as if the
    /// fin carried extra mass: about π × half-width² per cell of length for a flat fin. This
    /// scales that. When the wave carries this sideways-moving water back along the body and the
    /// tail sheds it into the wake, the water pushes the body forward (Lighthill's reactive
    /// thrust). Real fish get most of their thrust this way, and mostly from the tail fin.
    static let addedMassScale: Float = 1.0
    /// How hard the springs between nodes resist stretching, and how quickly they settle.
    static let stretchStiffness: Float = 300_000
    static let stretchDamping: Float = 300
    /// How strong the muscles are, and how they damp a bend.
    static let muscleStrength: Float = 300_000
    static let muscleDamping: Float = 800

    var plan: BodyPlan
    private(set) var position: [SIMD2<Float>]
    private(set) var velocity: [SIMD2<Float>]
    let mass: [Float]
    private(set) var time: Float = 0
    /// Where the muscle wave is in its cycle, in beats.
    private(set) var beat: Float = 0
    /// What the brain last asked for. The default beats at full strength, straight ahead.
    var command = MuscleCommand()
    /// Without water, the body can bend but has nothing to push against.
    var inWater = true
    /// When false the muscles hold the body straight (still under the springs and water).
    var musclesOn = true
    /// Work the muscles have done since the body was made: each muscle's own pull times how
    /// fast its joint bends, counted only when the muscle is doing the work (not being stretched
    /// by the water). Mass × cells² / s². This is what swimming costs.
    private(set) var muscleWork: Float = 0
    /// The sideways-moving water each piece of the body carries with it, as momentum (mass ×
    /// cells/s). It is made by the body's pushes and handed tailward as the body slides forward;
    /// what passes the tail is left behind in the wake. Only the tail sheds: see `step`.
    private(set) var carried: [SIMD2<Float>]
    /// The mass of water each piece of the body carries when it moves sideways.
    let addedMass: [Float]

    init(plan: BodyPlan, head: SIMD2<Float>, heading: SIMD2<Float>) {
        self.plan = plan
        let back = -simd_normalize(heading)
        position = (0..<plan.nodeCount).map { head + back * plan.segmentLength * Float($0) }
        velocity = Array(repeating: .zero, count: plan.nodeCount)
        // A fish weighs about what the water it displaces does; fins add little.
        mass = plan.halfWidth.map { plan.segmentLength * max(0.4, min($0, 2.0)) }
        addedMass = plan.halfWidth.map { Self.addedMassScale * Float.pi * $0 * $0 * plan.segmentLength }
        carried = Array(repeating: .zero, count: plan.nodeCount)
    }

    var totalMass: Float { mass.reduce(0, +) }
    var centre: SIMD2<Float> { zip(position, mass).reduce(.zero) { $0 + $1.0 * $1.1 } / totalMass }
    var momentum: SIMD2<Float> { zip(velocity, mass).reduce(.zero) { $0 + $1.0 * $1.1 } }
    /// The momentum of the water the body is carrying along with it (not yet shed).
    var carriedMomentum: SIMD2<Float> { carried.reduce(.zero, +) }
    /// The way the head points.
    var heading: SIMD2<Float> { simd_normalize(position[0] - position[1]) }
    /// The two nostrils, either side of the head: left (toward `perp(heading)`) and right.
    var nostrils: (left: SIMD2<Float>, right: SIMD2<Float>) {
        let side = perp(heading) * plan.halfWidth[min(1, plan.nodeCount - 1)]
        return (position[0] + side, position[0] - side)
    }

    /// The bend each muscle is aiming for right now.
    func targetBend(atJoint j: Int) -> Float {
        guard musclesOn else { return 0 }
        let n = Float(plan.nodeCount - 1)
        let along = Float(j) / n                     // 0 at the head, 1 at the tail
        let reach = 0.25 + 0.75 * along              // the head swings less than the tail
        let phase = 2 * Float.pi * (beat - plan.waves * along)
        // A positive bend at the joints curls the body so that it heads toward -perp(heading);
        // the minus sign makes a positive command turn it left.
        return plan.turn - command.turn + plan.amplitude * command.drive * reach * sin(phase)
    }

    /// Advances the body by `dt` seconds. `water` is the water's velocity at each node.
    /// `walls` is the tank's size; nodes stay inside it.
    /// Returns the push (impulse, mass × cells/s) the body gave the water at each node: its drag,
    /// and the carried water it left behind in the wake. Body momentum + carried momentum + all
    /// the pushes it has given stays constant.
    mutating func step(dt: Float, water: [SIMD2<Float>], walls: SIMD2<Float>? = nil) -> [SIMD2<Float>] {
        let n = plan.nodeCount
        let h = dt / Float(Self.substeps)
        var givenToWater = [SIMD2<Float>](repeating: .zero, count: n)
        var force = [SIMD2<Float>](repeating: .zero, count: n)

        for _ in 0..<Self.substeps {
            for i in 0..<n { force[i] = .zero }

            // Springs keep the segments their length.
            for i in 0..<(n - 1) {
                let d = position[i + 1] - position[i]
                let len = simd_length(d)
                guard len > 1e-5 else { continue }
                let dir = d / len
                let rate = simd_dot(velocity[i + 1] - velocity[i], dir)
                let f = (Self.stretchStiffness * (len - plan.segmentLength) + Self.stretchDamping * rate) * dir
                force[i] += f
                force[i + 1] -= f
            }

            // Muscles bend each joint toward its target. The bend depends only on where the
            // three nodes are relative to each other, so the three forces always sum to zero.
            for j in 1..<(n - 1) {
                let a = position[j] - position[j - 1]
                let b = position[j + 1] - position[j]
                let la2 = simd_length_squared(a), lb2 = simd_length_squared(b)
                guard la2 > 1e-8, lb2 > 1e-8 else { continue }
                let bend = atan2(cross(a, b), simd_dot(a, b))
                // How the bend changes as each node moves.
                let gPrev = perp(a) / la2
                let gNext = perp(b) / lb2
                let gMid = -gPrev - gNext
                let bendRate = simd_dot(gPrev, velocity[j - 1]) + simd_dot(gMid, velocity[j]) + simd_dot(gNext, velocity[j + 1])
                let pull = -Self.muscleStrength * wrap(bend - targetBend(atJoint: j))
                let torque = pull - Self.muscleDamping * bendRate
                muscleWork += max(0, pull * bendRate) * h
                force[j - 1] += torque * gPrev
                force[j] += torque * gMid
                force[j + 1] += torque * gNext
            }

            // Water, part 1: drag. Each piece of the body is dragged toward the water's own
            // motion, much more strongly across the body (where the fin is flat to the flow) than
            // along it.
            var normal = [SIMD2<Float>](repeating: .zero, count: n)
            var tangentAt = [SIMD2<Float>](repeating: .zero, count: n)
            if inWater {
                for i in 0..<n {
                    let t = tangent(at: i)
                    let nrm = perp(t)
                    tangentAt[i] = t
                    normal[i] = nrm
                    let rel = water[i] - velocity[i]
                    let area = plan.segmentLength * 2 * plan.halfWidth[i]
                    let drag = area * (Self.broadsideDrag * simd_dot(rel, nrm) * nrm + Self.edgeDrag * simd_dot(rel, t) * t)
                    force[i] += drag
                    givenToWater[i] -= drag * h
                }

                // Water, part 2: inertia (Lighthill's elongated-body theory). As a piece of the
                // body swings sideways it sets the water beside it moving too, as if it carried
                // extra mass across (but not along) the body. As the body slides forward through
                // the water, that sideways-moving water is handed back along the body from piece to
                // piece and finally left behind at the tail, in the wake. The push it takes to
                // set the water moving, tilted by the angle of each piece, is the thrust: mostly
                // where the body is broadest at the back, the tail fin.
                //
                // Only the tail sheds. A wake peels off a sharp trailing edge (the tail fin), not
                // a blunt head, and the theory has no term at the head. An earlier version let
                // whichever end was trailing shed; then a weak beat, whose speed swings through
                // zero within each stroke, settled into swimming tail first at full cost.
                var forward: Float = 0
                for i in 0..<n { forward -= mass[i] * simd_dot(velocity[i] - water[i], tangentAt[i]) }
                forward /= totalMass
                // Water flowing past from head to tail hands the carried water tailward. Going
                // backward, nothing is handed along (the carried water only adds inertia).
                let a = min(1, max(0, forward) * h / plan.segmentLength)
                var arriving = [SIMD2<Float>](repeating: .zero, count: n)
                for i in 0..<n {
                    let upstream = i > 0 ? carried[i - 1] : .zero
                    arriving[i] = (1 - a) * carried[i] + a * upstream
                }
                // What slides off the tail is left in the wake: from here on it's the tank's
                // water (the fluid grid) that carries it.
                givenToWater[n - 1] += a * carried[n - 1]
                // The pressure term at the tail, ½·m·w² toward the head. With the term above it
                // gives Lighthill's thrust, ½·m·(ḣ² − U²·h′²) at the tail: a beating tail pushes
                // forward even from a standstill, and less as the body's speed catches up with
                // its wave.
                let slip = simd_dot(velocity[n - 1] - water[n - 1], normal[n - 1])
                let push = -0.5 * addedMass[n - 1] / plan.segmentLength * slip * slip * tangentAt[n - 1]
                force[n - 1] += push
                givenToWater[n - 1] -= push * h
                for i in 0..<n {
                    // Move, with the carried water's mass added across the body. Solving it this
                    // way (implicitly) keeps a light piece with a big fin stable.
                    let t = tangentAt[i], nrm = normal[i]
                    let m = mass[i], ma = addedMass[i]
                    let along = simd_dot(velocity[i], t) + (h * simd_dot(force[i], t) + simd_dot(arriving[i], t)) / m
                    let waterAcross = simd_dot(water[i], nrm)
                    let across = (m * simd_dot(velocity[i], nrm) + h * simd_dot(force[i], nrm)
                                  + ma * waterAcross + simd_dot(arriving[i], nrm)) / (m + ma)
                    // The carried water is the water right beside the body, too close for the
                    // fluid grid to see; it stays with the body until it is shed in the wake.
                    carried[i] = ma * (across - waterAcross) * nrm
                    velocity[i] = along * t + across * nrm
                    position[i] += velocity[i] * h
                }
            } else {
                // Move (semi-implicit Euler). Out of water there is nothing to carry.
                for i in 0..<n { givenToWater[i] += carried[i]; carried[i] = .zero }
                for i in 0..<n {
                    velocity[i] += force[i] / mass[i] * h
                    position[i] += velocity[i] * h
                }
            }
            if let walls { keepInside(walls) }
            time += h
            beat += plan.frequency * h
        }
        return givenToWater
    }

    /// Unit vector along the body at node i, pointing head to tail.
    private func tangent(at i: Int) -> SIMD2<Float> {
        let n = plan.nodeCount
        let d = position[min(i + 1, n - 1)] - position[max(i - 1, 0)]
        let len = simd_length(d)
        return len > 1e-6 ? d / len : SIMD2(1, 0)
    }

    /// The glass: nodes that reach it stop moving into it.
    private mutating func keepInside(_ walls: SIMD2<Float>) {
        let margin: Float = 1.5
        for i in position.indices {
            let lo = SIMD2<Float>(repeating: margin), hi = walls - margin
            for k in 0..<2 {
                if position[i][k] < lo[k] { position[i][k] = lo[k]; velocity[i][k] = max(velocity[i][k], 0) }
                if position[i][k] > hi[k] { position[i][k] = hi[k]; velocity[i][k] = min(velocity[i][k], 0) }
            }
        }
    }

    // MARK: Drawing

    /// The outline as a triangle strip: for points along a smooth curve through the nodes, the
    /// left and right edges. Each vertex is (x, y, side −1…1, along 0…1).
    func outline(pointsPerSegment: Int = 4) -> [SIMD4<Float>] {
        let n = plan.nodeCount
        var out: [SIMD4<Float>] = []
        out.reserveCapacity((n - 1) * pointsPerSegment * 2 + 2)
        for s in 0..<(n - 1) {
            let p0 = position[max(s - 1, 0)], p1 = position[s], p2 = position[s + 1], p3 = position[min(s + 2, n - 1)]
            let steps = s == n - 2 ? pointsPerSegment + 1 : pointsPerSegment
            for k in 0..<steps {
                let u = Float(k) / Float(pointsPerSegment)
                let p = catmullRom(p0, p1, p2, p3, u)
                let d = catmullRomTangent(p0, p1, p2, p3, u)
                let side = perp(simd_length(d) > 1e-6 ? simd_normalize(d) : SIMD2(1, 0))
                let w = plan.halfWidth[s] + (plan.halfWidth[s + 1] - plan.halfWidth[s]) * u
                let along = (Float(s) + u) / Float(n - 1)
                // Round off the very tip of the head.
                let tip = along < 0.04 ? sqrt(max(0.15, along / 0.04)) : 1
                let left = p + side * w * tip, right = p - side * w * tip
                out.append(SIMD4(left.x, left.y, -1, along))
                out.append(SIMD4(right.x, right.y, 1, along))
            }
        }
        return out
    }

    /// The dorsal fin as a triangle strip: a base along one edge of the body and a tip standing
    /// out from it, swept back toward the tail. Each vertex is (x, y, 0 base / 1 tip, along).
    /// `height` is the gene, 0…1.
    func dorsalFin(height: Float, pointsPerSegment: Int = 3) -> [SIMD4<Float>] {
        let n = plan.nodeCount
        let first = 2, last = 8   // nodes the fin spans
        var out: [SIMD4<Float>] = []
        for s in first..<last {
            let p0 = position[max(s - 1, 0)], p1 = position[s], p2 = position[s + 1], p3 = position[min(s + 2, n - 1)]
            for k in 0..<pointsPerSegment + (s == last - 1 ? 1 : 0) {
                let u = Float(k) / Float(pointsPerSegment)
                let p = catmullRom(p0, p1, p2, p3, u)
                let d = catmullRomTangent(p0, p1, p2, p3, u)
                let dir = simd_length(d) > 1e-6 ? simd_normalize(d) : SIMD2(1, 0)
                let w = plan.halfWidth[s] + (plan.halfWidth[s + 1] - plan.halfWidth[s]) * u
                let t = (Float(s - first) + u) / Float(last - first)         // 0…1 along the fin
                // Tall at the front, raking back to nothing; sweep the tip backwards.
                let lift = (0.9 + 2.6 * height) * pow(sin(.pi * min(1, t * 0.85 + 0.05)), 0.8) * (1 - 0.45 * t)
                let base = p + perp(dir) * w * 0.85
                let tip = p + perp(dir) * (w + lift) - dir * lift * 0.9
                out.append(SIMD4(base.x, base.y, 0, (Float(s) + u) / Float(n - 1)))
                out.append(SIMD4(tip.x, tip.y, 1, (Float(s) + u) / Float(n - 1)))
            }
        }
        return out
    }
}

// MARK: - Small vector helpers

@inline(__always) func perp(_ v: SIMD2<Float>) -> SIMD2<Float> { SIMD2(-v.y, v.x) }
@inline(__always) func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.y - a.y * b.x }
@inline(__always) private func wrap(_ angle: Float) -> Float { atan2(sin(angle), cos(angle)) }

private func catmullRom(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ p3: SIMD2<Float>, _ t: Float) -> SIMD2<Float> {
    let t2 = t * t, t3 = t2 * t
    return 0.5 * ((2 * p1) + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (3 * p1 - p0 - 3 * p2 + p3) * t3)
}

private func catmullRomTangent(_ p0: SIMD2<Float>, _ p1: SIMD2<Float>, _ p2: SIMD2<Float>, _ p3: SIMD2<Float>, _ t: Float) -> SIMD2<Float> {
    let t2 = t * t
    return 0.5 * ((p2 - p0) + 2 * (2 * p0 - 5 * p1 + 4 * p2 - p3) * t + 3 * (3 * p1 - p0 - 3 * p2 + p3) * t2)
}
