# resources/ — ZavaClinIQ presentation assets

Slides and the tablet UI demo used alongside the [`../demo/`](../demo/) scripts.
The tablet UI is static HTML — open the `.html` in a browser (no server, no DB);
it fakes live data client-side purely for on-screen storytelling.

## Tablet UI (visual demo)

| File | Purpose |
|------|---------|
| `tablet-demo.html` | Tablet interface with patient vitals and AI care plan |
| `tablet-app.js` | Auto-types the symptom prompt, simulates AI processing, renders a hardcoded care plan |
| `tablet-styles.css` | Healthcare UI styling |

## Architecture slide

| File | Purpose |
|------|---------|
| `architecture-slide.html` | Single-edge-device architecture diagram (1280×720, 16:9) |
| `architecture-slide.png` | Rendered slide (2560×1440) for full-screen PowerPoint |

Regenerate the `.png` from the `.html` with the **html-slide-to-png** skill.
