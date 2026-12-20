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
- Saved groups contain furniture. A mixed selection of furniture and devices is temporary.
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

### Confirmed light controls

The canvas suite checks light command targets, unsupported device kinds, unavailable states,
and decoding service replies. A temporary loopback server verified both reply/event orders,
duplicate and stale action suppression, rejection, timeout and stopping Live. No real devices
were operated. For a manual check, use a test light in 3D or Split, select its reading, cancel
the confirmation, and verify the state stays unchanged. Confirm an action on that test light
and check that the inspector and scene agree with Home Assistant. Try disabling Live while
a confirmation is open and verify that no pending action carries over after reconnect.

Brightness and room tests cover capability and range checks, combined settings, white
temperature in SceneKit, deduplicated targets, reported groups and partial updates. A
temporary loopback server confirmed combined settings and room service payloads, rejection
of a changed target list, and waiting for the last state update. For a manual test, use a
room with two test lamps. Check slider edits and cancellation send nothing. Confirm the
settings on one lamp, then switch both off from the room and compare the reported states.

### Built-in lighting scenes

Offscreen tests cover Movie Night, Relax and All Off, duplicate mappings, unavailable
lights, grouping by supported settings, temperature bounds and unchanged targets. Temporary
loopback checks exercised mixed dimming capabilities, out-of-order service replies, stale
target lists, rejection, late replies and partial state updates. For a manual check, use
test lamps in two rooms. Confirm the selected scope and listed IDs before applying, verify
Cancel sends nothing, and check that a room scene leaves the other room alone. Change a
target from Home Assistant during review and verify Mapper requires a refresh.

### Scene Manager

Package tests cover older projects, removal of all presets, renamed presets, colors and
pinned scenes across project save/load. Canvas checks exercise Undo, local preview isolation,
RGB payloads and mixed on/off targets. Offscreen AppKit snapshots covered the narrow
sidebar and editor in Dark appearance using the sample house. A temporary loopback HTTP
server verified a GET for a scene configuration, mapping only the matching light. The
WebSocket checks used simulated lights. No real Home Assistant account or devices were used.

For manual coverage, edit a preset, duplicate it, pin it, close and reopen the project,
and preview it from 3D. Try a scene spanning two floors. Verify the review lists all
affected lights before applying. Check permissions on an installation that exposes editable
scenes and compare captured colors against physical bulbs.

### Mapper Scan library and dashboard

All three ScanFlowUITests passed on the iPhone Air simulator with iOS 27. The tests
use simulated rooms and exercise 2D/3D review, the dashboard view switch, reset and
expand controls, room alignment, and opening Send to Mac. The inspector test chooses
Overhead, Opposite and Dusk, captures the result and resets the camera. The device
test cancels a draft, places two lamps from the palette, undoes both, and saves a switch. It finds the switch by name, cancels a
3D edit, toggles the markers, taps the switch in 3D and 2D, saves a change to Lamp,
and previews a move. It checks cancellation and saves a new position, then relaunches
the app, verifies the updated name and opens the existing marker at the new position.
The test report includes screenshots. A Mac transfer and live Home Assistant were not
configured for this run.

A fourth test, testRotatingTheIPadKeepsTheModelAngle, runs only on an iPad simulator and is
skipped on iPhone, which is portrait only. It passed on the iPad (A16) simulator. It orbits
the model, pinches to zoom in, turns the iPad to landscape and back, and saves a screenshot
at each step. The screenshots were compared by eye: the angle and zoom held, and the two
portrait pictures matched. The test itself only checks that the view width changed and
returned. Panning before rotating was not tried.

The three iPhone tests also passed with Reduce Motion switched on in the simulator. With
the accessibility-large text size, the viewer buttons show icons only and fit on one row.
At that size the first test fails one check, because the larger text pushes the room rows
below the bottom of the house screen where the test does not scroll. No simulator smaller
than iPhone Air was available.

On a LiDAR iPhone, check camera guidance, expanding the live plan, recent device choices
and Undo mark. Check room picking in both dashboard modes with a real multi-room scan,
including aligned rooms. With three rooms, choose Dusk, hide furniture and select a
device. Step forward and backward through all rooms in 3D, then in the plan. Check
the order against the room menu, including wraparound. The selection should clear,
the settings should persist and Find device should list only the current room's
markers. Check that Show all restores the whole house and that Reduce Motion
disables the room fade. Try Opposite and Reset in quick succession, including after
panning and zooming. Check that the camera turns around the house with a level
horizon, a drag interrupts the turn, and Reduce Motion makes angle changes instant.
Save a custom angle with the star, quit and reopen the app, and restore the angle
from the same room. Check that a different room and the whole house each have
their own favorite. Replace one and remove it without affecting the others.
Enter Full screen with a device selected. Verify that the markers and card disappear,
the model fills the display, and the exit control clears the camera cutout. Orbit,
zoom and pan. Exit and check the camera, selected device, lighting and room focus.
Orbit through a full turn and check that shared walls lower
on both sides together. Hide furniture while zoomed in, then try all three lighting
options and check that the camera stays put. Check thumbnail scrolling with a larger library and Dark Mode.

