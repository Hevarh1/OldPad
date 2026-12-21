<div align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="OldPad App Icon" />

  # OldPad

  **The classic macOS Launchpad, rebuilt natively in Swift for 120Hz ProMotion.**

  Zero dependencies. ~750 KB binary. Real desktop blur, native Liquid Glass search, live notification badges, folders, and built-in clipboard history.

  <p>
    <a href="https://github.com/Hevarh1/OldPad/releases/latest">
      <img src="https://img.shields.io/badge/Download-OldPad.dmg-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download OldPad" />
    </a>
  </p>

  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple" alt="macOS 14+" />
    <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6" />
    <img src="https://img.shields.io/badge/Dependencies-0-brightgreen" alt="Zero Dependencies" />
    <img src="https://img.shields.io/badge/License-MIT-blue" alt="MIT License" />
  </p>
</div>

---

## Preview

| Classic App Grid | Frosted Clipboard History |
| :---: | :---: |
| ![OldPad App Grid](docs/screenshots/launchpad.png) | ![OldPad Clipboard History](docs/screenshots/clipboard.png) |

---

## Live Visual Settings

OldPad's Preferences window features a macOS System Settings-style sidebar with **real-time interactive previews** powered by a built-in macOS wallpaper, real installed app icons, live `CIGaussianBlur`, and smooth cross-fade transitions:

| Grid Size (`6×4` · `7×5` · `8×5` · `9×6`) | Labels & Badges (Icons-Only Mode) | Wallpaper Blur & Backdrop Dim |
| :---: | :---: | :---: |
| ![Grid Size Preview](docs/screenshots/preview-grid.gif) | ![Labels & Badges Preview](docs/screenshots/preview-labels.gif) | ![Blur & Dim Preview](docs/screenshots/preview-blur.gif) |

| Tab | Option | Live Preview Behavior |
| :--- | :--- | :--- |
| **Triggers** | **Shortcut** | Animated keycap pill opening & closing the Launchpad grid |
| **Triggers** | **Hot Corner** | Animated cursor ring highlighting your chosen screen corner |
| **Triggers** | **4-Finger Pinch** | Trackpad pinch-in / spread-out gesture preview |
| **Appearance** | **Grid Size** | Live `6×4`, `7×5`, `8×5`, or `9×6` layout switching |
| **Appearance** | **Show App Labels** | Cross-fades labels off and scales icons up in icons-only mode |
| **Appearance** | **Notification Badges** | Live Dock badge counts appearing/disappearing on real app icons |
| **Appearance** | **Wallpaper Blur** | Real-time Core Image Gaussian blur slider preview |
| **Appearance** | **Backdrop Dim** | Real-time backdrop dim strength slider preview |
| **General** | **Startup & Menu Bar** | Launch at Login, Menu Bar Icon, Reset Layout, Quit |

---

## Why OldPad?

Newer macOS releases removed the classic fullscreen Launchpad. **OldPad** brings it back as a tiny, native AppKit app that feels built into macOS:

- **120Hz ProMotion Page Sliding** — Critically damped spring physics (`stiffness: 340, damping: 37`), signed velocity handoff, rapid-swipe chaining, rubber-band overscroll, and 1:1 trackpad tracking.
- **Instant Folder Opening** — Cached `ItemTileView` grids with a crisp spring zoom directly from each folder icon, inline renaming, internal 3×3 pagination, seamless drag-out handoff, and auto-dissolve.
- **Visual System Settings-Style Preferences** — Sidebar layout (**Triggers**, **Appearance**, **General**) with **live animated previews** using a real macOS wallpaper, real installed app icons, live `CIGaussianBlur`, and smooth cross-fade transitions:
  - **Shortcut & Hot Corner** — Animated keycap and screen corner trigger demos
  - **4-Finger Pinch** — Live trackpad gesture preview
  - **Grid Size** — Instantly switches between `6×4`, `7×5`, `8×5`, and `9×6`
  - **Show App Labels** — Icons scale up smoothly in icons-only mode
  - **Notification Badges** — Live Dock badge counts toggled on/off
  - **Wallpaper Blur & Backdrop Dim** — Real-time blur and dim slider previews
- **Frosted Glass Clipboard History** — Searchable overlay with single-row scroll hover tracking and a **Clear** dropdown menu (**Clear Today**, **Clear Last 7 Days**, **Clear Last 30 Days**, **Clear All**).
- **Native Live Clock Icon** — Reads Apple's real `ClockDockTile` artwork and updates the hour/minute hands live while OldPad is open.
- **Liquid Glass Search Bar** — Uses `NSGlassEffectView` on macOS 26+ with automatic `NSVisualEffectView` fallback on macOS 14–15.
- **Smooth Jiggle Mode & Safe Uninstall** — Hold `⌥ Option` or long-press any icon to rearrange or move user apps safely to Trash.
- **Featherweight Footprint** — Zero external dependencies, unified 160px icon cache (capped at 12 MB), live `DispatchSource` app syncing, and `0.0%` idle CPU.

---

## Install

### Download (Recommended)
1. Grab the latest release from [GitHub Releases](https://github.com/Hevarh1/OldPad/releases/latest).
2. Drag **OldPad.app** into **Applications**.
3. Open **OldPad** and optionally enable **Launch at Login** in Settings.

### Build from Source
```bash
git clone https://github.com/Hevarh1/OldPad.git
cd OldPad
./Scripts/build_app.sh
cp -R build/OldPad.app /Applications/
open /Applications/OldPad.app
```

**Requirements:** macOS 14.0+ · Xcode Command Line Tools · Swift 6+

---

## Keyboard Shortcuts & Controls

| Action | Shortcut / Gesture |
| :--- | :--- |
| Toggle OldPad | `⌥ Space` *(customizable: `F4`, `⌘ Space`, `⌃ ⌥ L`, `⌘ ⇧ L`)* |
| Flip pages | Two-finger swipe left/right, scroll wheel, or page dots |
| Navigate grid | Arrow keys (`←` `→` `↑` `↓`), `Home`, `End` |
| Live search | Start typing anywhere *(first match auto-selected; `⌘C/V/X/A/Z` work)* |
| Launch app | `Return` |
| Jiggle mode / Uninstall | Hold `⌥ Option` or long-press any icon |
| Create / edit folder | Drag an app onto another app or folder |
| Dismiss | `Esc` or click empty wallpaper |
| Preferences / Reset / Quit | Right-click the menu bar icon or use the top-left gear |

---

## Architecture

```text
OldPad/
├── Package.swift
├── Scripts/build_app.sh                  # Release build, bundling & signing
├── Resources/Info.plist
└── Sources/OldPad/
    ├── App/                              # AppDelegate, AppSettings, main
    ├── Models/                           # LaunchpadItem, LayoutState
    ├── Services/                         # AppScanner, BadgeService, ClipboardHistoryService,
    │                                     # IconCache, LayoutStore, WallpaperService, HotKeyManager
    ├── Controllers/                      # LaunchpadController, SearchController
    └── Views/                            # LaunchpadWindow, BackdropView, GridCanvasView,
                                          # FolderOverlayView, ClipboardPanelView,
                                          # PreferencesWindowController, SettingsPreviewView
```

Layout data is saved atomically to `~/Library/Application Support/OldPad/layout.json`.

---

## Contributing

Issues and pull requests are welcome — bug fixes, polish, localization, or new hotkey presets.

## License

Released under the [MIT License](LICENSE).
