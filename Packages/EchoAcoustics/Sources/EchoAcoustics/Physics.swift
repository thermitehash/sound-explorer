import Foundation

/// The simulation works in three frequency bands. Every gain, absorption and
/// filter that depends on frequency is stored per band.
///
/// - low:  below 500 Hz   (represented by 250 Hz)
/// - mid:  500 Hz – 2 kHz (represented by 1 kHz)
/// - high: above 2 kHz    (represented by 4 kHz)
public struct BandGains: Equatable, Sendable {
    public var low: Float
    public var mid: Float
    public var high: Float

    public init(_ low: Float, _ mid: Float, _ high: Float) {
        self.low = low; self.mid = mid; self.high = high
    }
    public init(all v: Float) { self.init(v, v, v) }

    public static let one = BandGains(all: 1)
    public static let zero = BandGains(all: 0)
    public static let centreFrequencies: [Float] = [250, 1000, 4000]
    public static let crossovers: (Float, Float) = (500, 2000)

    public subscript(i: Int) -> Float {
        get { i == 0 ? low : (i == 1 ? mid : high) }
        set { if i == 0 { low = newValue } else if i == 1 { mid = newValue } else { high = newValue } }
    }
    public var max: Float { Swift.max(low, Swift.max(mid, high)) }
    public var mean: Float { (low + mid + high) / 3 }

    public static func * (a: BandGains, b: BandGains) -> BandGains { BandGains(a.low * b.low, a.mid * b.mid, a.high * b.high) }
    public static func * (a: BandGains, k: Float) -> BandGains { BandGains(a.low * k, a.mid * k, a.high * k) }
    public static func + (a: BandGains, b: BandGains) -> BandGains { BandGains(a.low + b.low, a.mid + b.mid, a.high + b.high) }
    public static func += (a: inout BandGains, b: BandGains) { a = a + b }
    public func map(_ f: (Float) -> Float) -> BandGains { BandGains(f(low), f(mid), f(high)) }
}

/// The air in the cave. Sets the speed of sound and how much each band is
/// absorbed per metre of travel.
public struct Atmosphere: Sendable {
    /// Degrees Celsius. Caves sit near the yearly average surface temperature.
    public var temperatureC: Float
    /// Relative humidity, 0–100 %. Caves are usually very humid.
    public var relativeHumidity: Float
    /// Pascals.
    public var pressure: Float

    public init(temperatureC: Float = 12, relativeHumidity: Float = 95, pressure: Float = 101_325) {
        self.temperatureC = temperatureC
        self.relativeHumidity = relativeHumidity
        self.pressure = pressure
        self.speedOfSound = Atmosphere.speedOfSound(temperatureC: temperatureC, relativeHumidity: relativeHumidity)
        self.absorptionPerMetre = BandGains(
            Atmosphere.absorptionDBPerMetre(frequency: 250, temperatureC: temperatureC, relativeHumidity: relativeHumidity, pressure: pressure),
            Atmosphere.absorptionDBPerMetre(frequency: 1000, temperatureC: temperatureC, relativeHumidity: relativeHumidity, pressure: pressure),
            Atmosphere.absorptionDBPerMetre(frequency: 4000, temperatureC: temperatureC, relativeHumidity: relativeHumidity, pressure: pressure))
    }

    /// Metres per second.
    public private(set) var speedOfSound: Float
    /// dB lost per metre in each band.
    public private(set) var absorptionPerMetre: BandGains

    /// Speed of sound in moist air. The dry-air term is the ideal-gas
    /// 331.3·√(1+T/273.15); water vapour is lighter than air and adds a little.
    public static func speedOfSound(temperatureC t: Float, relativeHumidity rh: Float) -> Float {
        let dry = 331.3 * (1 + t / 273.15).squareRoot()
        // Approx. +0.1 % per % of water-vapour mole fraction (Cramer 1993, simplified).
        let h = waterVapourMoleFractionPercent(temperatureC: t, relativeHumidity: rh, pressure: 101_325)
        return dry * (1 + 0.0016 * h)
    }

    static func waterVapourMoleFractionPercent(temperatureC: Float, relativeHumidity: Float, pressure: Float) -> Float {
        let T = Double(temperatureC) + 273.15
        let pr = Double(pressure) / 101_325
        let c = -6.8346 * pow(273.16 / T, 1.261) + 4.6151
        let psatRatio = pow(10, c)
        return Float(Double(relativeHumidity) * psatRatio / pr)
    }

    /// Atmospheric absorption from ISO 9613-1 (oxygen and nitrogen relaxation
    /// plus classical absorption), in dB per metre.
    public static func absorptionDBPerMetre(frequency f: Float, temperatureC: Float, relativeHumidity: Float, pressure: Float = 101_325) -> Float {
        let T = Double(temperatureC) + 273.15
        let T0 = 293.15
        let pr = Double(pressure) / 101_325
        let h = Double(waterVapourMoleFractionPercent(temperatureC: temperatureC, relativeHumidity: relativeHumidity, pressure: pressure))
        let frO = pr * (24 + 4.04e4 * h * (0.02 + h) / (0.391 + h))
        let frN = pr * pow(T / T0, -0.5) * (9 + 280 * h * exp(-4.170 * (pow(T / T0, -1.0 / 3.0) - 1)))
        let ff = Double(f) * Double(f)
        let a = 8.686 * ff * (
            1.84e-11 / pr * pow(T / T0, 0.5)
            + pow(T / T0, -2.5) * (
                0.01275 * exp(-2239.1 / T) / (frO + ff / frO)
                + 0.1068 * exp(-3352.0 / T) / (frN + ff / frN)))
        return Float(a)
    }

    /// Amplitude factor per band after travelling `distance` metres
    /// (air absorption only; spreading loss is separate).
    public func airAttenuation(distance: Float) -> BandGains {
        absorptionPerMetre.map { powf(10, -$0 * distance / 20) }
    }
}

/// Spherical spreading: amplitude falls as 1/r (inverse-square law in
/// intensity). Clamped near the source so a sound at the ear does not explode.
public func sphericalSpreading(distance r: Float, reference: Float = 1) -> Float {
    reference / max(r, 0.1)
}
