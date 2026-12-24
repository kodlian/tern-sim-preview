---
name: sim-preview
description: Shows Apple simulators and SwiftUI previews in Tern blocks and drives them. Use in Tern to render a #Preview of a Swift file and look at the picture, to show the user a simulator (iPhone, iPad, Apple Watch), or to tap, type, read the screen and take screenshots in one.
---

# Sim & Preview

Works in a Tern pane (`$TERN_PANE` is set) with the Sim & Preview plugin (`tern plugin list` shows `sim-preview`).

## Render a SwiftUI preview

```sh
tern open --json "$PWD/Path/To/View.swift.preview"   # the file's path plus .preview; answers the block's id
tern capture BLOCK --surfaces                         # what the block says
```

It shows the file's first `#Preview` as Xcode would. For another one, put any of these after the file's name, between commas: its place in the file, counting from 1; `light` or `dark`; a device's full name.

```sh
tern open --json "$PWD/Path/To/View.swift,2,dark,iPhone 17e.preview"
```

- A device or preview that isn't there shows in the capture. A device must be one the project's app runs on.
- A watch app's previews can't be shown yet.
- Only the file's name in the capture means it is still rendering. The device's name follows once it is drawn, or what went wrong. A project's first render builds it and can take minutes; later ones take seconds.
- A compile error shows in the capture as `View.swift:16: …`. The last good picture stays below it.
- Open one block per file and keep it: it renders again after every save of a Swift file in the repository. Close it with `tern close BLOCK` when done.
- To look at the picture yourself, read the newest file once the capture names the device:

```sh
ls -t "$TMPDIR"ActionArtifacts/default/RenderPreview/*.png | head -1   # named after the preview, with the time; check it is newer than your change
```

The user can pick another preview, appearance or device in the block.

## Show and drive a simulator

Never take a simulator someone is using. A booted one may be the user's or another agent's: ask, or pick one that is shut down.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # when xcode-select points at the Command Line Tools
xcrun simctl list devices available
tern open "iPhone 17e.simulator"   # name or UDID plus .simulator: boots it, streams it and shows it to the user
```

Then drive it with serve-sim, always with `-d` and its UDID. The user sees everything live.

```sh
S="npx --yes serve-sim@0.1.50"
$S ax -d UDID --refs --text        # what is on screen, each element with a ref
$S tap -d UDID @e2                 # or a point: tap -d UDID 0.5 0.86 (0 to 1 from the top left)
$S type -d UDID "hello"            # US keyboard characters; `paste` for any other text
$S gesture -d UDID '[{"type":"begin","x":0.5,"y":0.8},{"type":"move","x":0.5,"y":0.4},{"type":"end","x":0.5,"y":0.4}]'
$S screenshot -d UDID /tmp/screen.png
```

Install and start apps with `xcrun simctl install UDID App.app` and `xcrun simctl launch UDID BUNDLE_ID`.

- **"Device Hub has disconnected legacy input"**: run `$S repair-input -d UDID`, `$S --kill UDID`, then open the block again. It closes every app running in that simulator, so ask first unless you booted it yourself.
- Never run `serve-sim --kill` without a UDID: it ends everyone's streams.
- Shut down what you booted when done: `xcrun simctl shutdown UDID`. Its stream ends with it.
