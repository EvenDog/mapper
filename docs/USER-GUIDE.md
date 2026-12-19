# User guide: scan → transfer → edit → export

## 1. Scan (iPhone, "Mapper Scan")

1. Tap **New House Scan**, name the house and read the preparation tips. On a LiDAR device,
   tap **Scan First Room** and allow camera access. Without LiDAR, **Add Simulated Room**
   opens the review screen with a sample office.
2. Walk slowly and follow the coaching. Use the small plan and wall, door and window counts
   to spot missing features. Tap **Finish Room** when the outline looks complete.
3. Name the room and check the outline. Blue highlights mark uncertain items. Open **Explore in
   2D and 3D** to inspect them. Tap a wall for length and height or a room for area. Pinch to
   zoom, drag to pan in 2D or orbit in 3D, and use **Display** for units and furniture visibility.
4. Choose **Save & Scan Next Room** to keep rooms in the same coordinate system, or **Save &
   Finish**. If saving fails, keep the review open, resolve the storage issue and retry.
5. Open a saved house to continue. Tap a room name to inspect that room or the combined plan
   to inspect the house. After a new session or tracking interruption, check **Line Up Rooms**.
   Drag the selected room into place, rotate it or use **Snap to Neighbour**.

The house menu lets you rename, duplicate, share, archive or delete a scan. Archiving hides it
from the active list on this device. Renaming changes the display name and leaves the original
filename in Files. Area totals sum the rooms, including any overlap.

The interactive model includes manual placement changes. The optional RoomPlan USDZ uses the
original capture, so use the scan file when transferring corrected placements.

### Marking devices (optional)

- **While scanning:** aim the white **+** at the device, tap **Mark Device**, pick a family
  (Lights and Power, Sensors, Climate and Comfort, Security, Media and Cleaning) and then its kind.
  It lands on the wall, ceiling, floor or furniture RoomPlan has already outlined.
- **Afterwards:** on a house, tap the lightbulb beside a room. Tap the plan to add a device,
  tap a marker to change it, drag a marker to move it.
