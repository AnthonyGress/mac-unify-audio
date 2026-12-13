<img src="Resources/AppIcon.png" width="128" alt="UnifyAudio app icon">

# UnifyAudio

A macOS menu bar app that makes the volume and mute keys work when the output is
an aggregate or multi-output device, such as two Studio Displays combined in
Audio MIDI Setup. It shows the real volume on screen in place of the blank
system display.

It sets the volume of each device inside the aggregate. It never captures audio, so
macOS does not show the purple audio-capture dot.

If you have two or more matching displays or USB speakers, it can also set up the
Multi-Output Device for you. An experimental option plays all sound of the Mac on
[several AirPlay speakers](#playing-on-airplay-speakers-experimental) at once.

<img src="docs/volume-display.png" width="708" alt="The volume display in light and dark mode, showing Dual Studio Display Speakers at 65%">

<img src="docs/welcome.png" width="340" alt="The welcome window, which asks for permission to use the volume keys and offers to play through both Studio Displays"> <img src="docs/settings.png" width="340" alt="The Settings window, with options for the volume keys, menu bar icon and updates">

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
dot when there is one. You can turn this off in Settings, or check yourself with
Check for Updates in the menu. Builds from source don't update themselves.

### Playing through several displays

When UnifyAudio finds two or more matching devices, such as two Studio Displays, and
no Multi-Output Device for them, it offers to create one and make it the sound output.
It asks once for each set of devices; after that, the offer stays in Settings. If you
already have a Multi-Output Device that isn't in use, Settings offers to switch to it.

This works with wired devices whose volume macOS can set. Wireless speakers would play
out of step, so combine those yourself in Audio MIDI Setup if you want to.

### Playing on AirPlay speakers (experimental)

macOS plays the sound of most apps on only one AirPlay speaker at a time. UnifyAudio
can add a sound output named AirPlay Everywhere that plays on several, together with
speakers that are connected to the Mac.

1. In Settings, turn on "Play on several AirPlay speakers". This installs a sound
   driver, which takes an administrator password and stops all sound for a moment.
2. Open the UnifyAudio menu and turn on AirPlay Everywhere. The Mac's sound output
   switches to it, and your AirPlay speakers appear below it. Select every speaker you
   want, but not the Mac itself: that would turn the others off.
3. To play on this Mac too, choose an output under "Also play through" in Settings, such
   as a Multi-Output Device with both of your displays.

To go back to the output you used before, turn off all the speakers, or the checkbox next
to AirPlay Everywhere.

Good to know:

- Sound plays 2 seconds late on all speakers, because AirPlay speakers need time to
  start and stay in sync. UnifyAudio tells apps about the delay, and browsers hold the
  picture back to match. Apps that don't will show their picture too early.
- macOS only lets you choose the speakers yourself, and forgets them when UnifyAudio
  quits. If you turn on AirPlay Everywhere without any, the menu opens for choosing them.
- AirPlay Everywhere only plays while UnifyAudio is running. When you quit UnifyAudio,
  the Mac goes back to the output it used before.
- Each AirPlay speaker and the output of this Mac keep their own level. A speaker keeps
  the level it has when it connects. The output of this Mac has a slider in the menu. When
  you change the volume of one AirPlay speaker, on the speaker, in the Home app or by
  asking its Siri, only that speaker changes. The volume keys move them all together and
  keep the differences, which shrink only at 0% and 100%. At 0% everything is off.
- With Sync volumes on in Settings, the Mac's volume is the volume of every speaker. At
  40%, each AirPlay speaker and the output of this Mac are at 40%, and they keep that
  volume after you switch to another output. When speakers first connect, the Mac's volume
  drops to the quietest of them, so nothing gets louder. Speakers that connect later are
  set to the Mac's volume. This happens about 15 seconds after an AirPlay speaker
  connects, and at once for the output of this Mac. When you change the volume of one
  AirPlay speaker, the Mac's volume follows, and the other speakers with it.
- You can pause and resume what plays on the Mac from a HomePod, by asking Siri or
  tapping it. When the sound comes back, up to a second of it can be missing.
- An iPhone that shows the speakers shows what Spotify plays: the song, its cover and
  how far it is. UnifyAudio asks Spotify for this, so the first time macOS asks whether
  UnifyAudio may control Spotify. After you jump within a song, the iPhone catches up
  within about 5 seconds. For other apps the iPhone shows "Mac audio". It has no volume control
  for these speakers.
- The sound goes from the driver to UnifyAudio and on to your speakers. It isn't
  captured or recorded, so there is no purple dot and no permission to give.
- This uses a part of macOS that Apple doesn't document, so a macOS update may break it.

### Menu bar icon

In Settings, choose between the UnifyAudio icon and the macOS sound icon, which also
shows the volume level. You can also hide the icon. To get back to Settings, open
UnifyAudio again while it's running. A hidden icon returns while an update is waiting.

### Build from source

Needs Swift 6.2 or later, from Xcode or the Xcode Command Line Tools.

```sh
Scripts/build-app.sh --install
```

This also fetches [libASPL](https://github.com/gavv/libASPL), which the Everywhere
driver is built on, if you cloned without submodules.

The script builds the app, signs it, copies it to `/Applications` and starts it.
Without `--install` it only builds `build/UnifyAudio.app`.

The script signs with your Developer ID Application certificate if your keychain has
one. Otherwise the first build creates a self-signed certificate named "UnifyAudio Dev"
in your login keychain. If macOS asks whether `codesign` may use it, choose Always
Allow. To sign with another identity, set `UNIFYAUDIO_IDENTITY` to its full name.

Then turn on the permission as in step 2 above. It is tied to the signing identity,
so it carries over when you rebuild with the same one. If a build is signed
differently, the script warns you, and you need to remove UnifyAudio from the list in
System Settings and turn it on again.

## Behavior

- All devices in the aggregate are kept at the same level. If they differ, the
  first key press brings them together.
- When the output has its own volume control, the keys and the system display
  work as usual and UnifyAudio stays out of the way.
- Each key press moves the volume by 1%, 2%, 5% (the default) or 8%. Choose under
  Volume Steps in the menu or in Settings.
- Option plus a volume key still opens Sound settings.
- A display that is unplugged and reconnected gets the last level back.
- The volume sound plays if "Play feedback when volume is changed" is on in Sound
  settings.

Quit other apps that take over the volume keys, such as FineTune. Lunar can stay
open.

### For other apps

Apps can press the volume keys through UnifyAudio without the keys themselves, as ZenTV does for a
remote it keeps from macOS. Send one request per press to the local message port
`org.zen-labs.UnifyAudio.volume` (`CFMessagePortSendRequest`, any message ID). The request is JSON:
`{"key": "up", "announce": false}`, with `key` one of `up`, `down` or `mute`. With `announce` true
UnifyAudio shows the volume and plays its sound, as for a key; false leaves that to the sending app. The
reply is the volume after the press, `{"level": 0.45, "muted": false}`, or `{}` when UnifyAudio is off or
doesn't set the volume of this output, so the app can do something else. No permission is needed.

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

GitHub Actions builds, signs, notarizes and publishes every new version that reaches
`main`. Set it up once:

1. Run `Scripts/make-update-key.sh` and commit the change to `Resources/Info.plist`.
   Back up the private key as the script explains. Without it you may not be able
   to update existing users.
2. Export your Developer ID Application certificate from Keychain Access, with its
   private key, as a `.p12` file. Create an app-specific password at
   [account.apple.com](https://account.apple.com).
3. Run `Scripts/setup-ci.sh`, which checks both and saves them as GitHub secrets.

For each release:

1. On `dev`, raise both version numbers in `Resources/Info.plist`.
2. In [CHANGELOG.md](CHANGELOG.md), rename "Unreleased" to the version and date, such
   as `## 1.1 - 2026-12-08`.
3. Merge `dev` into `main`. **This publishes the release.**

The [release workflow](.github/workflows/release.yml) then runs the tests, publishes
the DMG as a GitHub release with those notes, tags it, and commits `Casks/unifyaudio.rb` (Homebrew) and
`appcast.xml` (automatic updates) to `main`. Last, it installs the app with Homebrew
to check the result.

Merging to `main` without a new version doesn't release anything.

If a run fails because of a secret or an outage, choose "Re-run failed jobs" in the
Actions tab. If it fails before the release is published and the code needs a fix, get
the fix onto `main`, which starts a new run.

If you protect `main`, the workflow still has to be able to push to it.

`Scripts/release.sh --dry-run` tests the packaging without any credentials. To
redraw the app icon, edit and run `swift Scripts/make-icon.swift`.

## Uninstall

In Settings, turn off "Play on several AirPlay speakers", which removes its driver,
and Launch at Login. Then quit the app. If you used Homebrew, run
`brew uninstall --zap --cask unifyaudio`. Otherwise:

```sh
rm -rf /Applications/UnifyAudio.app
defaults delete org.zen-labs.UnifyAudio
tccutil reset Accessibility org.zen-labs.UnifyAudio
security delete-identity -c "UnifyAudio Dev"
```

The last command only applies if you built from source.

If the app is already gone but AirPlay Everywhere is still among your sound outputs, remove
its driver by hand. This stops all sound for a moment:

```sh
sudo rm -rf /Library/Audio/Plug-Ins/HAL/UnifyAudioEverywhere.driver "/Library/Application Support/UnifyAudio"
sudo killall coreaudiod
```

A Multi-Output Device that UnifyAudio created stays. Remove it in Audio MIDI Setup.

## Contributing

Pull requests go to `dev`. See [CONTRIBUTING.md](CONTRIBUTING.md) and the
[Code of Conduct](CODE_OF_CONDUCT.md). Report security problems privately, as
described in [SECURITY.md](SECURITY.md).

## License

[AGPL-3.0](LICENSE). The AirPlay Everywhere output builds on
[libASPL](https://github.com/gavv/libASPL),
[Cacophony](https://github.com/atawfique21/cacophony) and
[Airlift](https://github.com/jgarms/airlift), all under the MIT license.
