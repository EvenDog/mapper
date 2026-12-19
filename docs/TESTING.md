# What was tested — and what wasn't

Tested on 18 December 2026 with Xcode 27.0 on macOS 27. Three levels of evidence are kept apart:

- **Automated** — checked by code that you can re-run.
- **Hands-on (simulated)** — driven for real, but with stand-in data or pretend devices.
- **Not tested** — needs hardware that wasn't available.

## Not tested (please read)

| Thing | Why | Risk |
|---|---|---|
| **Scanning with real LiDAR** | No iPhone was connected; simulators have no LiDAR. | The scanning screen and the RoomPlan-to-scan conversion compile against the real SDK but have never processed a real scan. Expect to find bugs here first. |
| **Installing on an iPhone / signing** | Needs your Apple ID and phone. | Steps in SETUP.md are Apple's standard process, unverified here. |
| **AirDrop / Files / iCloud transfer** | Needs a real phone. | The share button exists and was seen in the simulator; an actual transfer wasn't done. |
| **Controlling a physical light or plug** | No real devices. | Low: Home Assistant treats all lights/switches alike. |
| **A real iPad or iPhone screen** | — | Checked in desktop Chrome at iPhone/iPad sizes instead; Safari and the Companion app may differ slightly. |
| **Mac app talking to Home Assistant** (entity search, missing/unavailable check) | Not exercised against the test server. | Code is written against the documented `/api/states` interface but unverified. |
| **Export through the Mac app's menu** | Automating the folder chooser failed twice, so I stopped. | Low: the menu calls the same export function the automated tests run. Please try it once by hand. |
| **USDZ (3D file) export on the phone** | Needs a real scan. | Unverified. |
| **`preview.html`** | Generated and checked by tests for content, not viewed in a browser in its final form. | Low. |

## The nine-step workflow

| # | Step | Evidence |
|---|---|---|
| 1 | Import a scan | Automated (`WorkflowTests`, `ScanImportTests`) with a **simulated** scan; also imported in the Mac app via *Import Sample Scan*. |
| 2 | Correct a dimension, move furniture | Automated. Rotating a room was also done in the app. |
| 3 | Change wall colour and flooring | Automated, including that the exported picture changes. |
| 4 | Assign entities | Automated. |
| 5 | Save and reopen | Automated; and in the app an edit was saved and found in the file on disk. |
| 6 | Export a room and the whole house | Automated; pictures inspected by eye. |
| 7 | Show it in Home Assistant | **Hands-on, real Home Assistant 2026.12.2** running on this Mac, export installed by following its own README. |
| 8 | Toggle and receive state updates | **Hands-on, real Home Assistant, pretend devices** (see below). |
| 9 | Change the house, re-export, keep mappings | Automated; the re-export was also installed in the test server and showed the new pictures. |

### The Home Assistant test in detail

A temporary Home Assistant was started locally with six *template* lights/switches (software-only
stand-ins with the same entity IDs as the sample) — no hardware. Observed:

- All five views loaded with controls on the right furniture.
- Tapping the floor-lamp control turned `light.living_room_floor_lamp` **on** in Home Assistant
  (confirmed by asking Home Assistant directly) and the icon turned amber.
- Turning the kitchen light on **from outside the dashboard** changed its icon without a reload.
- Making the bedside lamp unavailable showed the grey icon with a red badge.
- `switch.kitchen_coffee_maker`, deliberately left undefined, showed Home Assistant's warning triangle.
- Double-tap opened the details pop-up. The room button and home button navigated between views.
- Layout checked at iPhone portrait (393×852), iPhone landscape and iPad sizes.

That test found two problems, both fixed: on a phone-width screen, controls and room names were
too cramped (room views now space controls further apart and carry one large title), and the
default whole-house picture was taller than an iPad in landscape (now 16:10).

The test server was stopped afterwards; it lived in a temporary folder outside this project, and
nothing of it is included here. The screenshot in the README is from this test.

Two changes were made **after** that session and are covered by the automated tests only, not
re-checked by hand: nudged controls now stay "pinned" when neighbours are spread apart, and a
dragged control in the Mac preview lands exactly where it is dropped.

## Automated checks (70)

`cd Packages/MapperCore && swift test`