- **Linking:** in a device's sheet, **Choose from Home Assistant** lists the real entities
  that suit that kind of device: a lock only offers locks (it asks once for your Home Assistant address
  and a long-lived access token, kept in the iPhone's Keychain). For lights and switches, the bolt
  blinks the real device so you can tell which one it is. Nothing else can be blinked.

Marked devices travel inside the scan file and are placed in their rooms when the Mac imports it.

Not yet tested on real hardware: marking while scanning, and a real Home Assistant. They were
checked with automated tests, the simulator and a fake Home Assistant only.

## 2. Transfer to the Mac

**Send to Mac:** with Mapper open on a Mac on the same Wi-Fi, tap **Send to Mac** on a house
(or **Save & Send to Mac** when reviewing a room) and pick the Mac. The Mac asks before
importing. The phone remembers the Mac for next time. The transfer is not encrypted and stays
on your local network. Not yet tested from a real iPhone.

**Adding a device later:** you don't rescan the room. On the phone, open the house, tap the
lightbulb beside the room, tap the plan where the new device is, then **Send to Mac** again. When
the Mac's house already has rooms from that scan, the prompt's button reads **Update** instead of
**Add to**, and only what changed on the phone comes across: new devices are added, ones you
moved, renamed or linked on the phone are updated, ones you deleted on the phone are removed, and
any newly scanned rooms are added. Rooms you already had keep their walls, furniture and position
exactly as you edited them on the Mac, and anything you deleted on the Mac stays deleted. One Undo
(⌘Z) reverses the whole update. The same happens with **File → Import Scan…**.

Other ways:
Use the share button on a house: **AirDrop** to the Mac, **Save to Files** (including iCloud
Drive), or connect by cable and use Finder's Files tab. You get one `.mapperscan` file.
No account or cloud service of ours is involved.

## 3. Edit (Mac, "Mapper")

Start from **File → New** (blank house you can draw by hand), **File → Import Scan…**, or
**File → Load Sample House**. Importing a scan adds its rooms beside whatever is already there
and tells you what it brought in.

The window has three parts: the **list** of rooms, devices and dashboard views on the left, the
**canvas** in the middle, and the **inspector** (details of whatever is selected) on the right.
The switch at the top chooses **2D Plan**, **3D Model** or **Dashboard**; the menu beside it
chooses the whole house or one room. 2D and 3D show the same house — change one and the other follows.

In the list, click the arrow beside a room to see everything in it, grouped by kind: **Doors**,
**Windows**, **Openings**, **Furniture**, **Devices**, **Zones**, **Closets** and **Walls**, each
with a count. Kinds the room has none of are left out. Click any row to select that thing on the
plan, in 3D and in the inspector; click a group's arrow to fold it away (Walls starts folded).
Devices appear both under their room and in the full **Devices** list further down.

The **toolbar** above the canvas holds the tools as icons; rest the mouse on one to see its name.
From left to right: Undo and Redo; the drawing tools (Select, Hand, Draw Walls, Draw Rectangular Room,
Door, Window, Plain Opening, Closet, Zone, Tape Measure); Furniture and Device; Duplicate, Rotate, Delete and
Arrange for whatever is selected; view options (Grid, Snap to Grid and Measurements in 2D; Move, Cutaway,
Ceilings and Save as Dashboard View in 3D); Zoom Out, Zoom In and Zoom to Fit; Import Scan and
Export Dashboard. Buttons that don't apply right now are dimmed. To put the toolbar down the left
side instead, choose **Mapper → Settings… → General → Toolbar → Left**.

- **Drawing walls** — choose the **Draw Walls** tool, then click each corner of the room in turn.
  - The line snaps to existing corners, to 45° and 90° angles, and into line with other corners
    (a dotted guide shows when). Hold **Option** to draw at any angle.
  - For an exact wall, point the mouse the way the wall should go, type its length
    (`12' 6"`, `3.8m`) and press **Return**.
  - Click the first corner again to close the outline — it becomes a room. Double-click, or press
    Return with nothing typed, to stop and leave the walls open (inside an existing room they
    become partitions of that room).
  - **Delete** removes the last corner; **Esc** cancels.
  - To make a new room share a wall with its neighbour, snap its corners to the *outer* corners of
    the neighbour's wall.
  - The **Draw Rectangular Room** tool still drags out a simple box.
- **Dimensions** — measurements on the plan are clickable: click the number, type a new one,
  press Return.
  - A wall's length label resizes the wall.
  - Select a piece of **furniture** to see its gap to the wall on each side; typing a gap slides
    the furniture to that distance.
  - Select a **door or window** to see its distance from each end of the wall and its width.
- **Selecting several things** — furniture and devices can be selected together. Drag a box
  across them, or **Shift-click** to add or remove one; **⌘A** selects everything in view.
  - Drag any one of them to move the whole group; the arrow keys nudge it.
  - **Arrange** on the toolbar lines the group up (left, right, top, bottom or centres), spaces
    three or more evenly, or flips it left-to-right or top-to-bottom. Flipping also swaps the side
    of an L-shaped desk or sectional sofa.
  - **⌘C / ⌘V** copy and paste. Pasting puts the copies beside the originals; click another room
    first and they go into the middle of that room instead. It works between house windows too.
    A copied device is not linked to Home Assistant, so two devices never share one entity.
  - Duplicate, Rotate 90° and Delete act on the whole group.
- **Handles** — a piece of furniture selected on its own shows four square corner handles and a
  round knob in front of it. Drag a corner to resize (the opposite corner stays put); drag the knob
  to turn it in 15° steps, or hold **Option** for any angle.
- **Moving around the plan** — two-finger scroll, or hold **Space** and drag, or use the **Hand**
  tool. (Dragging empty space with Select now draws a selection box instead of sliding the plan.)
- **Tape measure** — choose the **Tape Measure** tool, click where to measure from, then where to
  measure to. The ends catch corners and wall faces, so wall-to-wall distances are exact. It only
  reads a distance; it never changes the house. Click again to measure something else; **Esc** finishes.
- **Grid and snapping** — **Grid** shows or hides the grid lines (1 ft squares, or 0.5 m in metric).
  With **Snap to Grid** on, rooms, corners and furniture you draw or drag land on the grid lines;
  off, they land on the nearest inch or centimetre.
- **Rooms and walls** — select and drag in the plan, or type exact numbers in the inspector:
  wall length, height, thickness. Dragging a room near another snaps them together; walls that
  end up back-to-back become one *shared* wall, and a door placed in it appears in both rooms.
- **Doors and windows** — click the **Door** or **Window** tool, pick a type, then click the
  wall. Doors: hinged, double (French), sliding glass, pocket, bifold, barn, garage. Windows: fixed
  (picture), single/double-hung, casement, sliding. In the inspector you can change the style,
  flip the hinge side, make a door swing out of the room, set width, height, sill height and
  position, or reset to that style's standard size. Each style has its own plan symbol and 3D shape.
- **Furniture** — click the **Furniture** tool to open a picture gallery with a search box (sofas,
  chairs, tables, desks, beds, dressers, cabinets, shelving, appliances, lamps), click a piece,
  then click where it goes. Afterwards you can move, rotate, resize by number, recolour, duplicate or delete.
  Some pieces are *adjustable*: select one and use the **Shape** section of the inspector. An
  L-shaped desk or sectional sofa lets you choose which side the return/chaise is on and how deep
  each part is; sofas, beds, shelving, dressers, cabinets, wardrobes and kitchen counters let you
  set the number of cushions, pillows, shelves, drawers or doors.
  **Replace** swaps a scanned blob for a library item while keeping its place, its size if you
  want, and any device attached to it.
- **Finishes** — each wall has an inside and outside colour. Each room has flooring: wood, tile,
  carpet or concrete, with colour, scale and direction, or your own photo as the texture.
- **Views** — in 2D drag to pan and scroll/pinch to zoom; in 3D drag to orbit. Hide ceilings or
  individual walls to see inside.
- **Units** — feet and inches or metric; type either (`12' 6"`, `3.8m`).
- **Undo / redo** — ⌘Z / ⇧⌘Z. **Saving** is automatic, like other Mac document apps.

### Floors

A new house has one floor. To add another, choose **Add → Floor…** at the bottom of the list on the
left (or **Add Floor…** in the panel on the right when nothing is selected). You are asked how it
should start:

- **Copy Layout** gives it the same rooms as the floor below as bare walls (no doors, windows,
  furniture or devices), ready to rearrange.
- **Start Empty** gives a blank floor. The floor below shows through faintly so you can line walls up.

Switch floors with the **Showing** menu in the title bar, which lists each floor with its rooms
beneath it. The list on the left, the plan and the 3D model all show the chosen floor. Rename or
delete floors in the right-hand panel when nothing is selected; deleting a floor also deletes its
rooms, devices and dashboard views (Undo brings them back). A scan you import joins the floor
being shown. Each floor gets its own dashboard views; a room view's home button goes back to the
view of its own floor.

### Adding a corner to a wall

To put a jog, bay or angled section into a room, **double-click the wall** where the corner
should go (or select the wall and click **Add a Corner in the Middle**). The wall becomes two
walls; drag the square handle on the new corner to reshape the room. Doors and windows stay on
their half. A corner can't go inside a door or window.

### Tracing over an existing floor plan

If you have a picture of a floor plan (a scan, photo or screenshot), you can draw over it:

1. Click empty space so nothing is selected, then **Import Floor-Plan Picture…** in the panel on the right.
2. Mapper switches to **Set Scale**: click the two ends of something whose real length you know
   (a long wall is best), then type that length. The picture is resized so the plan is true to size.
3. Draw walls over it with **Draw Walls**. Adjust **Strength** to fade the picture, or untick **Show**.

Each floor has its own picture. It is saved with the house and never appears in exports.

### Door and window types, shapes and details

The **Door** and **Window** buttons in the tool rail open a menu grouped by how the thing works
(Swinging, Sliding, Folding, Garage; Fixed, Opening, Projecting, Shaped). Pick one, then click a wall.
There are 16 kinds of door and 14 kinds of window, including Dutch, pivot, café, double pocket,
double barn, folding patio and roll-up doors, and awning, hopper, bay, bow, round, half-round,
glass block and louvre windows. The **Opening** button offers a plain or an arched walk-through.

Select a door or window to change its details in the panel on the right. They can be combined freely:

- **Top shape**: square, arched (a gentle curve) or round (a half circle).
- **Sidelights** (doors): a narrow window on one or both sides. The opening widens so the door keeps its size.
- **Transom window above** (doors and plain openings): the opening gets taller to make room.
- **Glass bars**: a grid of small panes, a prairie border, or horizontal bars, on anything with glass.

Shapes, transoms and glass bars show in the 3D model and the dashboard's 3D pictures, where curved
tops are really cut into the wall. On the 2D plan, which looks straight down, they are marked the
way builders' drawings mark things overhead: a dashed curve just outside the wall for an arched or
round top (deeper for round), a dashed line for a transom, and small ticks across the glass for bars.
Bay and bow windows stand out from the outside of the wall in both. In a wall shared by two rooms
they are drawn flat, because there is no outside to project into.

### Stairs, structure pieces, fixtures and outdoors

The furniture library (the sofa button) has these extra groups:

- **Stairs**: straight, L-shaped, U-shaped and spiral, plus short steps and a ramp. An arrow and
  "UP" show which way they climb; L, U and spiral stairs have a setting for which way they turn.
  With more than one floor, a full-height staircase also appears on the floor above as a dashed
  opening marked "DN", so you can draw the upstairs rooms round it.
- **Structure**: round column, square post, half wall, railing, glass railing, ceiling beam,
  skylight, raised platform, wall niche.
- **Kitchen, Bathroom, Utility, Leisure**: base, upper and pantry cabinets, wall oven, range hood,
  breakfast bar, vanities, showers, freestanding tub, water heater, furnace, radiator, piano,
  pool table and more.
- **Outdoors**: deck, patio, porch, fence, gate, driveway, path, lawn, garden bed, tree, shrub,
  swimming pool, hot tub, grill, patio table, car. Click anywhere, inside or outside the house,
  to place one.

Things above head height (upper cabinets, beams, skylights, range hoods) are drawn on the 2D plan
as a dashed outline so they don't hide what is underneath; in 3D they sit at their real height.

An outdoor piece still belongs to a room behind the scenes (the one you clicked in, or the
selected or first room): deleting that room deletes it, and it appears in that room's own views.

### Curved walls

Select a wall and choose **Curve This Wall** in the panel on the right: gentle, medium or a half
circle, bowing out of the room or into it. It stays one wall: the floor follows the curve, the
length shown is measured round the curve, and doors and windows can be placed on it as usual
(each one is flat, as doors and windows in real curved walls are).

- Drag the **round handle** on the middle of a selected curved wall to curve it more or less.
- **Curve depth** in the panel sets exactly how far the middle bows out (a minus number bows into the room).
- **Make It Straight Again** removes the curve. The most a wall can bend is a half circle.

A curved wall between two rooms is not treated as one shared wall, so a door in it is not copied
to the neighbouring room. Houses made in Mapper 0.4.0, where a curve was eight short walls, keep
those short walls.

### Wall niches

**Opening → Wall Niche (Recess)**, then click a wall. A niche is a recess in that room's side of
the wall, half the wall deep; it does not go through, so the room next door is unaffected. Set its
size, height above the floor and top shape (square, arched or round) like any opening.

### Closets

A closet is part of a room, not a room of its own. Choose the **Closet** tool in the toolbar (or
**Add → Closet** under the list, or **Add a Closet** in a room's inspector), pick a kind, then
click the wall it goes against:

- **Inside the room** builds the closet in the room's own floor space, against the wall you click.
  Click near a corner and it goes into the corner.
- **Behind a wall** builds it on the far side of the wall, with a door through the wall.
- **Reach-In** is 5 ft wide and 2 ft deep with a bifold door; **Walk-In** is 6 ft by 5 ft with a
  hinged door.

The closet comes with its door. Resize it like any room (drag its corners, or select a wall and
type a length), and change or move its door like any door. A closet:

- is listed under its room in the list, in the **Closets** group, with its own doors, furniture and devices;
- moves, turns, is duplicated and is deleted together with its room;
- shows whenever its room is shown on its own, including in dashboard views of that room;
- has a small name on the plan and no name on the dashboard;
- counts toward its room's floor area if it is behind a wall (one inside the room is already part of that floor).

**A scanned closet arrives as a room.** Select it and, in the inspector, set **Belongs to** to the
room it is a closet of. Set it back to "Nothing (its own room)" to undo that.

Where a closet uses one of its room's walls (its back, and a side when it is in a corner), no second
wall is built: that side is an **open edge**. Any wall can be made one: select it (open edges are
picked from the **Walls** group in the list) and turn on **No wall here (open edge)** in the
inspector. The room's floor still ends there, but nothing is built, which also suits two open-plan
rooms that run into each other.

### Stairs between floors

A full-height staircase cuts a real opening in the floor above: in 3D the upstairs floor has a hole
the size of the staircase, and (with ceilings shown) so does the downstairs ceiling. On the upstairs
plan the opening is the dashed "DN" outline. Short steps and ramps do not cut anything.

### Labels, dimension lines and layers

- **Label** (the *Aa* button in the tool rail): click where the text should go and type it.
  Drag a label to move it, double-click it to retype it, and use the panel on the right for its
  size, colour, bold and backing. Text size is a real height on the plan, so it zooms and prints
  with the drawing.
- **Dimension Line** (next to the tape measure): click the two ends of what you want measured.
  Unlike the tape measure, the measurement stays on the plan. It catches corners and walls.
  Drag the line to move it nearer or further away, drag a square end handle to measure to a
  different point, or use **Flip to the Other Side**.
- **Layers** (the stacked-squares button): untick furniture, devices, zones, room names, labels
  and dimension lines, or the tracing picture to hide them while you work. Hidden things can't be
  clicked or selected, but they are still saved and exported. The button stays lit while
  anything is hidden.

Labels and dimension lines belong to a floor and are fixed to the spot where you put them: if you
move a room, move its labels too. They never appear on the Home Assistant dashboard.

### Printing a plan to scale (PDF or PNG)

Choose **File → Export Plan as PDF or PNG…** (⇧⌘P), or the printer button in the tool rail.
The sheet shows the page as it will come out. Choose:

- **Show**: a whole floor or one room.
- **Paper** and **Direction** (Automatic turns the page whichever way fits best).
- **Scale**:
  - *Best fit, one page* picks the largest scale found on an architect's ruler that fits
    (such as 1/4" = 1', or 1:50 in metric).
  - *Fill the page* makes the plan as big as the page allows, at whatever scale that is.
  - *An exact scale* from the list keeps that scale and spreads the plan over as many pages as
    it needs, to tape together. Each page says which row and column it is.
- **Include**: furniture, wall lengths, room names, labels and dimension lines, device markers,
  zones, grid.
- **Title strip**: the house and floor name, the scale and a scale bar along the bottom.

**Save PDF…** is best for printing: print it at 100% ("Actual size", not "Fit to page") and a
ruler on the paper reads true. **Save PNG…** makes one picture of the whole plan.

### Home Assistant devices

1. Optional: **Mapper → Settings… → Home Assistant**, enter your Home Assistant address and a *long-lived access
   token* (create one in Home Assistant under your profile → Security). The token is kept in the
   Mac's Keychain and never written into projects or exports.
2. Add a device, choose its room, and pick its entity — search the live list when connected, or
   type an ID such as `light.kitchen_ceiling` when offline. The Device button opens a gallery of
   kinds in five families, and each kind accepts its own entity types:

   | Family | Kinds | Entity types | On the dashboard |
   |---|---|---|---|
   | Lights and Power | ceiling light, lamp, light, plug, switch | `light.` `switch.` | tap switches it |
   | Sensors | motion, door/window, leak, smoke | `binary_sensor.` | icon; tap opens details |
   | Sensors | temperature, humidity | `sensor.` | shows the reading as text |
   | Climate and Comfort | thermostat | `climate.` | shows the current temperature |
   | Climate and Comfort | fan, blind/shade | `fan.` `switch.` / `cover.` | tap switches it |
   | Security | lock, garage door | `lock.` / `cover.` | tap opens details (see below) |
   | Security | camera, doorbell | `camera.` / `binary_sensor.` `event.` | tap opens details (live picture for a camera) |
   | Media and Cleaning | TV, speaker, robot vacuum | `media_player.` / `vacuum.` | tap opens details |

   Markers on the plan are coloured by family and carry a short letter code (Lo = lock, Mo = motion…).
3. Drag the device's marker to where the control should appear; it's independent of furniture
   unless you attach it to a lamp.

The device list flags entity IDs that are empty, malformed, duplicated, or (when connected)
missing or unavailable in Home Assistant.

**Locks and garage doors.** By default a tap on one opens Home Assistant's pop-up, where you press
Lock/Unlock or Open/Close, so a stray touch on a wall tablet can't unlock your door. To make one tap
operate them straight away, click empty space so nothing is selected and switch on **One tap operates
locks and garage doors** in the panel on the right. The choice is saved with the house.

### Zones (areas that light up)

A zone is an area of floor linked to an on/off entity. On the dashboard the area glows while the
entity is on: the pool of light under a lamp, or the area a motion sensor watches.

1. Choose the **Zone** tool on the toolbar and click each corner of the area, starting inside a
   room. Click the first corner again (or press Return, or double-click) to finish. Delete removes
   the last corner; Esc cancels.
2. In the panel on the right, name it, pick the **entity** it follows (`light.`, `switch.`,
   `binary_sensor.`, `fan.` or `input_boolean.`) and a glow colour.
3. Click a zone to select it; drag it to move it, or drag a square corner handle to reshape it.
   Zones also appear under their room in the list on the left, which is the easy way to select a
   room when a zone covers its whole floor.

A zone belongs to its room and moves with it. A zone with no entity is left out of the export.

## 4. Dashboard views and export

In **Dashboard** mode each saved view is one picture your dashboard will show. For each view
choose what it shows (whole house or a room), the style (**3D Dollhouse** or **2D Plan**), the camera
(turn, tilt, zoom, slide), which walls to lower or hide, ceilings, room names, picture size, and
icon size. The preview shows exactly the picture that will be exported with the controls on top.

- Control positions are calculated from the camera. **Drag a control** to nudge it; the nudge is
  remembered and survives re-exports.
- **Simulated states** lets you click controls to see on / off / unavailable styling. This is a
  preview only; nothing is sent to Home Assistant.
- **Zones** show as dashed outlines and glow when their entity is on; with simulated states, click a
  zone (or its device) to light it. In the export each zone is a separate see-through picture.

**File → Export Home Assistant Dashboard…** (or the buttons in the view inspector for one view)
writes a folder named `<House> Dashboard Export`. What to do with it: [HOME-ASSISTANT.md](HOME-ASSISTANT.md).
