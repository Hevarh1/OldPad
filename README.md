<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="OldPad App Icon" />
</p>

# OldPad

A native, zero-dependency **Swift + AppKit + Core Animation + Core Image** recreation of the classic macOS Launchpad — built for crisp 120Hz ProMotion smoothness, real desktop wallpaper blur, native Liquid Glass search, and minute-detail fidelity.

> Built to bring back the classic fullscreen app grid experience removed in newer macOS releases, packed into a **~750 KB** native Apple Silicon binary.

![macOS](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple)
![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-blue)
![Dependencies](https://img.shields.io/badge/Dependencies-0-brightgreen)

---

## Screenshots

| App Grid | Clipboard History |
| :---: | :---: |
| ![OldPad App Grid](docs/screenshots/launchpad.png) | ![OldPad Clipboard History](docs/screenshots/clipboard.png) |

---

## Highlights

- **Razor-Sharp 120Hz Page Sliding** — All tiles sit inside a single GPU-composited `trackView` animated solely via `transform.translation.x` with a critically damped `CASpringAnimation` (`stiffness: 340, damping: 37`), signed velocity handoff, rapid-swipe chaining without snapping back, rubber-band overscroll at the edges, and 1:1 two-finger trackpad tracking.
- **Native Liquid Glass Search Bar** — Centered **`"App Library"`** pill using Apple's **`NSGlassEffectView`** (`.regular` style, `effectIsInteractive = true` on macOS 27+) with automatic `NSVisualEffectView` fallback on macOS 14–15.
- **Live Behind-Window Blur & Dim** — Blurs your actual desktop and open windows in real time via `NSVisualEffectView` with adjustable blur intensity and backdrop dim (default 90%), automatically pausing blur work when hidden.
- **Clipboard History Panel** — Built-in searchable clipboard history overlay with low-power coalesced polling (`2s` interval, `1s` tolerance) and instant refresh on open.
- **Authentic Centered Zoom & Folder Transitions** — Open/close transitions zoom from the exact center of the screen; folders expand smoothly out of the clicked folder icon's position and shrink right back into it with a critically damped spring (`stiffness: 280, damping: 28`).
- **Classic Folders with Seamless Drag-Out** — Hover one app over another to show the glowing merge ring (with debounced reflow so icons don't jump away while aiming). Open folders display an iPhone-style square dark frosted **3×3** grid (9 apps per page, matching the 3×3 closed preview) with inline editable title, internal pagination, drag-out handoff (your cursor keeps holding the icon as the folder collapses), and auto-dissolve when down to one app.
- **Native Live Clock Icon** — Reads Apple's actual `ClockFace`, `HourHand`, and `MinuteHand` artwork directly from `ClockDockTile.docktileplugin`'s `Assets.car` (matching system Dark/Light appearance) and updates the hour and minute hands live while OldPad is open.
- **Full Dock-Parity Notification Badges** — Displays live red badge pills on apps and combined totals on folders by reading Dock `AXStatusLabel` values (with optional Accessibility permission) merged with `lsappinfo` for running non-Dock apps, polled every 2 seconds only while visible and toggleable in Preferences.
- **Icons-Only Mode & System Icon Sync** — Toggle **Show App Labels** off in Preferences for an iPhone-style centered icons-only grid. `IconCache` automatically tracks macOS's `AppleIconAppearanceTheme` / `AppleInterfaceStyle` and reloads native icons when you change system Appearance settings.
- **Smooth Jiggle Mode & Safe Uninstall** — Hold **`Option` (`⌥`)** or long-press any icon for a sinusoidal ease-in-out wobble with a geometrically centered vector `×` badge on removable user apps. Clicking `×` opens a centered **Liquid Glass confirmation card** and moves safely to Trash via `NSWorkspace.shared.recycle`.
- **Smart Live Search with Instant Launch** — Start typing anywhere to filter all apps (including those inside folders) with prefix, word-boundary, initials, and fuzzy subsequence ranking. The first match is auto-selected so pressing **`Return`** opens it immediately, and standard Edit shortcuts (`⌘C`, `⌘V`, `⌘X`, `⌘A`, `⌘Z`) work across all search and text fields.
- **Ultra-Low Resource Footprint** — Unified `160px` shared icon cache (capped at `12 MB`, `autoreleasepool` on decode, first-page-only prewarming), rasterized labels with no per-frame dynamic icon shadow blurs, zero-allocation fast path for 1–2 finger trackpad touches, and idle memory trimming (`malloc_zone_pressure_relief`) 15 seconds after hiding (~75 MB physical footprint, `0.0%` idle CPU).
- **Live App Sync** — Monitors `/Applications`, `/System/Applications`, `/System/Applications/Utilities`, Safari Cryptex, and `~/Applications` via `DispatchSource` so newly installed or removed apps appear/disappear live.
- **Zero External Dependencies** — Pure system frameworks only (`AppKit`, `Carbon`, `CoreImage`, `QuartzCore`, `ServiceManagement`).

---

## Keyboard Shortcuts & Controls

| Action | Shortcut / Gesture |
| :--- | :--- |
| Toggle OldPad | `⌥ Space` *(customizable: `F4`, `⌃ ⌥ L`, `⌘ ⇧ L`)* |
| Flip pages | Two-finger swipe left/right, scroll wheel, or click/scrub page dots |
| Navigate grid | Arrow keys (`←` `→` `↑` `↓`), `Home`, `End` |
| Search immediately | Just start typing anywhere *(first match auto-selected; `⌘C/V/X/A/Z` supported)* |
| Launch selected app | `Return` |
| Rearrange / uninstall (jiggle mode) | Hold `⌥ Option` or long-press any icon |
| Create / add to folder | Drag an app directly onto another app or folder |
| Drag out of folder | Drag an app outside the open folder bounds and keep holding to place anywhere |
| Context menu | Right-click any app or folder |
| Dismiss (layered) | `Esc` or click empty wallpaper *(Delete confirmation → Title edit → Jiggle → Folder → Search → Close)* |
| Pinch to close | Two-finger pinch-in on trackpad while OldPad is open |
| Preferences / Reset / Quit | Right-click the 3×3 grid icon in the menu bar |

---

## Replacing the System 4-Finger Pinch Gesture

On modern macOS (macOS 26 Tahoe / 27+), the system-wide thumb + three/four-finger pinch gesture is owned by `WindowServer` / `Dock` and cannot be safely hijacked by a standard non-privileged AppKit app without disabling SIP or hooking private `MultitouchSupport.framework` APIs.

To cleanly replace it with **OldPad**:

1. Open **System Settings → Trackpad → More Gestures**.
2. Turn **OFF** the built-in **Launchpad** (thumb + 3/4-finger pinch) gesture.
3. Map your pinch-in gesture to OldPad's global shortcut (`⌥ Space` or `F4`) using a lightweight gesture utility:
   - **BetterTouchTool**: *Global → Pinch With Thumb And 3 Fingers* → Trigger Shortcut `⌥ Space`.
   - **Mac Mouse Fix / Karabiner-Elements**: Bind your preferred gesture or key (e.g., `F4`) to `⌥ Space`.
4. Alternatively, enable **Hot Corner** inside **OldPad Preferences…** for zero-extra-software instant triggering.

---

## Build & Run

### Requirements
- macOS 14.0+ (macOS 26+ recommended for native `NSGlassEffectView` Liquid Glass)
- Xcode Command Line Tools / Swift 6+

### Build the `.app` Bundle

```bash
git clone https://github.com/Hevarh1/OldPad.git
cd OldPad
./Scripts/build_app.sh
open build/OldPad.app
```

To install permanently, drag `build/OldPad.app` into `/Applications` and enable **Launch at Login** in Preferences.

> **Note on Downloads folder permission prompt**: If your desktop wallpaper image lives in `~/Downloads`, macOS TCC may ask for access once. Rebuilding with ad-hoc signing (`codesign --sign -`) changes the binary hash each time, which re-triggers TCC prompts during development. Once installed permanently (or signed with an Apple Development certificate), macOS remembers your choice.

---

## Project Architecture

```text
OldPad/
├── Package.swift
├── Scripts/build_app.sh                  # Release build + .app bundling + ad-hoc codesign
├── Resources/Info.plist
└── Sources/OldPad/
    ├── App/
    │   ├── main.swift
    │   ├── AppDelegate.swift             # Menu bar item, global triggers, lifecycle
    │   └── AppSettings.swift             # UserDefaults preferences
    ├── Models/
    │   ├── LaunchpadItem.swift           # AppItem, FolderItem, LaunchpadItem
    │   └── LayoutState.swift             # Multi-page model & JSON serialization
    ├── Services/
    │   ├── AppScanner.swift              # System & user application discovery
    │   ├── AppDirectoryWatcher.swift     # Live filesystem change monitoring
    │   ├── IconCache.swift               # Async Retina CGImage icon cache (auto-syncs with macOS icon theme)
    │   ├── BadgeService.swift            # Live Dock AXStatusLabel + lsappinfo notification badge reader
    │   ├── LayoutStore.swift             # Atomic JSON persistence & reconciliation
    │   ├── WallpaperService.swift        # Core Image Gaussian blur + vignette pipeline
    │   ├── HotKeyManager.swift           # Carbon RegisterEventHotKey (no Accessibility prompt)
    │   └── HotCornerMonitor.swift        # Optional corner dwell trigger
    ├── Controllers/
    │   ├── LaunchpadController.swift     # State machine, centered zoom, folders, drag-out handoff
    │   └── SearchController.swift        # Ranked fuzzy app search
    └── Views/
        ├── LaunchpadWindow.swift         # Borderless fullscreen floating NSPanel
        ├── BackdropView.swift            # Wallpaper backdrop + folder dim layer
        ├── SearchBarView.swift           # Centered NSGlassEffectView "App Library" pill
        ├── GridCanvasView.swift          # Single-track spring slider, drag-drop, debounced reflow
        ├── ItemTileView.swift            # CALayer tile, notification badge, vector × badge, sinusoidal jiggle
        ├── LiveClockIconLayer.swift      # Native macOS ClockDockTile Assets.car live hour/minute hands
        ├── FolderPreviewLayer.swift      # 3×3 miniature frosted squircle preview
        ├── FolderOverlayView.swift       # iPhone-style square dark frosted 3×3 folder grid + spring animation
        ├── DeleteConfirmationView.swift  # Native Liquid Glass trash confirmation card
        ├── PageIndicatorView.swift       # Interactive click/scrub dot indicators
        └── PreferencesWindowController.swift
```

Layout state is stored at:
```text
~/Library/Application Support/OldPad/layout.json
```

---

## Contributing

Contributions are welcome! Feel free to open an issue or submit a pull request for bug fixes, visual polish, additional hotkey options, or localization.

---

## License

Released under the [MIT License](LICENSE).
