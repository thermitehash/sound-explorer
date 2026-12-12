# Echo Cave: design notes

## Goals

- Sound only, through headphones. The screen stays black.
- The player moves for real: turning the body steers, the hand aims and swings,
  reaching up or down points at high or low moths. The stick does the walking, so the
  player stays safely in one spot.
- Start simple and add one new idea at a time. Teach without words where possible:
  the game demonstrates a sound, the player copies it, a reward chime confirms it.
- Speech only where words really help (setup and gentle hints). It is calm, waits for a
  quiet moment, and never cuts into play.
- The voice is the most natural one installed (Premium, then Enhanced, in the player's
  own accent), a little slower than normal with a breath between sentences, warmed and
  softened through the game's audio engine. The cave eases down under it and drifts back.
  For the best voice, download a Premium one on the iPhone: Settings > Accessibility >
  Read & Speak (Spoken Content on older iOS) > Voices > English, e.g. Ava or Zoe (Premium).

## Controls

| Action | Joy-Con 2 (R) | Without a controller |
|---|---|---|
| Charge ping | hold ZR or R | touch and hold |
| Send ping | release (longer hold = stronger, farther echo, max at 1.2 s) | lift finger |
| Aim | point the Joy-Con (or the iPhone until it arrives) | point the iPhone |
| Walk | stick (forward = where your head faces) | two fingers held |
| Catch | swing the controller like a net | swing the iPhone |
| Recentre aim | A | |
| Pause | + or Home | three fingers |

Feedback: rising tone and vibration ticks while charging, a strong tick at full charge,
a thud and buzz when you walk into rock, a light double tap when a moth is within reach,
a chime and pulse when you catch one.

## The level

Two chambers joined by a short passage, with the exit blocked by rubble.

1. **First ping.** The game plays a soft ping, then a strong one. Copy it with a long
   hold. Reward chime.
2. **Moth ahead.** A moth flutters ahead. Walk to it and swing.
3. **Moth to the side.** Turn toward the flutter; the stick walks where you face.
4. **Find the gap.** Scan the north wall: where the echo goes missing, there's a passage.
   A moth waits in the second chamber.
5. **High and low.** One moth near the ceiling, one near the floor: aim up or down.
6. **Finale.** A moth circles the crystal pillar. Catching it brings the rubble down.
7. **Exit.** Follow the wind out. All the moths you caught sing together.

Caught moths orbit your head and sing, so the cave fills with a chord as you go.
Bats sometimes fly over in the big chamber (their calls slowed into hearing range,
with real Doppler as they pass). If you get stuck, the nearest moth calls out louder
after 25 s; after 50 s a short spoken hint plays.

## Safety

The stick moves you, so you stand in one spot. If the phone feels you walking for real
(several steps in a few seconds), a low hum plays and a calm voice reminds you to stay put.

## Research findings (December 2026)

- **Original Joy-Con: no motion on iOS.** Apple's GameController framework reports motion
  for the Pro Controller but not for Joy-Cons, and iOS apps can't read the controller's
  HID reports directly. ([Apple forums](https://developer.apple.com/forums/thread/712394))
- **Joy-Con 2 over Bluetooth LE.** It can be talked to directly with CoreBluetooth,
  including gyro, accelerometer, stick and buttons. This is unofficial and based on
  community reverse-engineering; it is implemented in `JoyCon2BLE.swift` with all
  protocol values as named constants in `JoyCon2Protocol.swift`, and has **not yet been
  tested on hardware**. The gyro scale isn't published, so the game measures it once:
  "turn around a full circle and press A". Joy-Con 2 rumble needs an unpublished packet
  format, so the phone does the vibration for now.
- **Locked screen.** `GCController.shouldMonitorBackgroundEvents` is ignored on iOS, so
  standard controllers likely stop sending input when the screen locks. Audio keeps
  running in the background, and the Joy-Con 2 uses CoreBluetooth with the
  `bluetooth-central` background mode, which may keep it working. The app keeps playing
  when locked and, on unlock, says and saves (Documents/LockedPlayReport.txt) how many
  controller inputs and motion updates arrived while locked. Fallback: a black screen at
  minimum brightness with auto-lock disabled during play.
- **Head tracking.** AirPods Pro/Max head motion via `CMHeadphoneMotionManager`. Without it,
  the aim direction stands in for the head.

## Testing on Monday (Joy-Con 2 arrives)

1. Connect it and play a minute. Then send Documents/JoyCon2-raw.txt (Files app >
   On My iPhone > Echo Cave): it holds the first 300 raw reports, to confirm the byte
   offsets for buttons, stick and motion.
2. Do the full-circle calibration when asked.
3. Lock the screen for 30 s while holding the trigger and moving, then unlock and note
   what the app reports.
