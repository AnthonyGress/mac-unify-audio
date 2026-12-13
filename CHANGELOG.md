# Changelog

Each section becomes the notes of that release on GitHub and in the update window. Keep every entry on one line, because GitHub shows line breaks in release notes.

## Unreleased

### Added

- Experimental: play all sound of the Mac on several AirPlay speakers at once, together with speakers connected to the Mac. Turn it on in Settings, then turn on AirPlay Everywhere in the menu and choose the speakers below it. Each speaker and the output of this Mac keep their own volume. The volume keys move them all together, and a volume change on one AirPlay speaker, by Siri, on the speaker or in the Home app, moves only that speaker. The output of this Mac has a slider in the menu. Siri on a HomePod can also pause and resume. In Settings, Sync volumes plays every output at the Mac's volume instead. The Mac's volume then drops to the quietest speaker when speakers first connect, and follows a volume change on one AirPlay speaker. If you installed an earlier test build, UnifyAudio asks once to update its driver.
- With AirPlay Everywhere, an iPhone that shows the speakers shows what Spotify plays: the song, its cover and how far it is. The first time, macOS asks whether UnifyAudio may control Spotify.
- Other apps can change the volume through UnifyAudio, as ZenTV does for its remote: see For other apps in the README.

### Changed

- The menu shows an icon for every item.
- Volume Key Step is now called Volume Steps.
- Click the output's name in the menu to choose another output.
- Control Volume Keys moved from the menu to Settings, and Mute is no longer in the menu. The mute key still works.

## 1.1 - 2026-12-08

### Added

- UnifyAudio offers to create a Multi-Output Device when it finds two or more matching displays or USB speakers, and to switch to one you already have.
- A Settings window. Open it from the menu, or by opening UnifyAudio again while it's running.
- Choose between the UnifyAudio icon and the macOS sound icon in the menu bar, or hide the icon.

### Changed

- The menu bar shows the UnifyAudio icon by default.
- Launch at Login and automatic update checks moved from the menu to Settings.

### Fixed

- The welcome window opens in the center of the screen.

## 1.0 - 2026-12-08

First release.

- The volume and mute keys work with aggregate and multi-output devices.
- An on-screen display shows the real volume in place of the blank system one.
- Volume slider, mute and key steps of 1%, 2%, 5% or 8% in the menu bar.
- Automatic update checks.