Save/load round trip; refusing newer file versions; no credential fields in saved projects;
feet-inch and metric parsing; coordinate conversion in 2D and 3D; camera framing, pan and zoom;
agreement between calculated control positions and the 3D renderer (≤ 1 pixel); shared walls and
mirrored doors; wall length edits; room snapping; stable identifiers; scan import; mapping
preservation; per-room device filtering; overlap spreading; YAML content and indentation; skipping
invalid entities; export files and sizes; no device state baked into pictures; re-export in place
with a new cache fingerprint; textures; adjustable furniture (shape settings change the parts, stay in
range, survive save/reopen, and older files still open); door and window styles (standard sizes,
mirroring across a shared wall, drawn once); editable dimensions (furniture gaps, door distances,
wall lengths); turning a drawn outline into a room; and one end-to-end workflow test.

### Mapper Scan update

The updated app compiled and linked directly against the iOS SDK. The UI test type-checked.
The simulator run recorded earlier covered the previous interface. The updated test exercises
simulated review, both preview modes, alignment, sharing controls and deletion confirmation.
Run the **MapperScan** scheme on an iPhone simulator with **⌘U**.

### Review fixes checked December 18, 2026

All 59 core tests and five of eleven rendering tests passed. The six tests that require
Metal for snapshots or projection failed on both the original and changed code. The test
environment reported no Metal device. The 2D export test wrote distinct images, cards and
navigation paths for three colliding names. The SceneKit test checked door geometry in
each room without taking a snapshot.

Both apps compiled and linked directly against the macOS and iOS SDKs. Xcode package
resolution stopped at a nested sandbox restriction. Run `zsh Tests/check-canvas.zsh` from the project root for the Mac checks. These use simulated
events and an offscreen canvas to verify corner ownership, double-click completion,
unchanged dimension text, rejected closes and non-overlapping labels. They also check that importing the
sample three times kept three archives. Earlier storage checks exercised a failed write,
retry, duplicate, rename, reopen, unreadable file and failed deletion.

Additional regression tests cover a shared door dragged past the overlap and back,
corner movement, furniture grazing a wall or approaching a partition end, near-duplicate
corners, opening IDs in older projects, and a large textured floor at thumbnail size.
The canvas uses the base floor color when a texture repeat would cover less than one pixel.

On a LiDAR device, verify live counts and plan updates, save two adjoining rooms without
leaving capture, then background the app during a third room. Confirm restarting leaves the
first two rooms intact and prompts for alignment. Check pinch, orbit and tap measurements,
reopen the scan, and compare its placement against the Mac import.

Undo and redo were tried by hand in the Mac app (undo removed an imported room, redo restored it).

## Added later and only partly checked by hand

- **Adjustable furniture, door and window styles:** automated tests, plus test pictures of every
  piece and style in 2D and 3D that were inspected by eye. The inspector controls were not clicked through.
- **Draw Walls** — Start on an existing corner, then double-click the end of a partition.
  Check for a single new wall. Switch room scope midway through another outline and
  confirm the pending line disappears. Close a crossed outline and check that Delete
  lets you correct it.
- **Dimensions** — Click a measurement and tab to another field. Check that focus moves
  normally and Undo stays unchanged. Try Return and Escape, then edit closely spaced
  door labels at low zoom. Live window focus still needs a manual check.
- **Scanning** — Finish a room, leave from review and check that camera tracking stops.
  New scans can flag curved walls for review. Older files lack this information.
- **Dashboard** — Zoom until a control reaches the image edge, then drag it back into
  view and check that it stays at the drop point.

- **Tool rail, smart-home devices and zones, floors, annotations, plan export (0.3.0)** and
  **door and window types, stairs, fixtures, outdoor pieces (0.4.0):** automated tests, offscreen
  mouse checks and test pictures inspected by eye. None of it was clicked through in the running
  app, and the new device kinds and zones were not tried against a real Home Assistant.
