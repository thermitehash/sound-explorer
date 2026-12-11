# EchoAcoustics

Live sonar acoustics for Echo Cave. Pure Swift (builds on iOS, macOS and Linux);
AVFAudio is used only in `EchoAudioNode.swift`.

## What is simulated

| Effect | How |
|---|---|
| Speed of sound | From air temperature and humidity (default cave: 12 °C, 95 % RH) |
| Spreading loss | 1/r amplitude (inverse-square intensity) |
| Air absorption | ISO 9613-1, per band (250 Hz / 1 kHz / 4 kHz) |
| Surfaces | Per-material absorption and scattering (limestone, wet rock, sand, mud, water, moss, crystal) |
| Echoes | Exact image-source reflections off walls, floor and ceiling, up to 3 bounces, with visibility checks |
| Sonar beam | Directional "torch": broad in the lows, tight in the highs |
| Moths / objects | Sphere scattering: geometric for large, Rayleigh (ka)^4 for small, so small things echo bright |
| Moving reflectors | Echo Doppler from the reflector's velocity |
| Occlusion | Walls block sound; it bends round wall edges (Maekawa diffraction) |
| Reverb | Stochastic ray tracing with diffuse rain, from the real geometry, in 8 directions; tested against Eyring's formula |
| Moving emitters | Continuous delay-line paths, so Doppler and changing reflections come from the geometry |
| Binaural | Brown–Duda spherical head: Woodworth ITD, head-shadow filter, pinna echoes for elevation; head pose applied live |
| Ping charge | Hold to charge, fire on release, ease-out curve capped at 1.2 s; strength sets level (36 dB range), call length and range |

One deliberate exaggeration: `reflectorEchoBoostDB` (default 20 dB) makes creature echoes
loud enough to find at human-audible pitches. Set it to 0 for fully real levels.

## Use

```swift
let engine = EchoEngine(map: CaveMap(walls: walls, ceilingHeight: 5, floor: .sand, ceiling: .limestone))
let node = EchoAudioNode(engine: engine)
avEngine.attach(node.sourceNode)
avEngine.connect(node.sourceNode, to: avEngine.mainMixerNode, format: node.format)

engine.setListener(position: head, yaw: heading, pitch: pitch)    // every frame
engine.addReflector(Reflector(id: "moth", position: p, radius: 0.08, material: .mothFur))
engine.addEmitter(id: "song.moth", position: p, signal: .songMoth(pitch: 2600))
engine.ping(origin: torch, direction: aim, strength: charge.release(at: now)!)
```

## Check it

```
swift test
swift run -c release echo-render demo.wav   # 16 s binaural demo, listen on headphones
```
