import Foundation

/// Geometric acoustics for the cave.
///
/// - Early sound uses the image-source method: each reflecting plane mirrors
///   the source; a mirrored source whose straight line to the listener really
///   crosses those surfaces, with nothing in the way, is a real reflection path.
///   This gives exact delays, directions and per-band losses for the
///   specular reflections that carry echolocation information.
/// - Small objects (moths) scatter as spheres: high frequencies reflect well
///   off them, wavelengths larger than the body pass by (Rayleigh scattering).
/// - Late sound uses stochastic ray tracing with "diffuse rain": rays leave the
///   source, bounce off surfaces with their absorption and scattering, and
///   every hit sends its diffusely scattered share to the listener. That
///   builds the reverberant tail and its direction from the real geometry.
/// - Sound blocked by a wall can still bend around a wall's edge (diffraction,
///   Maekawa's barrier formula).
public struct AcousticTracer: Sendable {
    public var map: CaveMap
    public var atmosphere: Atmosphere
    public var reflectors: [Reflector]
    /// Highest reflection order for exact early paths.
    public var maxOrder: Int

    public init(map: CaveMap, atmosphere: Atmosphere = Atmosphere(), reflectors: [Reflector] = [], maxOrder: Int = 3) {
        self.map = map; self.atmosphere = atmosphere; self.reflectors = reflectors; self.maxOrder = maxOrder
    }

    var c: Float { atmosphere.speedOfSound }

    // MARK: - Early reflections (image sources)

    /// Direct sound plus specular reflections up to `maxOrder`, from `source` to `listener`.
    /// - Parameters:
    ///   - maxDistance: ignore paths longer than this (metres).
    ///   - minGain: drop arrivals quieter than this (amplitude, loudest band).
    ///   - order: override `maxOrder`.
    public func specularPaths(source: Vec3, listener: Vec3, directivity: Directivity = .omni,
                              maxDistance: Float, minGain: Float = 1e-5, order: Int? = nil) -> [Arrival] {
        var out: [Arrival] = []
        let maxK = order ?? maxOrder
        // Direct path.
        if map.isVisible(source, listener) {
            let d = length(listener - source)
            if d <= maxDistance {
                let g = directivity.gain(toward: listener - source) * atmosphere.airAttenuation(distance: d) * sphericalSpreading(distance: d)
                out.append(Arrival(kind: .direct, delay: d / c, pathLength: d, gain: g,
                                   direction: normalize(source - listener), surfaces: [], key: 0))
            }
        }
        guard maxK > 0 else { return out }
        var images: [Vec3] = [source]
        var seq: [Int] = []
        let surfaces = map.surfaces
        func recurse() {
            for s in surfaces where s.index != seq.last {
                let img = s.mirror(images[images.count - 1])
                // The image must lie behind the plane as seen from the previous image's side.
                if length(img - listener) > maxDistance { continue }
                images.append(img); seq.append(s.index)
                if let a = validate(images: images, sequence: seq, listener: listener, directivity: directivity), a.gain.max >= minGain {
                    out.append(a)
                }
                if seq.count < maxK { recurse() }
                images.removeLast(); seq.removeLast()
            }
        }
        recurse()
        return out
    }

    /// Back-traces one candidate image path from the listener and checks it is real.
    func validate(images: [Vec3], sequence: [Int], listener: Vec3, directivity: Directivity) -> Arrival? {
        let k = sequence.count
        var points = [Vec3](repeating: .zero, count: k)
        var target = listener
        for j in stride(from: k, through: 1, by: -1) {
            let surf = map.surfaces[sequence[j - 1]]
            guard let t = surf.intersect(target, images[j]) else { return nil }
            let p = target + (images[j] - target) * t
            points[j - 1] = p
            target = p
        }
        // Check each leg is unobstructed.
        let src = images[0]
        if !map.isVisible(src, points[0], ignoring: (sequence[0], -1)) { return nil }
        for i in 0..<(k - 1) where !map.isVisible(points[i], points[i + 1], ignoring: (sequence[i], sequence[i + 1])) { return nil }
        if !map.isVisible(points[k - 1], listener, ignoring: (sequence[k - 1], -1)) { return nil }

        let length = simdLength(images[k] - listener)
        var g = directivity.gain(toward: points[0] - src) * atmosphere.airAttenuation(distance: length) * sphericalSpreading(distance: length)
        for s in sequence { g = g * map.surfaces[s].material.specularAmplitude }
        let key = sequence.reduce(17) { $0 &* 31 &+ $1 &+ 1 }
        return Arrival(kind: .reflection(order: k), delay: length / c, pathLength: length, gain: g,
                       direction: normalize(points[k - 1] - listener), surfaces: sequence, key: key)
    }

