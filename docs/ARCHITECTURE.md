# Architecture, decisions and file formats

## Assumptions made

- One person, one home, one Mac; no accounts, no server of ours, no subscription.
- A single floor for now. The model already stores a *list* of floors so more can be added later.
- Lights, switches, sensors, climate, covers, locks, cameras, media players and vacuums; zone glows follow on/off entities.
- Dashboards use state icons. Glow effects are a later addition and would not change the format.

## The pieces

```
Packages/MapperCore
 ├─ MapperCore     the house model + all the maths. No drawing, no app code. Runs on Mac and iPhone.
 ├─ MapperRender   turns a house into pictures (2D plan and 3D scene) and writes exports.
 ├─ mapper-sample  a small command-line tool that builds everything in Sample/.
 └─ Tests          51 automated checks.
MacApp   the editor. Uses MapperCore + MapperRender.
ScanApp  the scanner. Uses MapperCore + Apple's RoomPlan.
```

Putting the logic in a shared package (a *package* is a reusable bundle of code) means both apps
agree on what a house is, and the logic can be tested without launching an app.

### Choices, and what they were weighed against

| Decision | Chosen | Why (and the alternative) |
|---|---|---|
| Scanning | Apple **RoomPlan** | Gives walls, doors, windows and furniture as measured objects rather than a raw mesh. Alternative: raw ARKit mesh — far more work to turn into a floor plan. |
| Mac UI | **SwiftUI**, with an AppKit view for the 2D canvas | SwiftUI gives documents, undo, autosave and the inspector nearly for free; precise mouse work is easier in AppKit. |
| 3D | **SceneKit** | Built in, simple, and can render pictures off-screen for exports. RealityKit is newer but is more work for a plain dollhouse view. |
| One model for 2D and 3D | Both views draw from the same `HouseProject` | They can't disagree, because there is only one copy of the truth. |
| Dashboard | Built-in **Picture Elements** card | Nothing to install in Home Assistant. A custom card could look fancier but must be maintained. |
| Transfer | A single file by AirDrop / Files / iCloud Drive | No cloud service needed. |
| Project file | A folder of JSON + images | Readable, diff-able, easy to back up. |
| Xcode project | Generated from `project.yml` | The recipe is short and readable; the generated project is checked in so XcodeGen isn't required. |

### Conventions used everywhere

- Stored units are **metres** and **radians**; feet/inches are display only.
- Plan coordinates are `(x, y)` seen from above; in 3D that is `(x, height, y)`.
- Each room has its own origin and rotation, so moving a room moves everything in it.
- A wall runs along the room's **inside face**; its thickness extends outward.
- Everything has a permanent random identifier (a UUID). Renaming or moving a thing never changes
  it, which is how device mappings and saved views survive edits.

### How a control ends up in the right place

`Camera.swift` contains a small camera model: given a view's settings it converts a point in the
house into a position in the picture. The 3D renderer is given the *same* camera, and a test
confirms the two agree to within one pixel. Then, for each device:

1. project the device's position into the picture → a percentage from the left and top;
2. add the user's manual nudge, if any (that control is then "pinned");
3. push apart controls that would overlap (pinned ones stay put);
4. keep everything inside the picture.

Because positions are recalculated from the model on every export, moving a lamp moves its control,
and mappings are never stored in the export.

## File formats

### `.mapperhouse` — a project (a folder that Finder shows as one file)

```
My House.mapperhouse/
  project.json     the whole house
  textures/        imported flooring images
  scans/           the original .mapperscan files that were imported
```

`project.json` top level: `formatVersion` (currently **1**), `id`, `name`, `units`, `floors`,
`devices`, `views`, `textures`, `scans`, `homeAssistant`.

- `floors[] → rooms[]`: `id`, `name`, `origin`, `rotation`, `walls[]`, `furniture[]`, `flooring`.
- `walls[]`: start/end points, height, thickness, inside and outside colour, `openings[]`
  (doors, windows, openings; a `linkedOpeningID` ties the two halves of a door in a shared wall;
  optional `style`, `hingeAtEnd` and `swingsOut` describe the door/window type — absent in older files,
  which then draw as a plain hinged door or fixed window).
- `furniture[]`: catalogue kind, position, rotation, size, colour, `scanObjectID` if it came from a scan,
  and optional `options` (shape settings of adjustable pieces, e.g. `{"side": 0, "returnDepth": 0.6}`;
  absent means the catalogue defaults, so older files open unchanged).
- `devices[]`: `id`, `name`, `entityID`, `kind`, `roomID`, `position`, `height`.
- `views[]`: scope, style, camera, picture size, hidden walls, per-device nudges.
- `homeAssistant`: dashboard URL name and asset folder only. **Never an address or token.**

The app refuses to open a file with a higher `formatVersion` than it understands, rather than
silently losing data. Exports are always written outside the project folder.

### `.mapperscan` — a scan from the iPhone (one JSON file)

A list of rooms, each with surfaces (walls, doors, windows, openings) and objects, every one with
its RoomPlan identifier, category, dimensions and full position matrix; any manual line-up
offset; and RoomPlan's complete original result, so nothing from the scan is thrown away.

## Credentials

The only secret is the optional Home Assistant token. It is entered in **Mapper → Settings…** and
stored in the macOS Keychain. It is not in projects, exports, sample data, source code or logs —
the app writes no logs — and a test checks that saved projects contain no credential fields.
