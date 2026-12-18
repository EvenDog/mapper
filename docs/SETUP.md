# Setup: building and running

## What you need

- A Mac with **Xcode 27** (this was built with Xcode 27.0, Swift 6.4, macOS 27 and iOS 27 SDKs).
- For scanning: an iPhone or iPad **with LiDAR** (any iPhone Pro from the 12 Pro on; your 17 Pro qualifies)
  running iOS 17 or later.
- For the dashboard: a Home Assistant install you can copy files to.

No other software is needed. The project has one third-party dependency (a *dependency* is someone
else's code a project pulls in): [Sparkle](https://sparkle-project.org), the Mac app's updater.
Xcode downloads it automatically the first time you build.

Minimum versions the apps accept ("deployment targets"): macOS 14 and iOS 17. iOS 17 is the first
version whose RoomPlan (Apple's room-scanning framework) can combine several rooms.

## The Mac app

1. Open `Mapper.xcodeproj`.
2. Scheme **MapperMac**, destination **My Mac**, press **⌘R**.

Built this way (Debug) it is signed "to run locally", which needs no Apple account. To keep a copy outside Xcode:
**Product → Show Build Folder in Finder**, then drag `Mapper.app` from `Products/Debug` to
Applications.

## The iPhone app (needs a one-time signing setup)

*Signing* is Apple's way of confirming who built an app; an iPhone refuses unsigned apps.
A free Apple ID is enough.

1. In Xcode: **Settings → Accounts → +** and sign in with your Apple ID.
2. In the left sidebar click the blue **Mapper** project, then the **MapperScan** target →
   **Signing & Capabilities**.
3. Tick **Automatically manage signing** and pick your name under **Team**.
4. Change **Bundle Identifier** from `com.mapper.scan` to something only you would use, for
   example `com.yourname.mapperscan`. (Identifiers must be unique across all of Apple's developers.)
5. Plug the iPhone in with a cable and tap **Trust** on the phone.
6. On the phone: **Settings → Privacy & Security → Developer Mode → On** (the phone restarts).
7. Back in Xcode pick scheme **MapperScan**, choose your iPhone as the destination, press **⌘R**.
8. First launch only: on the phone open **Settings → General → VPN & Device Management**, tap
   your Apple ID and choose **Trust**. Then open the app and allow camera access.

Good to know:

- With a **free** Apple ID the app stops opening after 7 days — just press ⌘R again to renew it.
  A paid Apple Developer membership extends that to a year.
- If you ever regenerate the project (below), Xcode forgets steps 3–4. To make them permanent, put
  your identifier in `project.yml` (the line is marked with a comment) and add
  `DEVELOPMENT_TEAM: <your team id>` beside it.
- These signing steps are written from Apple's standard process; **they have not been run on a
  real phone as part of this build** (see TESTING.md).

## Trying the iPhone app without an iPhone

Choose any iPhone *simulator* as the destination and press ⌘R. Simulators have no LiDAR, so the
app offers **Add Simulated Room** instead of scanning. Everything else (naming, lining rooms up,
sharing the file) works.

## Regenerating the Xcode project (rarely needed)

`Mapper.xcodeproj` is generated from `project.yml` by XcodeGen, a tool that was already installed
on this Mac. Only needed if you add or remove source files outside Xcode:

```sh
xcodegen generate
```

## Building from Terminal (optional)

```sh
xcodebuild -project Mapper.xcodeproj -scheme MapperMac build
xcodebuild -project Mapper.xcodeproj -scheme MapperScan -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Updates and releases (Mac app)

The Mac app has **Mapper → Check for Updates…**, and also checks by itself about once a day. It reads
`appcast.xml` from the newest release on GitHub and offers to install a newer version if there is one.
The iPhone app has no updater: it is installed from Xcode, so you update it by pressing ⌘R again.

To publish a new version: raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`, run
`xcodegen generate`, commit and push, then run `zsh Tools/release.zsh`. The script's header explains
each step. It needs the Developer ID certificate and the Sparkle signing key in the login Keychain of
the Mac it runs on, so only the project owner can publish releases.

The app icons are drawn by code: `swift Tools/make-icons.swift` rewrites both icon sets. The picture behind
the icons in the download window is drawn by `Tools/make-dmg-background.swift`.
