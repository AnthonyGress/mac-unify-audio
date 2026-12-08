# UnifyAudio

A macOS menu bar app that makes the volume and mute keys work when the output is
an aggregate or multi-output device, such as two Studio Displays combined in
Audio MIDI Setup. It shows the real volume on screen in place of the blank
system display.

It sets the volume of each device inside the aggregate. It never captures or
reroutes audio, so macOS does not show the purple audio-capture dot.

## Install

Needs macOS 26 or later.

1. Install with [Homebrew](https://brew.sh):
   ```sh
   brew tap anthonygress/unifyaudio https://github.com/AnthonyGress/mac-unify-audio
   brew install --cask anthonygress/unifyaudio/unifyaudio
   ```
   Or download the DMG from [Releases](https://github.com/AnthonyGress/mac-unify-audio/releases)
   and drag UnifyAudio to Applications.
2. Open UnifyAudio and follow the welcome window. It takes you to System Settings >
   Privacy & Security > Device Control and Data Access (called Accessibility before
   macOS 27), where you turn on UnifyAudio. The app needs this to take over the
   volume keys.

UnifyAudio checks for updates automatically and marks its menu bar icon with a blue
dot when there is one.

### Build from source

Needs Swift 6.2 or later, from Xcode or the Xcode Command Line Tools.

```sh
Scripts/build-app.sh --install
```

This builds the app, signs it, copies it to `/Applications` and starts it.
Without `--install` it only builds `build/UnifyAudio.app`.

The first build creates a self-signed certificate named "UnifyAudio Dev" in your
login keychain. If macOS asks whether `codesign` may use it, choose Always Allow.

Then turn on the permission as in step 2 above. It is tied to the certificate, so
it should carry over when you rebuild.

## Behavior

- All devices in the aggregate are kept at the same level. If they differ, the
  first key press brings them together.
- When the output has its own volume control, the keys and the system display
  work as usual and UnifyAudio stays out of the way.
- Each key press moves the volume by 1%, 2%, 5% (the default) or 8%. Choose under
  Volume Key Step in the menu.
- Option plus a volume key still opens Sound settings.
- A display that is unplugged and reconnected gets the last level back.
- The volume sound plays if "Play feedback when volume is changed" is on in Sound
  settings.

Quit other apps that take over the volume keys, such as FineTune. Lunar can stay
open.

## Development

```sh
swift package resolve
swift test
```

If the volume keys stop working after a rebuild, reset the permission and grant
it again:

```sh
tccutil reset Accessibility org.zen-labs.UnifyAudio
```

## Release

GitHub Actions builds, signs, notarizes and publishes every version tag. Set it up
once:

1. Run `Scripts/make-update-key.sh` and commit the change to `Resources/Info.plist`.
   Back up the private key as the script explains. Without it you may not be able
   to update existing users.
2. Export your Developer ID Application certificate from Keychain Access, with its
   private key, as a `.p12` file. Create an app-specific password at
   [account.apple.com](https://account.apple.com).
3. Run `Scripts/setup-ci.sh`, which checks both and saves them as GitHub secrets.

For each release:

1. On `dev`, raise both version numbers in `Resources/Info.plist`.
2. Merge `dev` into `main`.
3. Tag `main` with the version:
   ```sh
   git switch main && git pull
   git tag v1.0 && git push origin v1.0
   ```

The [release workflow](.github/workflows/release.yml) then runs the tests, publishes
the DMG as a GitHub release, and commits `Casks/unifyaudio.rb` (Homebrew) and
`appcast.xml` (automatic updates) to `main`. Last, it installs the app with Homebrew
to check the result.

If a run fails because of a secret or an outage, re-run it from the Actions tab. If
the code needs a fix, get it onto `main`, then delete the tag and push it again.

If you protect `main`, the workflow still has to be able to push to it.

`Scripts/release.sh --dry-run` tests the packaging without any credentials. To
redraw the app icon, edit and run `swift Scripts/make-icon.swift`.

## Uninstall

Turn off Launch at Login in the menu and quit the app. If you used Homebrew, run
`brew uninstall --zap --cask unifyaudio`. Otherwise:

```sh
rm -rf /Applications/UnifyAudio.app
defaults delete org.zen-labs.UnifyAudio
tccutil reset Accessibility org.zen-labs.UnifyAudio
security delete-identity -c "UnifyAudio Dev"
```

The last command only applies if you built from source.

## Contributing

Pull requests go to `dev`. See [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md). Report security problems privately, as
described in [SECURITY.md](SECURITY.md).

## License

[AGPL-3.0](LICENSE)
