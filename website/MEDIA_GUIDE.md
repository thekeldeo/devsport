# Porthole Website Media Guide (Demo Video & Retina Screenshots)

The website ships with a live, animated macOS product preview out of the box—and **automatically switches** to your real recorded video and Retina screenshots the moment you drop them into `website/public/`.

## 1. Spin up the clean demo environment

```bash
# Start mock worktrees (main :5173, feat/billing :5174) and structured API logs (:8080)
./scripts/demo-sandbox.sh start

# Launch Porthole
open build/Porthole.app
```

When finished, clean up with:
```bash
./scripts/demo-sandbox.sh stop
```

## 2. Record & encode the 30-second Hero Demo Video

1. Record a 28–32 second screen clip of Porthole (QuickTime `Cmd+Shift+5` or Screen Studio) following this flow:
   - `0:00–0:06`: Click the Porthole menu bar icon (`: 4`), browse `Dev` worktrees & `Docker` tab.
   - `0:06–0:13`: Open `acme-api :8080` in **Porthole Console**, filter live logs.
   - `0:13–0:20`: Expand JSON/SQL, press `Cmd+Shift+N` → show **Notes** syntax highlighting & folding.
   - `0:20–0:26`: Show **Copy for AI** menu and **Create Project from Selection…** sheet.
   - `0:26–0:30`: Settle cleanly on the Console window for a seamless loop.
2. Install `ffmpeg` if needed (`brew install ffmpeg`) and run:
   ```bash
   ./scripts/encode-demo.sh ~/Desktop/porthole-raw.mov 0.1.0
   ```
   This generates:
   - `website/public/media/demo-v0.1.0.mp4`
   - `website/public/media/demo-v0.1.0.webm`
   - `website/public/media/demo-poster-v0.1.0.jpg`

`HeroDemo.astro` automatically detects `demo-v0.1.0.mp4` on the next build.

## 3. Drop in Retina Feature Screenshots (Optional)

Save 16:10 Retina screenshots into `website/public/images/` with these exact filenames and `FeatureTabs.astro` will render them automatically:

- `website/public/images/shot-menubar-worktrees.png` — Menu bar popover (`Dev` tab with Git worktree grouping)
- `website/public/images/shot-databases-tab.png` — Menu bar popover (`DB` tab showing local + Docker database ports)
- `website/public/images/shot-console-live-logs.png` — Porthole Console streaming live logs
- `website/public/images/shot-notes-ai-export.png` — Notes editor with syntax folding + `Copy for AI`
- `website/public/images/shot-saved-projects-docker.png` — `Create Project from Selection…` / Docker Compose controls
- `website/public/images/og-card.png` — `1200×630` social share card
