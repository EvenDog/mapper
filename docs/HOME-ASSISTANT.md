# Home Assistant: installing and updating the dashboard

Every export contains its own `README.md` with these steps filled in for your project. This page
explains the idea.

## How it works

The export uses Home Assistant's built-in **Picture Elements** card: a background picture with
live elements positioned on top by percentage. Nothing extra has to be installed in Home
Assistant, and once it's set up the Mac app isn't needed.

- The **picture** never contains device states — it's just the house.
- Each **control** is a live Home Assistant element, so it shows the real state and updates
  when the device is changed anywhere else.

## Export folder

| Item | Purpose |
|---|---|
| `www/mapper/<house>/…jpg` | The background pictures. |
| `www/mapper/<house>/…png` | Transparent room and zone lighting. |
| `www/mapper/<house>/mapper-state-*.svg` | Local animations for fans, lights, blinds and garage doors. |
| `dashboard.yaml` | A whole dashboard, one tab per view. |
| `cards/…yaml` | Each view as a single card, to paste into a dashboard you already have. |
| `preview.html` | Open in a browser to try the layout. States here are **simulated**. |
| `export.json` | A record of what was exported. |
| `README.md` | Install steps for this export. |

## Install (first time)

1. Copy the export's `www/mapper` folder into the `www` folder of your Home Assistant
   configuration (next to `configuration.yaml`). If `www` is new, restart Home Assistant once.
2. **Settings → Dashboards → Add Dashboard → New dashboard from scratch**; set its URL to
   `mapper-home` (the navigation buttons rely on that name).
3. Open it → pencil → ⋮ → **Raw configuration editor**, paste in `dashboard.yaml`, **Save**.

## Using it

- **Tap** a control to toggle. **Press and hold** or **double-tap** for Home Assistant's details
  pop-up (brightness and so on).
- **On**: amber/active colour. **Off**: grey-blue. **Unavailable**: greyed with a red badge.
  **Entity doesn't exist**: Home Assistant's own yellow warning triangle.
- Tabs switch views. On the whole-house view the ⤢ button on a room opens it; the home button returns.
- Suggested start page: the whole-house view on iPad, your most-used room on iPhone. In the
  Companion app you can set a default dashboard per device.

## Updating after changing the house

1. Export again.
2. Copy the new pictures over the old ones (same names).
3. Paste the new `dashboard.yaml` over the old one.

Don't skip step 3: each picture address ends in `?v=…`, a fingerprint of the picture's contents.
A changed picture gets a new fingerprint, which makes browsers and the Companion app fetch it
rather than show a stale cached copy. Entity mappings live in the project, so they're always kept.

## Privacy

Exports contain entity IDs and device names only. Your Home Assistant address and token are never
written to a project, an export, or a log.
