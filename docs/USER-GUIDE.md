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

### Marking lights, switches and plugs (optional)

- **While scanning:** aim the white **+** at the device, tap **Mark Device** and pick its kind.
  It lands on the wall, ceiling, floor or furniture RoomPlan has already outlined.
- **Afterwards:** on a house, tap the lightbulb beside a room. Tap the plan to add a device,
  tap a marker to change it, drag a marker to move it.
- **Linking:** in a device's sheet, **Choose from Home Assistant** lists your real lights and
  switches (it asks once for your Home Assistant address and a long-lived access token, kept in
  the iPhone's Keychain). The bolt blinks the real device so you can tell which one it is.

Marked devices travel inside the scan file and are placed in their rooms when the Mac imports it.

Not yet tested on real hardware: marking while scanning, and a real Home Assistant. They were
checked with automated tests, the simulator and a fake Home Assistant only.

## 2. Transfer to the Mac

**Send to Mac:** with Mapper open on a Mac on the same Wi-Fi, tap **Send to Mac** on a house
(or **Save & Send to Mac** when reviewing a room) and pick the Mac. The Mac asks before
importing. The phone remembers the Mac for next time. The transfer is not encrypted and stays
on your local network. Not yet tested from a real iPhone.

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

- **Drawing walls** — choose **Build → Draw Walls**, then click each corner of the room in turn.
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
  - **Build → Draw Rectangular Room** still drags out a simple box.
- **Dimensions** — measurements on the plan are clickable: click the number, type a new one,
  press Return.
  - A wall's length label resizes the wall.
  - Select a piece of **furniture** to see its gap to the wall on each side; typing a gap slides
    the furniture to that distance.
  - Select a **door or window** to see its distance from each end of the wall and its width.
- **Rooms and walls** — select and drag in the plan, or type exact numbers in the inspector:
  wall length, height, thickness. Dragging a room near another snaps them together; walls that
  end up back-to-back become one *shared* wall, and a door placed in it appears in both rooms.
- **Doors and windows** — pick a type from **Build → Door** or **Build → Window**, then click the
  wall. Doors: hinged, double (French), sliding glass, pocket, bifold, barn, garage. Windows: fixed
  (picture), single/double-hung, casement, sliding. In the inspector you can change the style,
  flip the hinge side, make a door swing out of the room, set width, height, sill height and
  position, or reset to that style's standard size. Each style has its own plan symbol and 3D shape.
- **Furniture** — add from the library (sofas, chairs, tables, desks, beds, dressers, cabinets,
  shelving, appliances, lamps), then move, rotate, resize by number, recolour, duplicate or delete.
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

### Home Assistant devices

1. Optional: **Mapper → Settings…**, enter your Home Assistant address and a *long-lived access
   token* (create one in Home Assistant under your profile → Security). The token is kept in the
   Mac's Keychain and never written into projects or exports.
2. Add a device, choose its room, and pick its entity — search the live list when connected, or
   type an ID such as `light.kitchen_ceiling` when offline. Only `light.` and `switch.` entities
   are supported in this version.
3. Drag the device's marker to where the control should appear; it's independent of furniture
   unless you attach it to a lamp.

The device list flags entity IDs that are empty, malformed, duplicated, or (when connected)
missing or unavailable in Home Assistant.

## 4. Dashboard views and export

In **Dashboard** mode each saved view is one picture your dashboard will show. For each view
choose what it shows (whole house or a room), the style (**3D Dollhouse** or **2D Plan**), the camera
(turn, tilt, zoom, slide), which walls to lower or hide, ceilings, room names, picture size, and
icon size. The preview shows exactly the picture that will be exported with the controls on top.

- Control positions are calculated from the camera. **Drag a control** to nudge it; the nudge is
  remembered and survives re-exports.
- **Simulated states** lets you click controls to see on / off / unavailable styling. This is a
  preview only; nothing is sent to Home Assistant.

**File → Export Home Assistant Dashboard…** (or the buttons in the view inspector for one view)
writes a folder named `<House> Dashboard Export`. What to do with it: [HOME-ASSISTANT.md](HOME-ASSISTANT.md).
