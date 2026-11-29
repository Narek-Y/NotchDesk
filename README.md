# NotchDesk

Created by **Narek-Y**.

A native macOS notch dashboard written in SwiftUI and AppKit. Built for a 14-inch MacBook Pro and adjustable for your display.

## Features

- Music artwork, title, artist, playback controls and a seek slider.
- Background now-playing updates, including Yandex Music, through MediaRemoteAdapter.
- Mac output volume control.
- Local Codex activity, elapsed task time and remaining usage bars when compatible local data is available.
- An orange indicator for supported pending Codex permission requests using locally configured hooks. Review and answer real requests in Codex; direct Yes/No responses are not implemented.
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
- `CodexApproval.swift`: passive hook-event reader and request lifecycle tracking.
- `Agenda.swift`: calendar integration.
- `Utilities.swift`: tray and camera mirror.
- `Tests/`: regression checks for media state, animation geometry and approval lifecycle.
- `Vendor/`: MediaRemoteAdapter sources, provenance and license.

## Attribution

[MediaRemoteAdapter](https://github.com/ungive/mediaremote-adapter), copyright Jonas van den Berg and contributors, BSD-3-Clause. Its original license is included in `Vendor/mediaremote-adapter/LICENSE` and copied into the built app.

This repository does not contain personal screenshots, recordings, calendar exports, chat databases, credentials, build caches or backup applications.

## Optional approval hooks

Configure trusted `PreToolUse`, `PostToolUse`, and `Stop` command hooks in Codex to run `/usr/bin/python3 "/absolute/path/to/NotchDesk/HookProbe/probe.py"`. Merge these entries with your existing hooks; do not replace unrelated configuration. Review and enable the hooks in Codex settings. See the [official hooks documentation](https://learn.chatgpt.com/docs/hooks).

The script records only event time, event name, tool name and a truncated hash of the session identifier in `.build/hook-probe/events.jsonl`. It does not record prompts, tool arguments or permission decisions. This local log is excluded from Git. The build embeds the checkout's log location in the app; keep the checkout available, or rebuild after moving it.

Detection currently supports `request_permissions` and synchronous `request_user_input` calls. Asynchronous questions and other approval types are not supported. Begin/end events drive the indicator, with Stop cleanup and a 30-minute stale-event timeout. The built-in preview tests appearance only, not integration.

Usage limits are read from recently modified session files across all creation dates, so continuing an older chat does not hide its current quota report. Expired quota windows are not presented as current.