- **Curved walls, wall niches, stair openings, overhead marks on the plan (after 0.4.0):**
  automated tests (arc maths, facets, doors on a curve, splitting, resizing, saving; the floor
  losing exactly a staircase's footprint; a niche opening only the room side of a wall), an
  offscreen mouse check (click a curved wall, drag its round handle, place a door on the curve)
  and test pictures inspected by eye. Not clicked through in the running app. Undo of these
  actions is not covered by any automated check.
  To try by hand: select a wall → Curve This Wall → Medium; drag the round handle; add a door
  and a window to the curve; Add a Corner in the Middle; type a Curve depth; Make It Straight
  Again; undo each step. Opening → Wall Niche on a wall shared by two rooms, and check the other
  room is untouched. Put stairs on the first floor of a two-floor house and look at the upper
  floor in 3D.
- **Closets, open edges and the grouped room list (0.6.0):** automated tests (a closet inside
  the room and one behind the wall: size, position, door, shared door through both wall faces,
  floor areas; a corner closet and one as wide as the wall borrowing the room's walls; closets
  moving, being copied and deleted with their room; a room becoming a closet and back; old house
  files still opening; in 3D, the right walls built, the room's floor leaving out an inside
  closet's patch, and a one-room view including its closets), an offscreen mouse check (click a
  wall with each closet tool, click empty space, drag a room and see its closets follow) and test
  pictures of the plan, the 3D view and the list inspected by eye. Not clicked through in the
  running app; undo is not covered.
  To try by hand: Closet tool → Inside the room → Reach-In, click the middle of a wall and then
  near a corner; Behind a wall → Walk-In; drag the room and check the closets follow; resize a
  closet by a corner; delete the room. In the list, open a room and click a door, a window, a
  device and an open edge; fold and unfold a group. Select a room made by a scan and set
  Belongs to.
- **Scan review and architectural tools** — simulated captures exercise rigid rotation,
  doorway linking and ambiguous matches, overlap rejection, cleanup, marker positioning and
  upper-floor additions. Tests cover resizing shared rooms, geometry and dimension locks,
  railing and half-wall geometry, selective furniture updates, independent comparisons,
  cancelling a review, and a known 3D distance. The Mac scan sheet was rendered offscreen.
  Try the workflow with real LiDAR captures, multiple identical doors and a rescan with changed
  object IDs. Check Shift-dragging a corner, Option-dragging a shared wall and picking two
  surfaces in Walkthrough by hand.
- **Split editor and lighting** — offscreen checks drag furniture in the plan, verify its live
  3D position before mouse-up, and undo the edit in one step. They also check automatic framing
  versus manual zoom, daylight and lamp controls, marker visibility, material quality and that
  lighting adjustments leave the house unchanged. Try dragging the divider, editing from both
  sides, moving the sun and reopening the project in a running window.
- **3D navigation** — offscreen checks cover camera history, cursor zoom, orthographic projection,
  room focus, diagonal walking speed, floor separation, marker height, wall styles, scene reuse
  during navigation and selection, and preserving the original house data. For a hands-on pass,
  try the cube, trackpad zoom, double-clicking furniture, walking after using the inspector,
  returning from an upstairs room, and restoring a favorite after reopening a project.
- **Splitting and joining rooms, room types, furniture between rooms (after 0.6.0):** automated tests
  (a straight, a bent and a corner-to-corner split, with areas, shared walls and doors checked; a
  line that doesn't cross the room changing nothing; closets, zones and partitions shared out;
  merging back to exactly the original room; merging rooms that only partly touch and are turned;
  open plan with the two floors meeting; furniture changing rooms without moving; room types
  guessed from names and setting floors), offscreen mouse checks (draw a wall across a room and
  answer the question each of the three ways; drag a sofa into the other room; join as open plan
  and as one room; hide the colour layer) and test pictures inspected by eye. The two question
  boxes themselves were never shown: the checks answer in their place. Not clicked through in the
  running app; undo is not covered.
  To try by hand: Draw Walls from one wall of a room to the opposite wall and choose each answer;
  rename the new room; drag a chair across into it; select a room → Join with a Neighbouring Room
  and try both answers; change a room's Type and watch its icon, colour and floor; switch
  Layers → Room Type Colours off.
- **Dashboard controls at the picture's edge:** several controls pushed against the left or right
  edge used to land on top of each other; they now spread along the edge (automated test).
- **Phone review screen:** the plan preview's label now follows the name field. Built and covered
  by the simulator tests only as far as the screen still working; the label itself was not looked at.

## Known limitations

- A curved wall between two rooms is drawn by its own room at full thickness and is not shared, so its doors are not copied to the neighbour.
- Doors and windows in a curved wall are flat. A wall cannot bend further than a half circle.
- A niche is always half the wall deep.
- A closet built inside a room is drawn on top of that room's floor: furniture or zones of the room that lie under it are hidden, not moved. Nothing stops a closet behind a wall from overlapping a neighbouring room.
- A closet cannot have a closet of its own, and cannot go against a curved wall.
- Mapper 0.5.0 and earlier open a house with closets but show each closet as an ordinary room, and build walls on open edges.
- A stair opening is the staircase's whole rectangle, with no railing round it, and the stairs below are not shown through it.
- The download's disk image (Mapper.dmg) is not itself notarized; the app inside it is.

- A room can't be split along a curved line, or from or to a curved wall. Merging removes doors and windows in the wall between the rooms without asking about each.
- A room's type colour is only shown on the 2D plan in the editor, not in 3D, on exported plans or on the dashboard.
- Dimensions appear for the selected item only; there are no permanent dimension lines you place yourself.

- Exploded Floors is an editor preview. Exports still show a single floor or room.
- Zone glows and the non-light device kinds (locks, sensors, thermostats…) have not been tried in a real Home Assistant.
- Furniture can be dragged into another room on the same floor, but not to another floor.
- No multi-select.
- Walls shared for only part of their length are detected but the non-overlapping part may draw imperfectly.
- Furniture is simple shapes. The catalogue is built so custom 3D models can be added, but there is no importer yet.
- Undoing a scan import or texture import leaves the room/texture out of the project, and the unused file is dropped at the next save.
- A manually nudged control keeps its offset from its device; after a big camera change you may want **Reset Nudged Positions**.
- The dashboard picture doesn't scroll: a tall picture on a wide screen runs below the fold. Pick a size that matches the device.
- With a free Apple ID the iPhone app must be reinstalled from Xcode every 7 days.

## Floating layout (19 December 2026)

The Mac window was rebuilt so the drawing fills it and the room list, inspector and tools float on top.

- **Automated:** one new canvas check (Zoom to Fit keeps the house inside the area the cards leave
  uncovered). The package tests and the other canvas checks still pass.
- **Hands-on:** the new build was opened with the sample house on macOS 27 in Dark appearance, at the
  smallest window size (1100 × 732). Looked at: 2D Plan, a piece of furniture selected, Split,
  3D Model, Dashboard, and the gear button's house settings. In each, the cards did not overlap and
  the house sat clear of them.
- **Not tested:** Light appearance; macOS 14 and 15 (where the title bar buttons are not drawn as
  glass capsules); full screen; a very wide window; hiding the room list; the More menu; the
  furniture and device pop-ups opening above the dock; dragging in the gaps between cards. Please click through these once by hand.

### Furniture placement and workspace (19 December 2026)

- Package tests use generated OBJ, USDZ, GLB and embedded glTF shapes. They cover saving,
  duplication, replacement, copy between houses, and the geometry produced after reopening.
- Placement tests cover aligned corners, rotated footprints, doorways, open edges, a sofa
  wider than its destination room, tabletop height and possible overlap warnings.
- The Mac checks exercise both AppKit drop destinations using a private pasteboard,
  including preview cleanup, plus placement undo, rotated rooms, sidebar filters and
  panel width limits. Offscreen sample windows show the four sidebar tabs, the contextual
  actions and an orange overlap warning.
- The pasteboard checks simulate the destination callbacks. The complete gesture from a
  SwiftUI library tile with a physical mouse or trackpad still needs a manual check.

### Furniture inspector and selection (19 December 2026)

Package tests check linked width, depth and height edits, minimum sizes, off-diagonal
corner dragging and decoding old furniture without a proportions setting. Offscreen Mac
checks cover the fixed corner, group finish undo and reset, and removal of a furniture
outline without replacing the original material or scene. Sample renders were reviewed
for the single and group inspectors and a selected sofa. Transition timing and keyboard
focus in a live document still need a hands-on check.

### Live Home Assistant states on Mac

The offscreen canvas checks feed synthetic authentication, subscription, snapshot, dimming,
unavailable and removal messages into the stream decoder. They check sensor units, marker
visibility, lamp intensity and restoration of the preview with unchanged camera and project.
A separate temporary loopback server exercised the WebSocket handshake, initial state and
a change using a dummy token. A real installation still needs a manual check. Enable Live
in Devices, change a light from Home Assistant, disconnect the network and reconnect. Check
that the preview clears readings while offline, recovers current states, and stops updating
when Live is disabled. Confirm that selecting and moving markers never operates devices.
