# Security Policy

## Supported versions

Only the latest release gets security fixes.

## Reporting a vulnerability

**Please do not open a public issue.** Report it privately instead:

1. Go to [Security Advisories](https://github.com/AnthonyGress/mac-unify-audio/security/advisories).
2. Click **Report a vulnerability** and fill in the details.

Include what the problem is, what it could allow, how to reproduce it, and your
macOS and UnifyAudio versions.

Once a fix is ready, it goes out in a new release and the advisory is made public.

## Scope

UnifyAudio never captures audio, and it only goes online to check for and download
updates. The parts that matter most for security are:

- **The keyboard permission.** macOS grants broad control with the Accessibility
  permission (Device Control and Data Access on macOS 27). UnifyAudio uses it only
  for an event tap that receives system-defined events, such as media keys. The
  tap does not receive ordinary typing. Any way for another process to misuse this
  permission through UnifyAudio is in scope.
- **Updates.** Released versions use [Sparkle](https://sparkle-project.org) to read
  `appcast.xml` from this repository and download new versions from GitHub
  Releases. Each update is signed with a key whose public half is in the app.
- **The AirPlay Everywhere output.** Turning it on installs a Core Audio driver in
  `/Library/Audio/Plug-Ins/HAL`, after asking for an administrator password. The
  installer only accepts a driver signed with the same certificate as the app. The
  driver sends the sound that macOS plays into it to UnifyAudio over UDP on
  127.0.0.1. Because any process can use that interface, the driver first asks for
  proof of a key. The installer creates the key and stores it where only root and
  Core Audio can read it, and in the user's login keychain. Any way for another
  process of the same or another user to receive the sound, or to have its own code
  installed, is in scope. A process that runs as root can read the key, and that is
  not in scope.
- **Build and release.** `Scripts/make-cert.sh` adds a self-signed code-signing
  identity to the login keychain. The release workflow holds the Developer ID
  certificate and the update key, and publishes the DMG, the update feed and the
  Homebrew cask.

Report problems in macOS itself to [Apple](https://security.apple.com), and problems
in Sparkle to the [Sparkle project](https://github.com/sparkle-project/Sparkle/security).
