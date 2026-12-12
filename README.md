# Sound Explorer: Hidden Echoes

The game was called Echo Cave while in development; the code and project still use that name.

An iPhone game played entirely by sound through headphones. No visuals. Made for blind
players and for anyone who can't look at their phone.

You are in a dark cave looking for lost song-moths. Hold the trigger to charge an echo
ping, aim it by pointing your controller, and let go: the echoes tell you where the walls,
openings and moths are. Walk with the stick, turn your real body to steer, and swing to
catch a moth in your net.

See [docs/DESIGN.md](docs/DESIGN.md) for the design, the level, and what has and hasn't
been tested.

## What you need

- An iPhone with iOS 17 or later, and headphones (AirPods Pro / Max add head tracking).
- A Mac with Xcode 16 or later.
- Optional: a Joy-Con 2 (R). Until it is connected, the iPhone itself is the aiming wand
  and the touch screen works as a stand-in controller.

## Build and run

1. `cp Config/Local.xcconfig.example Config/Local.xcconfig` and put your own Team ID and a
   bundle id prefix in it. That file is ignored by git, so it stays on your Mac.
2. Open `EchoCave.xcodeproj`. (Set your team in Local.xcconfig rather than in Xcode's
   Signing tab, so your Team ID never ends up in the committed project file.)
3. Pick your iPhone as the run destination and press Run.

To run the game-logic tests on the Mac: `cd Packages/EchoCaveGame && swift test`.

## Playing

1. Put on headphones and start the app. The screen stays black.
2. Hold the Joy-Con 2's sync button until its lights run. A chime says it's connected.
   (No controller? Touch and hold the screen to ping; two fingers to walk.)
3. Point straight ahead and press A. On first run, turn a quarter turn right toward the
   chime and press A again. That direction becomes "forward" in the cave.
4. Hold the trigger (ZR or R), let go to ping. Stick to walk. Swing to catch.
   A recentres your aim. + pauses.

## Layout

- `EchoCave/`: the iOS app (audio output, input devices, haptics, speech, setup flow).
- `Packages/EchoCaveGame/`: pure Swift game logic, level, input maths, Joy-Con 2 report
  parser, procedural sounds. Tested with `swift test`.
- `Packages/EchoAcoustics/`: live sonar physics (echo delay, reflection, absorption,
  reverb, binaural output). Built separately; see its own README.
