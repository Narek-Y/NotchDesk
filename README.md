# NotchDesk

Created by **Narek-Y**.

A native macOS notch dashboard written in SwiftUI and AppKit. Built for a 14-inch MacBook Pro and adjustable for your display.

## Features

- Music artwork, title, artist, playback controls and a seek slider.
- Background now-playing updates, including Yandex Music, through MediaRemoteAdapter.
- Mac output volume control.
- Local Codex activity, elapsed task time and remaining usage bars when compatible local data is available.
- An orange approval indicator and Yes/No controls when a clearly identifiable Codex approval prompt is visible to macOS Accessibility. If the prompt cannot be matched, review it in Codex.
- Calendar events and meeting details.
- Temporary file tray: originals remain in their original locations.
- Camera mirror with rectangular full-frame and square cropped previews.
- Developer panel with live size controls, animation duration and copyable settings.
- English interface and a top-anchored opening/closing animation.

## Build and run

Requires macOS 14 or later and recent Apple Command Line Tools with SwiftUI SDK support. Development builds were tested on Apple Silicon; compatibility with other macOS versions is not fully verified.

```sh
xcode-select --install
zsh build.sh dist/NotchDesk.app
open dist/NotchDesk.app
```

The build uses the local compiler architecture and ad-hoc signing. It is not notarized or an App Store distribution. Dependencies are vendored; no package download is required for the build.

```sh
zsh Tests/run.sh
codesign --verify --deep --strict dist/NotchDesk.app
```

## Using the panel

Hover over or click the notch to expand. Use **More → Developer panel** to adjust width and height for expanded, active and idle states. Values are saved locally. **More → Mirror** opens the camera preview; start it explicitly and grant camera access if you want to use it.

The normal panel collapses after five seconds of inactivity. Developer preview remains open while adjusting settings.

Default layout: expanded 600 × 150 pt; active island 245 × 33 pt; idle island 184 × 32 pt; wings 30 pt; artwork 20 pt; animation 0.55 s. The camera reference is 185 × 32 pt. **Reset** restores these values.

## Privacy and permissions

No account, analytics service or project-owned server is required. Music metadata is obtained locally. The optional Yandex artwork fallback requests public track pages and images from Yandex. Apple Music and Spotify fallback controls use Automation permissions; Yandex accessibility fallback uses Accessibility permission. Calendar and camera access are optional. Camera previews are not recorded.

Codex integration reads local session logs and read-only local databases in the current user's `.codex` folder. These files can contain private chat metadata. They are **not included in this repository** and are not uploaded by this integration. The app uses internal Codex schemas which may change. Other AI selections currently show app availability, not verified task progress or account quotas.

MediaRemoteAdapter uses a private macOS interface. Operating-system updates may affect music compatibility. Seek support depends on the player. A full camera frame does not increase the camera's physical field of view.

## Source layout

- `NotchDesk.swift`: app, dashboard, media integration and Codex reader.
- `NowPlaying.swift`: local media helper and track state.
- `PanelAnimation.swift`: anchored window animation.
- `LayoutSettings.swift`: developer size controls.
- `CodexApproval.swift`: local Accessibility detection and guarded approval actions.
- `Agenda.swift`: calendar integration.
- `Utilities.swift`: tray and camera mirror.
- `Tests/`: regression checks for media state and animation geometry.
- `Vendor/`: MediaRemoteAdapter sources, provenance and license.

## Attribution

[MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter), copyright Jonas van den Berg and contributors, BSD-3-Clause. Its original license is included in `Vendor/mediaremote-adapter/LICENSE` and copied into the built app.

This repository does not contain personal screenshots, recordings, calendar exports, chat databases, credentials, build caches or backup applications.
