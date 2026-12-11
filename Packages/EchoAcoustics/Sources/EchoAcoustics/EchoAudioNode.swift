#if canImport(AVFAudio)
import AVFAudio

/// Connects an `EchoEngine` to AVAudioEngine. The app owns the
/// AVAudioSession and AVAudioEngine; attach `sourceNode` and connect it to the
/// main mixer with `format`.
///
///     let echo = EchoAudioNode(engine: EchoEngine(map: cave))
///     avEngine.attach(echo.sourceNode)
///     avEngine.connect(echo.sourceNode, to: avEngine.mainMixerNode, format: echo.format)
public final class EchoAudioNode {
    public let engine: EchoEngine
    public let format: AVAudioFormat
    public private(set) var sourceNode: AVAudioSourceNode!

    public init(engine: EchoEngine) {
        self.engine = engine
        format = AVAudioFormat(standardFormatWithSampleRate: Double(engine.sampleRate), channels: 2)!
        sourceNode = AVAudioSourceNode(format: format) { [engine] _, _, frameCount, bufferList -> OSStatus in
            let abl = UnsafeMutableAudioBufferListPointer(bufferList)
            guard abl.count >= 2,
                  let l = abl[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return 0 }
            engine.render(left: l, right: r, frames: Int(frameCount))
            return 0
        }
    }
}
#endif