    // MARK: - Reflectors (moths, small objects)

    /// Backscatter cross-section of a sphere per band, in m². Large spheres
    /// (ka ≫ 1) present their geometric cross-section πa²; small ones scatter
    /// as (ka)⁴ (Rayleigh), so a moth is nearly invisible to low frequencies.
    public func crossSection(of r: Reflector) -> BandGains {
        var s = BandGains.zero
        for b in 0..<3 {
            let ka = 2 * Float.pi * BandGains.centreFrequencies[b] * r.radius / c
            s[b] = Float.pi * r.radius * r.radius * min(1, powf(ka, 4)) * (1 - r.material.absorption[b])
        }
        return s
    }

    /// Echoes off each reflector: source → (≤1 wall bounce) → reflector → (≤1 wall bounce) → listener,
    /// with at most one wall bounce in total.
    public func reflectorEchoes(source: Vec3, listener: Vec3, directivity: Directivity, maxDistance: Float, minGain: Float = 1e-5) -> [Arrival] {
        var out: [Arrival] = []
        for r in reflectors {
            let incoming = specularPaths(source: source, listener: r.position, directivity: directivity, maxDistance: maxDistance, minGain: 0, order: 1)
            let outgoing = specularPaths(source: r.position, listener: listener, maxDistance: maxDistance, minGain: 0, order: 1)
            let sigma = crossSection(of: r).map { ($0 / (4 * .pi)).squareRoot() }
            for i in incoming {
                for o in outgoing where i.surfaces.count + o.surfaces.count <= 1 {
                    let len = i.pathLength + o.pathLength
                    if len > maxDistance { continue }
                    // Amplitude: incident amplitude at the sphere × √(σ/4π) × outgoing spreading.
                    let g = i.gain * sigma * o.gain
                    if g.max < minGain { continue }
                    let key = (r.id.hashValue &* 131) &+ i.key &* 7 &+ o.key
                    out.append(Arrival(kind: .reflector(id: r.id), delay: len / c, pathLength: len, gain: g,
                                       direction: o.direction, surfaces: i.surfaces + o.surfaces, key: key))
                }
            }
        }
        return out
    }

    // MARK: - Diffraction around wall edges

    /// When the direct line is blocked, the sound that bends around the
    /// nearest wall edges (up to `maxPaths`).
    public func diffractedPaths(source: Vec3, listener: Vec3, maxDistance: Float, maxPaths: Int = 2) -> [Arrival] {
        if map.isVisible(source, listener) { return [] }
        let direct = length(listener - source)
        var cands: [Arrival] = []
        let offsets: [Vec2] = [Vec2(0.03, 0.03), Vec2(-0.03, 0.03), Vec2(0.03, -0.03), Vec2(-0.03, -0.03)]
        for e in map.diffractionEdges {
            for off in offsets {
                let p2 = e + off
                // Height along the straight line, as a first guess of the bending point.
                let d1p = length2(p2 - xy(source)), d2p = length2(xy(listener) - p2)
                let z = source.z + (listener.z - source.z) * d1p / max(d1p + d2p, 1e-6)
                let edge = Vec3(p2.x, p2.y, z)
                guard map.isVisible(source, edge), map.isVisible(edge, listener) else { continue }
                let d1 = length(edge - source), d2 = length(listener - edge)
                let len = d1 + d2
                if len > maxDistance { continue }
                let delta = len - direct
                var g = BandGains.zero
                for b in 0..<3 {
                    // Maekawa: insertion loss = 10·log10(3 + 20 N), Fresnel number N = 2δ/λ.
                    let n = 2 * delta * BandGains.centreFrequencies[b] / c
                    let lossDB = min(10 * log10(3 + 20 * n), 25)
                    g[b] = powf(10, -lossDB / 20)
                }
                g = g * atmosphere.airAttenuation(distance: len) * sphericalSpreading(distance: len)
                let key = 0x5EED &+ Int((e.x * 100).rounded()) &* 7919 &+ Int((e.y * 100).rounded())
                cands.append(Arrival(kind: .diffraction, delay: len / c, pathLength: len, gain: g,
                                     direction: normalize(edge - listener), surfaces: [], key: key))
                break
            }
        }
        cands.sort { $0.pathLength < $1.pathLength }
        return Array(cands.prefix(maxPaths))
    }

