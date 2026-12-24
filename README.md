# Sim & Preview

Apple simulators and SwiftUI previews in [Tern](https://stencil.so/tern), for Xcode. Two blocks, in the new-tab chooser and the palette.

- **Simulator**: pick an iPhone, iPad, Apple Watch or any other simulator Xcode has and use it inside Tern, with taps and typing. If exactly one is running, it opens right away. Close its page to get back to the list.
- **SwiftUI Preview**: the `#Preview` of the Swift file you saved last, drawn again after every save. Pick another file, preview, appearance or device at the top. "Open With › SwiftUI Preview" on a Swift file stays on that file.

![The Simulator block beside a Swift file](images/simulator.png)

![The SwiftUI Preview block beside a Swift file](images/preview.png)

## Install

Needs macOS, Xcode 27, and [Node](https://nodejs.org) for the Simulator block. Install both yourself; the plugin fetches or builds the rest when it first needs it.

```sh
tern plugin install github.com/kodlian/tern-sim-preview
```

## Built with

- [serve-sim](https://github.com/EvanBacon/serve-sim) by Evan Bacon streams the simulator into the Simulator block and passes on taps and typing. The plugin fetches it with `npx`, which comes with Node.
- **Xcode's own tools** do the rest: `simctl` lists the simulators, and Xcode's MCP server, through `mcpbridge`, draws the previews.
- **Swift**: a small tool that notices saved Swift files, built with your Xcode on first use.
- [Lucide](https://lucide.dev) made the phone icon (ISC License).

## For agents

The [`sim-preview`](skills/sim-preview/SKILL.md) skill tells an agent how to open both blocks, use the simulator and read a preview, in the look and on the device it wants. To give it to omp, from this folder:

```sh
ln -s "$PWD/skills/sim-preview" ~/.omp/agent/skills/
```

## Tests

```sh
swift tests/blocks.swift
```

They run both blocks in a Tern without a window, with stand-ins for Xcode and the simulators, so they touch neither. They take about a minute.

`tests/Trips` is a small app to try both blocks on. It only builds for simulators, so it needs no signing team.

## Good to know

- **Taps do nothing?** Device Hub, when open, can take a simulator's input away. Close the page and press **Repair touch**. It closes the apps running in that simulator.
- **Previews are pictures**, so they can't be tapped or scrolled. The first one builds the project and can take minutes.
- **Watch apps**: their previews can't be shown yet.
- **Xcode asks** before it lets Tern use its tools, and again for each new project folder. If previews say headless mode is off, run `sudo xcrun mcp-server enable` once.

## License

[MIT](LICENSE)
