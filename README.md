# Mapper

### [⬇︎ Download Mapper for Mac (.dmg)](https://github.com/EvenDog/mapper/releases/latest/download/Mapper.dmg)

Open the downloaded file and drag **Mapper** to Applications. Needs macOS 14 or later. The app updates
itself afterwards (**Mapper → Check for Updates…**). The iPhone app is built from source with Xcode; see
[docs/SETUP.md](docs/SETUP.md).

Scan your home with an iPhone, tidy it up on a Mac, and turn it into tappable Home Assistant
dashboards for your iPad and iPhone.

```
iPhone (Mapper Scan)  ──.mapperscan──▶  Mac (Mapper)  ──export folder──▶  Home Assistant
 LiDAR room scans        AirDrop/Files    2D + 3D editor   pictures + YAML    live light/switch controls
```

![The exported sample dashboard running in a test Home Assistant](docs/images/home-assistant-test.jpg)

## New in 0.8.0

- **Mapper Scan** highlights uncertain measurements, suggests room alignments and lets you rescan a saved room while keeping device markers.
- **Edit House → Clean Up Floor** previews corrections to walls, corners and neighboring rooms.
- **Dashboard → Design** customizes icons, labels, colors and tap actions per view. Preview lighting scenes on the Mac before applying them.
- **Export → Measurement Report PDF** creates a floor-by-floor report. [See a sample report](Sample/Sample%20Measurements.pdf).

## What's in this folder

| Folder | What it is |
|---|---|
| `Mapper.xcodeproj` | Open this in Xcode. Contains both apps. |
| `MacApp/` | The Mac editor ("Mapper"). |
| `ScanApp/` | The iPhone scanner ("Mapper Scan"). |
| `Packages/MapperCore/` | Shared code: the house model, maths, rendering, export, and the automated tests. |
| `Sample/` | A furnished sample house, a sample scan, and a ready-made dashboard export. |
| `docs/` | Everything explained (see below). |
| `project.yml` | The recipe `Mapper.xcodeproj` is generated from (by a tool called XcodeGen). |

## Quick start (5 minutes, no iPhone or Home Assistant needed)

1. Open `Mapper.xcodeproj` in Xcode.
2. At the top of the window choose the **MapperMac** scheme and **My Mac**, then press **⌘R** (Run).
3. In the app: **File → Open…** and choose `Sample/Sample House.mapperhouse`.
4. Switch between **2D Plan**, **3D Model** and **Dashboard** at the top of the window.
5. Open `Sample/Sample Export/preview.html` in a browser to see what the dashboard looks like
   (device states there are **simulated**).

Run the automated checks from Terminal:

```sh
cd Packages/MapperCore
swift test                              # expect "All tests passed"
swift run mapper-sample ../../Sample    # rebuilds everything in Sample/
```

## Documentation

1. [docs/SETUP.md](docs/SETUP.md) — building both apps, putting the scanner on your iPhone (signing).
2. [docs/USER-GUIDE.md](docs/USER-GUIDE.md) — scanning, transferring, editing, exporting.
3. [docs/HOME-ASSISTANT.md](docs/HOME-ASSISTANT.md) — installing and updating the dashboard.
4. [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — how it's built, the decisions made, the file formats.
5. [docs/TESTING.md](docs/TESTING.md) — **what was really tested, what was only simulated, and known limitations.**

## Credits

The Library pieces in the "Kenney" groups are the [Kenney Furniture Kit](https://kenney.nl/assets/furniture-kit)
(version 1.0) by Kenney, [www.kenney.nl](https://www.kenney.nl), released into the public domain under
[CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/). `Tools/convert-kenney.swift` packs them into the app.

## Honest status in one paragraph

The Mac editor, the export, and the Home Assistant dashboard have been built and exercised, the
last one against a real Home Assistant server running on this Mac with pretend lights. The iPhone
app compiled against the iOS SDK. Its previous interface was tested with a simulated room. The
new interface still needs a simulator run and **real LiDAR scanning is untested**, and no physical light or plug has been
controlled. Details are in [docs/TESTING.md](docs/TESTING.md).
