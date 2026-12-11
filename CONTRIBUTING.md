# Contributing to UnifyAudio

Thanks for helping. UnifyAudio is small and does one job, so changes that keep it
simple are the most welcome. By taking part you agree to the
[Code of Conduct](CODE_OF_CONDUCT.md).

## Bugs and ideas

[Open an issue](https://github.com/AnthonyGress/mac-unify-audio/issues/new/choose).
For a larger change, do this before writing code. Report security problems
privately, as described in [SECURITY.md](SECURITY.md).

## Pull requests

**Open pull requests against `dev`, not `main`.** `main` holds released code.

1. Fork the repository and branch from `dev`:
   ```sh
   git switch dev
   git switch -c fix/short-description
   ```
2. Make your change. Add tests for logic that doesn't need audio hardware. If users
   will notice the change, add a line under `## Unreleased` at the top of
   [CHANGELOG.md](CHANGELOG.md).
3. Run the tests, then install the app and try it:
   ```sh
   swift package resolve
   swift test
   Scripts/build-app.sh --install
   ```
4. Open the pull request and say which output devices you tested with.

The [README](README.md#build-from-source) covers build requirements and the
keyboard permission.

If `swift test` fails with "plugin for module 'TestingMacros' not found", that is a
problem in the Xcode Command Line Tools, not in your change. Point it to the plugin:

```sh
swift test -Xswiftc -plugin-path \
  -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing
```

## Code

- `Sources/UnifyAudioCore`: finds the output devices and sets their volume.
- `Sources/UnifyAudio`: the app, with the menu, volume keys and on-screen display.
- `Sources/UnifyAudioEverywhere`: receives the sound of the Everywhere output, plays it
  in sync, and installs the driver.
- `Sources/AirPlayRouting`: the private macOS calls for groups of AirPlay speakers.
- `Driver`: the Everywhere output itself, a Core Audio driver built on
  `Vendor/libASPL` by `Scripts/build-driver.sh`. After changing it, raise
  `CFBundleVersion` in `Driver/Info.plist`, or the app won't offer the update.
- `Sources/EverywhereProtocol`: what the driver and the app say to each other. After
  changing it, raise `UAE_PROTOCOL_VERSION` and the driver's version.

Two rules:

- **Never capture audio.** No audio taps, input streams or IO procs. They would
  turn on the purple audio-capture dot. `Scripts/check-no-capture.sh` checks this.
- **Stay out of the way.** When macOS can control the output's volume itself, leave
  the keys alone.

## License

Contributions are licensed under the [AGPL-3.0](LICENSE), like the rest of the
project.
