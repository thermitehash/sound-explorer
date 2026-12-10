import Foundation

/// How a surface treats sound that hits it.
///
/// `absorption` is the energy fraction absorbed per band (Sabine absorption
/// coefficient α). The rest is reflected: `scattering` of the reflected
/// energy is thrown diffusely (Lambert), the remainder bounces like a mirror.
/// Values are typical published coefficients for the nearest real surfaces.
public struct Material: Equatable, Sendable {
    public var name: String
    public var absorption: BandGains
    public var scattering: Float

    public init(name: String, absorption: BandGains, scattering: Float) {
        self.name = name
        self.absorption = absorption
        self.scattering = scattering
    }

    /// Pressure (amplitude) reflection factor per band: √(1 − α).
    public var reflectionAmplitude: BandGains { absorption.map { (1 - min($0, 0.999)).squareRoot() } }
    /// Amplitude of the mirror-like part of the reflection.
    public var specularAmplitude: BandGains { reflectionAmplitude * (1 - scattering).squareRoot() }

    // Rough, dry limestone: hard and bright, some diffusion from its texture.
    public static let limestone = Material(name: "limestone", absorption: BandGains(0.02, 0.04, 0.05), scattering: 0.3)
    // Smooth, wet flowstone: very reflective, ringing.
    public static let wetRock = Material(name: "wet rock", absorption: BandGains(0.01, 0.02, 0.02), scattering: 0.15)
    // Loose sand: soaks up highs.
    public static let sand = Material(name: "sand", absorption: BandGains(0.15, 0.40, 0.55), scattering: 0.5)
    // Clay mud.
    public static let mud = Material(name: "mud", absorption: BandGains(0.20, 0.35, 0.45), scattering: 0.3)
    // Still water: almost a perfect mirror.
    public static let water = Material(name: "water", absorption: BandGains(0.01, 0.01, 0.02), scattering: 0.05)
    // Moss and wet organic matter: soft and dull.
    public static let moss = Material(name: "moss", absorption: BandGains(0.25, 0.55, 0.75), scattering: 0.6)
    // Calcite crystal and stalactite clusters: bright, glassy, scattering.
    public static let crystal = Material(name: "crystal", absorption: BandGains(0.01, 0.02, 0.03), scattering: 0.7)
    // A moth's furry body: absorbs highs (real moths evolved this against bats).
    public static let mothFur = Material(name: "moth fur", absorption: BandGains(0.1, 0.3, 0.5), scattering: 1.0)
}
