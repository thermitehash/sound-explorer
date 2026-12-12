# Hidden Echoes: voice lines

Every line the game speaks, for recording later. This list must match `enum Lines` in
`EchoCave/Feedback/Narrator.swift`: change both together.

Until lines are recorded, the game speaks them with the best installed iPhone voice.

## How to record

- **Voice:** calm, warm, close and unhurried, like someone beside you in a dark, quiet
  room. Never bright or "announcer". A small smile is fine; no drama.
- **Pace:** a little slower than normal conversation. Leave a natural breath between
  sentences.
- **Files:** one file per line, named by its ID (for example `pair-joycon.wav`).
  WAV, 48 kHz, 24-bit, mono. About half a second of room tone before and after.
- **Room:** as dead as possible (a wardrobe full of clothes works). The game adds its own
  gentle room sound.
- Record two or three takes of each and keep the calmest.

## Setup

| ID | When it plays | Line |
|---|---|---|
| `welcome` | App opens | Welcome to Hidden Echoes. |
| `headphones` | App opens without headphones | This game is made for headphones. Please put them on. |
| `pair-joycon` | No controller connected | To connect your Joy-Con 2, press and hold the small round sync button on the side that clips onto the console, until its lights run. I'll chime when I hear it. |
| `touch-fallback` | Still no controller after 20 seconds | No controller yet? You can touch and hold the screen to ping, and use two fingers to walk. |
| `calibrate-forward` | Controller connected | Hold your controller like a torch, pointing straight ahead, and press the A button. |
| `calibrate-turn` | After pointing forward (first run) | Now turn a quarter turn to your right, toward the chime, and press A again. |
| `calibrate-retry` | Quarter turn not detected | Let's try that once more. A quarter turn to your right, then press A. |
| `spin-calibrate` | New controller needs a compass check | One more thing for this controller. Hold it still in front of you, turn around once, a full circle, and press A when you're back. |
| `ready` | Game starts | You're in a cave. Listen. |

## Hints during play

Each plays at most once, only in a quiet moment, when the player seems stuck.

| ID | Stage | Line |
|---|---|---|
| `hint-0` | First ping | Hold the trigger, then let go. The longer you hold, the stronger the echo. |
| `hint-1` | First moth, ahead | A moth is fluttering ahead. Push the stick to walk, then swing to catch it. |
| `hint-2` | Moth to the side | Turn toward the flutter. The stick always walks the way you face. |
| `hint-3` | Find the gap | Somewhere in the wall ahead, the echo goes quiet. That's a way through. |
| `hint-4` | High and low moths | Point higher, or lower. Moths answer when your ping touches them. |
| `hint-5` | Moving moth | This one is moving. Listen for it coming round the crystal. |
| `hint-6` | Exit open | The way out is open. Follow the wind. |

## Other

| ID | When it plays | Line |
|---|---|---|
| `stepping-warning` | Player walks around for real | Let's stay in one spot. The stick does the walking. |
| `locked-notice` | Screen locked during play | Screen locked. I'll keep listening for your controller. |
| `finished` | Level complete | You found your way out. Press A to play again. |

Not for recording: the locked-screen test report ("While the screen was locked...") is a
temporary prototype readout with live numbers and will be removed.