### Guided review, rescans and placement

- Run `ScanFlowUITests/testReviewReplacementAndSuggestAlignment` on iPhone and iPad.
  The simulated rescan deliberately marks one object as uncertain. Open its close-up,
  return, replace, compare the earlier plan in Scan History, restore, add a
  second room, review transfer warnings and apply a suggestion.
- Run `ScanChecksTests` for score changes, automatic placement and rejection,
  multi-room transforms, layout warnings and restoration after marker edits.
- On a test house, replace one room six times. Quit and reopen, check the
  latest five versions, then restore the oldest available version. Check that
  marker edits persist. Share a copy and verify it contains only the active rooms.
- Capture a matching doorway with similar wall ends in separate sessions.
  Verify the automatic placement and undo before making other edits. Repeat
  with two similar doorway candidates and check that both remain manual.
- On a house with overlap warnings and a previously remembered test Mac,
  open Send to Mac. Check that nothing transfers without an explicit selection.
- On LiDAR hardware, capture two rooms continuously. Mark a device and link it.
  Start a rescan from a different heading and cancel it. Verify the original
  room is unchanged. Repeat, rotate the new plan to match, replace, reopen and
  check the room order, marker location, link, height and adjoining room.
- Send the replacement to a Mac project with edited walls and devices. Verify that
  unchanged markers keep Mac edits and newly detected furniture is opt-in.
- In a rectangular Mac room try a rotated chair near a doorway, enter a wall gap,
  move flush, undo and redo. Drag a wall slowly with and without Option, then
  cancel with Escape. Check that the previous undo action is still available.

### Mac cleanup, dashboard designer and measurement report

- Run the package tests. `HouseDesignTests` covers cleanup, locked walls,
  nearby and distant rooms, style persistence, YAML output and guarded actions.
  `MeasurementReportTests` checks empty houses and pagination across floors.
  Set `MAPPER_REPORT_SAMPLE=/tmp/MapperMeasurements.pdf` to retain a PDF and
  its dashboard test fixtures for inspection.
- On a copy of an uneven scan, toggle each cleanup option, compare Before and
  After, cancel and check the original. Apply and undo once. Check room positions
  and doors against neighbors and verify the other floors stay untouched.
- In Dashboard, design one marker, switch views, reopen the project and export.
  Check the icon, background, label, tap action and unavailable badge in the
  offline preview. Use simulation for all clicks.
- Export the sample house report. Check floor totals, shared doors, printed
  room dimensions and continuation pages. Repeat with metric units.

### Mac grouping, guides, clearance checks and history

- Run `swift test --package-path Packages/MapperCore`. `PlanRefinementTests`
  covers rigid rotation, independent copied groups, gaps in rotated rooms,
  hinge direction, sliding doors and narrow passages.
- Run `zsh Tests/check-canvas.zsh` for selection, movement, bypass, cancellation,
  version serialization, retained files, history limits and restore/undo.
- Group a table and two chairs, duplicate and rotate the copies. Reopen the file,
  check the two groups are independent and ungroup one. Drag near a wall and
  hold Option. Compare the spacing guides and labels in both unit systems.
- Place a chair at a door and review Check Clearances. Flip the door and repeat.
  Save a named version before cleanup. Restore it, undo, clear history on a copy
  and save. Confirm that the current project's referenced files are present.

### Structure Only, lighting and dashboard checks

- Run `StructureDashboardTests` and `StructureOutputTests` in MapperCore.
  Set `MAPPER_STRUCTURE_SAMPLE` to a PNG path for a sample plan and
  `MAPPER_MOTION_SAMPLE` to a temporary directory for YAML, SVG and HTML fixtures.
- Run `ScanFlowUITests/testStructureOnly` to switch the scan viewer between
  a structure plan, structure model and furnished model.
- The Mac canvas checks cover hidden selection, switching Split back, solar
  elevation and disabling ceiling-light shadows.
- On a test dashboard, check projected markers and room lighting with a real
  Home Assistant client. Confirm the SVG overlay leaves taps on the original
  control and respects Reduce Motion. Verify disconnected state checks offline.
