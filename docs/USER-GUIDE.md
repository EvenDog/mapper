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
**Add to**. Review the proposed changes before applying them. You can accept individual
device and furniture changes. Removals and edits to existing furniture start unticked.
One Undo (⌘Z) reverses an accepted update. The same review opens from **File → Import Scan…**.

Other ways:
Use the share button on a house: **AirDrop** to the Mac, **Save to Files** (including iCloud
Drive), or connect by cable and use Finder's Files tab. You get one `.mapperscan` file.
No account or cloud service of ours is involved.

## 3. Edit (Mac, "Mapper")

Start from **File → New** (blank house you can draw by hand), **File → Import Scan…**, or
**File → Load Sample House**. Importing a scan opens a preview before changing your house.

The **canvas** fills the window. The room list floats on the left and the **inspector**
shows the selection on the right. Drag the small handle halfway along either panel’s
inner edge to resize it. Mapper remembers the widths and limits them on smaller windows
to leave space for the drawing.

- The top-left sidebar button hides or restores the room list. The gear opens **House Settings**.
- Click the inspector’s **×** to hide it and keep your selection. Reopen it with the
  right sidebar button in the title bar. This works in **Split** too.
- Press **⇧⌘F** to hide the panels and tools, then press it again to restore them.
- Choose **2D**, **Split**, **3D** or **Dashboard** at the top. The floor menu lets you
  focus on one room. Changes to the plan appear in the 3D model and vice versa.

The sidebar has four tabs. Each has a search box.

- **House** searches the current floor and saved dashboard views. Enter a room name to
  see its contents, or find a piece, opening, zone or device directly.
- **Library** shows 3D thumbnails for built-in furniture and imported project models.
  Choose a category or search by name. Click the heart on a tile to save it on this Mac,
  then the heart beside the category menu to see only favorites. The library stays open
  after placement. In 2D or Split, choose a piece and click the plan. In 3D, choosing a
  piece places it in the current room. Right-click an unused project model to remove it.
- **Devices** groups devices by room on the current floor. Search by room, device name,
  kind or Home Assistant entity ID. **Needs entity ID** finds empty or incorrectly formatted
  IDs. Use **Add Device** to open the picker.
- **Layers** controls plan visibility, grid and snapping, plus 3D cutaway and ceilings.
  These controls share the settings in the bottom-right view options.

In **House**, click the arrow beside a room to see everything in it, grouped by kind: **Doors**,
**Windows**, **Openings**, **Furniture**, **Devices**, **Zones**, **Closets** and **Walls**, each
with a count. Kinds the room has none of are left out. Click any row to select that thing on the
plan, in 3D and in the inspector; click a group's arrow to fold it away (Walls starts folded).
Devices appear both under their room and in the **Devices** tab.

The bottom dock has five buttons. Hover over the smaller tools for details.

- **Select** closes the extra tool row and returns to selection.
- **Build** opens Wall, Room, Door, Window, Opening, Closet and Zone. From 3D it switches to the plan.
- **Furnish** opens the Library tab. **Devices** opens the Devices tab and its add picker.
- **Measure** opens Tape, Dimension and Label in 2D and Split. In 3D it toggles the two-point tape.
- **View options** at bottom right include Hand, Grid, Snap to Grid, Measurements and Layers in
  the plan, and Move, Cutaway, Ceilings and Save as Dashboard View in 3D. In smaller windows
  click the sliders beside the zoom buttons to see these options.
- The inspector has Duplicate, Rotate and Delete. The title bar has Undo, Redo, Export and
  the **More** menu (⋯) with Arrange, Copy, Paste, Import Scan and export options.
- The bottom-left hint explains the active tool. Hover to read the full text.

