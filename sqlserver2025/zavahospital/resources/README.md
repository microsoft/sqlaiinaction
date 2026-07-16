# resources/ — ZavaHospital presentation assets

Slides and self-contained UI demos used alongside the [`../demo/`](../demo/) scripts.
All UI apps are static HTML — open the `.html` in a browser (no server, no DB);
they fake live data client-side purely for on-screen storytelling.

## Architecture slides

| File | Purpose |
|------|---------|
| `architecture-slide.html` / `.png` | Base opening architecture slide |
| `architecture-slide-amd.html` / `.png` | AMD sponsor variant |
| `architecture-slide-hpe.html` / `.png` | HPE sponsor variant |

Regenerate the `.png` from the `.html` with the **html-slide-to-png** skill.

## UI demos

| Files | Purpose |
|-------|---------|
| `digital-chart.html` / `.js` / `.css` | Bedside digital patient chart UI |
| `clinical-search-app.html` / `clinical-search-script.js` / `clinical-search-styles.css` | Clinical similarity search UI |

## Images

| File | Purpose |
|------|---------|
| `digitial_hospital_flow.png` | Hospital patient-flow diagram |
| `Picture1.png` | Zava logo used by both UI apps |