    // MARK: - Late reverberation (stochastic rays, diffuse rain)

    public func lateField(source: Vec3, listener: Vec3, directivity: Directivity = .omni,
                          rayCount: Int = 1500, duration: Float = 1.5, binDuration: Float = 0.005,
                          maxBounces: Int = 60, seed: UInt64 = 1) -> LateField {
        let bins = Int((duration / binDuration).rounded(.up))
        var field = LateField(binDuration: binDuration, binCount: bins)
        var rng = FastRandom(seed: seed)
        let maxLen = duration * c
        let airI = atmosphere.absorptionPerMetre  // dB/m
        func airIntensity(_ d: Float) -> BandGains { airI.map { powf(10, -$0 * d / 10) } }
        let rayPower = 4 * Float.pi / Float(rayCount)

        for _ in 0..<rayCount {
            var dir = rng.unitVector()
            let dg = directivity.gain(toward: dir)
            var energy = dg * dg * rayPower
            var pos = source
            var travelled: Float = 0
            var last = -1
            for _ in 0..<maxBounces {
                guard let hit = map.firstHit(origin: pos, direction: dir, maxDistance: maxLen - travelled, ignoring: last) else { break }
                let (idx, d) = hit
                travelled += d
                let p = pos + dir * d
                let surf = map.surfaces[idx]
                var n = surf.normal
                if dot(n, dir) > 0 { n = -n }
                energy = energy * airIntensity(d)
                let mat = surf.material
                let reflected = energy * mat.absorption.map { 1 - $0 }

                // Diffuse rain toward the listener.
                let toL = listener - p
                let dL = length(toL)
                let cosT = dot(n, toL) / max(dL, 1e-6)
                if cosT > 0, map.isVisible(p + n * 1e-3, listener, ignoring: (idx, -1)) {
                    let t = (travelled + dL) / c
                    let bin = Int(t / binDuration)
                    if bin < bins {
                        let i = reflected * (mat.scattering * cosT / (.pi * max(dL * dL, 0.01))) * airIntensity(dL)
                        let sec = LateField.sector(for: p - listener)
                        field.intensity[sec][bin] += i
                    }
                }
                // Continue: diffuse or mirror bounce, chosen by the scattering coefficient.
                if rng.unit() < mat.scattering {
                    dir = rng.lambertian(around: n)
                } else {
                    dir = dir - 2 * dot(dir, n) * n
                }
                energy = reflected
                pos = p + n * 1e-3
                last = idx
                if energy.max < 1e-10 || travelled >= maxLen { break }
            }
        }
        return field
    }

    // MARK: - Theory, for checks

    /// Eyring reverberation time for a closed box (s), per band.
    public static func eyringRT60(volume: Float, surfaceArea: Float, meanAbsorption: BandGains, airDBPerMetre: BandGains, speedOfSound c: Float) -> BandGains {
        var out = BandGains.zero
        for b in 0..<3 {
            let m = airDBPerMetre[b] / (10 * Float(log10(M_E)))  // intensity attenuation coefficient (1/m)
            let a = -surfaceArea * log(1 - meanAbsorption[b]) + 4 * m * volume
            out[b] = 24 * Float(log(10.0)) * volume / (c * a)
        }
        return out
    }
}

@inline(__always) func simdLength(_ v: Vec3) -> Float { length(v) }