Zoom to Fit (⌘0) keeps the house clear of the cards.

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
  - **Arrange** in the **More** menu (⋯, top right) lines the group up (left, right, top, bottom or centres), spaces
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
- **Furniture** — click **Furnish** to open a picture gallery with a search box (sofas,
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

### Review a scan on the Mac

Compare **Before** and **Preview**. A single compatible doorway can rotate and position a group
of rooms against an existing wall. Multiple possible matches appear in the placement menu.
Compare the plans, check the door width and choose a match, **Place beside house** or **Keep
scan layout**. Rooms captured in one continuous run stay together. A matched doorway takes the
existing door’s size and style. Automatic placement excludes matches that overlap the existing
floor. An exterior door can look like an interior match, so check the result.

**Clean up new walls and openings** joins nearly straight fragments, removes duplicate
openings and straightens small errors in square corners. Squaring is limited to roughly 2°
and 5 cm of movement. Cleanup skips rooms flagged as curved. Check for angled walls before
accepting it. The review may suggest names from furniture or room proportions. For a likely
closet, pick its parent under **Belongs to**. Check highlighted surfaces, unexpected overlaps,
incomplete outlines, unmatched doors and conflicting heights. Rescan questionable areas or
correct them in the editor.

- **Sending the same scan again** compares device and furniture identifiers with the last
  accepted file. The review can offer a measured size change for a rectangular room.
  It keeps custom finishes, furniture names and existing room placement. Applying some
  changes makes the received file the comparison point for the next update.
- **Scanning an existing room from scratch** creates new identifiers. Import the single room,
  choose **Use scan → Compare furniture** and pick the existing room. Turn the scan in 90°
  steps if needed. Check each suggested change. Pairing uses furniture type and proximity,
  so verify identical chairs and cabinets carefully. This mode updates furniture only.
- **Cancel** leaves the house and scan archive alone. **Import** or **Apply Changes** records
  the original scan and applies the preview as one edit.

### Resize rooms and protect measurements

Select a four-sided rectangular room and type **Inside width** or **Inside depth** in the
inspector. The other side stays fixed. **Shift-drag** a rectangular corner to keep square
angles. Drag a shared wall to resize adjoining rooms together. **Option-drag** the wall to
move just one face. Furniture stays in place, so check its clearance after shrinking a room.

Select a wall and turn on **Lock wall geometry** to protect its shape and size within the
room. The room itself can still move. **Lock measured points** on a dimension line keeps its
endpoints in place while letting you move the caption away from the wall.

Use **Draw Walls** inside a room to draw a partition. For an unshared wall without openings,
choose **Wall style** in the inspector for a half wall, railing or full wall. Adjust the
height as needed. Railings cannot contain openings.

In the 3D camera menu choose **Measure in 3D** and click two visible surfaces. The orange line
shows straight-line distance including height. Click again to start another measurement or
choose **Done**. Measurements are temporary and unavailable in Exploded Floors.

### Edit in Split view

Choose **Split** to put the plan on the left and the 3D model on the right. Drag the divider
to give either view more space. Both use the same selection, floor or room, inspector and undo
history. Place furniture or draw walls in the plan. To move furniture in 3D, turn on **Move**
and drag it on the right. Turn **Move** off to orbit again.

Zoom each pane independently with the pointer over it. In Split, the rail’s zoom buttons
control the plan and **⌘0** fits both panes. Narrow 3D panes put the camera shortcuts in
the cube menu.

### Preview lighting and finishes

Click the **sun** in the 3D pane. Pick Morning, Day, Sunset or Night, then adjust the time,
sun direction and interior brightness. The preview simulates a 6 a.m. sunrise and 6 p.m.
sunset. It does not use your location, date or live device states. Furniture lamps and light
devices illuminate nearby surfaces. Hide the device markers for a clear view of the room.
To change the actual floor or furniture finish, select it and use the inspector.

Turn off **Detailed materials and contact shadows** for a lighter rendering workload.
Lighting settings belong to this editor window. They do not change the house file, plan
exports or dashboard pictures.

### Explore in 3D

Open **3D**. The menu at the top left of the canvas starts in **Dollhouse**.

- **Dollhouse** — drag to orbit, Option-drag to pan, and pinch or scroll to zoom toward
  the pointer. Turn **Move** off to navigate. Click the cube's Top, Front or Right face to
  line up a view, or use its arrows for quarter turns. The house button frames the current scope.
- **Room focus** — double-click a floor or wall, or choose **Focus Room** in the menu.
  Other rooms fade. Double-click furniture to orbit around that piece. **Return to Floor**
  clears the focus. The title bar's **Showing** menu still controls which rooms are loaded.
- **Isometric** — starts at an equal-angle view with parallel lines kept parallel.
  Drag to change the angle while keeping the parallel projection.
- **Walkthrough** — starts 1.6 m above the floor in the selected room if possible.
  Drag to look around. Use W/S to move forward and back, A/D to step sideways, and Esc to
  exit. Click the canvas to regain keyboard focus after using the inspector. You can pass
  through walls or furniture. Use **Showing** to change floors.
- **Exploded Floors** — available with two or more floors. All floors appear together,
  with extra space between them. Double-click a room to visit it. Move and dashboard camera
  capture are unavailable here and in Walkthrough.

Click the minimap to move the camera target or your walking position. Its arrow shows the
view direction. The map button hides it. Use the back and forward arrows to revisit cameras.
The star saves named cameras on this Mac for the current project and floor or room.
Dashboard pictures still use their own framing and perspective.

The layers button beside the camera menu offers **Smart** (fade nearby facing walls down
to a base strip), **Glass** (see through walls), **Cut height** (adjustable solid wall
outlines) and **Full**. Walkthrough uses full walls. Individually hidden walls stay low.
Hide ceilings for a clear view from above.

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

The **Door** and **Window** buttons in the tool dock open a menu grouped by how the thing works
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

### Importing furniture on Mac

Open **Furnish → Import 3D Model…**. Choose a static USDZ, triangulated OBJ, GLB or
glTF 2.0 file. For glTF, embed the buffers and export uncompressed triangles without
skins or required extensions. Keep the file under 32 MB and at most 100,000 triangles.

Drag the preview to inspect the shape. Check the width against a real measurement,
especially for OBJ files, which often lack units. Entering a width such as `90cm`
scales all three dimensions together. Models with a longest side outside 5 cm to 10 m
start with that side scaled to 1 m. Give the piece a name and click **Import**.

- In 2D or Split, click in a room to place it. In 3D, it goes in the current room.
  With no room yet, the model stays in **Project models** for later.
- Select a piece to edit its size, height above the floor, color or finish. A plan
  shows its rectangular footprint. The 3D view and 3D dashboard renders use the
  imported shape with one Mapper finish. Original textures and animations are omitted.
- To fit a model to an existing scan, select the scanned item and choose **Replace With…**.
  The scanned dimensions and device links stay in place.
- Each imported shape travels with the house file. Choose it again from **Project models**
  to reuse it, or copy and paste a placed piece into another house. Remove all placements
  before removing the model from the gallery.

### Stairs, structure pieces, fixtures and outdoors

The furniture library (the sofa button) has these extra groups:

- **Office & Media** includes a monitor, laptop, printer, PC tower, turntable, tower speaker,
  soundbar and projection screen. Adjust **Above floor** to match your actual desk or shelf.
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

A closet is part of a room, not a room of its own. Choose the **Closet** tool in the tool dock (or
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

### Splitting and joining rooms

**To split a room in two**, choose **Draw Walls**, click on one of the room's walls, click any
corners you want along the way, and finish on another of its walls (double-click the last point).
Because the wall runs right across the room, Mapper asks:

- **Split into Two Rooms** makes two rooms. The bigger part keeps the name and dashboard views; the
  other is named with a number ("Living Room 2") and is selected so you can rename it. Furniture,
  devices, zones, doors, windows and closets stay on the side they are on.
- **Keep as One Room** adds the wall as a partition inside the one room, as before.

A split can't start or end inside a door or window, or on a curved wall.

**To join two rooms**, select one, and in the inspector choose **Join with a Neighbouring Room** and
pick the other. Mapper asks:

- **Make One Room** removes the wall between them. The room you started from keeps its name and
  floor and takes in the other's furniture, devices, zones and closets. If the rooms only touch
  along part of a wall, the rest of that wall stays.
- **Keep Two Rooms, No Wall** leaves both rooms with their own names and floors but builds no wall
  between them (open plan). Each floor is carried on to the middle of where the wall was.

Either way, doors and windows in the wall between them are removed.

### Room types

Each room has a **Type** in the inspector: Living Room, Kitchen, Dining Room, Bedroom, Bathroom,
Hallway / Entry, Office, Laundry, Garage, Utility / Storage or Porch / Patio. Left on **Automatic**,
the type is read from the room's name ("Main Bathroom" is a bathroom, "Bedroom 2" a bedroom). The
type gives the room:

- its icon in the list on the left;
- a faint colour over its floor on the 2D plan (switch it off with **Layers → Room Type Colours**;
  it is never on exported pictures or the dashboard);
- that type's usual floor, the first time you choose a type, if you haven't changed the room's
  floor yourself (tile for a kitchen or bathroom, carpet for a bedroom, concrete for a garage).

### Furniture inspector

Select a piece and click its name or the pencil in the inspector header to rename it.
Press Return to keep the name or Escape to cancel. The room name appears underneath.

- **Dimensions** controls width, depth and height. **Lock proportions** keeps the current
  ratio between all three when you change a number or drag a corner on the plan. The
  opposite corner stays fixed during a drag. Mapper saves this setting with each piece.
  **Reset** restores the catalog or imported model size.
- **Appearance** has a custom colour picker, preset colours and six material samples.
  Choosing a material preserves the colour. **Reset Finish** restores each piece’s
  default colour and material. Shift-click multiple pieces on the plan to apply a
  colour or material to all of them in one undo step. Selected devices are unaffected.
- Expand **Position** to edit coordinates, elevation or rotation. **Shape** and
  **Attached devices** appear when the selected piece has those settings.
- The 3D editor outlines opaque furniture in blue so you can see its finish. Transparent
  parts retain a selection tint. Selection effects do not appear in dashboard exports.

### Placing furniture and using quick actions

Drag a tile from **Library** to the plan or onto the floor in **Dollhouse** or **Isometric**.
Both panes of **Split** accept drops. The translucent preview shows where the piece will
land. Drop indoors over a visible room. Outdoor pieces can also go outside. Dragging away
from a canvas cancels the preview without editing the house.

You can still click a tile. In 2D, move the pointer over the plan, press **R** to turn
the preview by 90° or use the rotate button in the hint, then click to place. In 3D,
clicking a tile adds it in the current room.

- **Layers → Smart placement** snaps aligned furniture within 12 cm of a straight wall.
  It skips open edges and avoids snapping across a doorway. A monitor, laptop, table lamp
  or other small accessory that fits on a compatible tabletop takes its height. This sets
  the height once. Moving the table later does not move the objects on it.
- Hold **Option** while placing or moving a piece to bypass snapping. Green marks a
  snap or support. Orange warns of a possible overlap with another piece in the room.
  The warning uses rectangular footprints and heights, so check irregular shapes visually.
  You can still place the piece. **⌘Z** undoes the drop.
- With **Select**, choose furniture, a room or a wall to see quick actions beside it in
  the plan or above the dock in 3D and Split. For example, use **Replace** to swap a sofa,
  **Isolate** to focus on a room, or **Split** to add a corner at a wall’s midpoint.

### Moving furniture between rooms

Drag a piece of furniture (or a selected group) onto another room's floor and let go: it now
belongs to that room, with any devices attached to it. In a one-room view it can only be dropped
in that room or its closets.

### Stairs between floors

A full-height staircase cuts a real opening in the floor above: in 3D the upstairs floor has a hole
the size of the staircase, and (with ceilings shown) so does the downstairs ceiling. On the upstairs
plan the opening is the dashed "DN" outline. Short steps and ramps do not cut anything.

### Labels, dimension lines and layers

- **Measure → Label**: click where the text should go and type it.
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

Choose **File → Export Plan as PDF or PNG…** (⇧⌘P), or **More → Export Plan as PDF or PNG**.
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

1. Optional: **Mapper → Settings…**, enter your Home Assistant address and a *long-lived access
   token* (create one in Home Assistant under your profile → Security). The token is kept in the
   Mac's Keychain and never written into projects or exports.
2. Add a device, choose its room, and pick its entity — search the live list when connected, or
   type an ID such as `light.kitchen_ceiling` when offline. The **Devices** dock button opens a gallery of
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

**Live states on Mac.** Save and test your connection in **Mapper → Settings…**. Switch on
**Live states** in the Devices sidebar or the 3D lighting panel (sun icon). This is read-only
and shared across open windows until you switch it off or quit Mapper. The sidebar, inspector,
and 3D markers show readings, including units when available. Mapped lights follow on/off
and reported brightness. **Interior lights** scales the preview. Unlinked lamps stay simulated.
Turn off **Show device markers** to hide readings while keeping the lighting. If the connection
drops, Mapper clears readings and returns to preview lighting while it retries. Turning Live
off also clears readings. Live data stays out of saved projects and exports.

**Locks and garage doors.** By default a tap on one opens Home Assistant's pop-up, where you press
Lock/Unlock or Open/Close, so a stray touch on a wall tablet can't unlock your door. To make one tap
operate them straight away, click empty space so nothing is selected and switch on **One tap operates
locks and garage doors** in the panel on the right. The choice is saved with the house.

### Zones (areas that light up)

A zone is an area of floor linked to an on/off entity. On the dashboard the area glows while the
entity is on: the pool of light under a lamp, or the area a motion sensor watches.

1. Choose **Build → Zone** and click each corner of the area, starting inside a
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
- With **Simulated states** off, the preview uses live states or the last manual snapshot.
- **Simulated states** lets you click controls to see on / off / unavailable styling. This is a
  preview only; nothing is sent to Home Assistant.
- **Zones** show as dashed outlines and glow when their entity is on; with simulated states, click a
  zone (or its device) to light it. In the export each zone is a separate see-through picture.

**File → Export Home Assistant Dashboard…** (or the buttons in the view inspector for one view)
writes a folder named `<House> Dashboard Export`. What to do with it: [HOME-ASSISTANT.md](HOME-ASSISTANT.md).
