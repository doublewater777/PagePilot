# PagePilot

A local-first ebook reader for iPhone, iPad, Mac Catalyst, and Apple Watch — designed as a hand-painted study with hands-free remote page turning.

**Current App Store Release:** `3.0.2` (Build `123`) — see [`SHIPPED_VERSION`](SHIPPED_VERSION) and [`VERSION`](VERSION).

## Features

* **Painted Study Interface (3.0)** — Four calm rooms: **Desk (书房)**, region-gated **Public Library (书库)**, **Page Turn (翻页)**, and **Journal (印记)**, plus a slide-over Settings drawer.
* **Darkroom OLED Blind-Tap Remote (Apple Watch & iPhone)** — Turn pages on iPhone, iPad, or Mac without touching the reading screen:
  * **Blind-Tap Mode (default for new users):** Pure-black `#000000` OLED surface with 0ms single tap anywhere for next page, swipe down (`↓`) or right (`→`) for previous page, resting-thumb/palm rejection, 5-minute Bookmark Armor / 12-minute auto-lock Slumber Guard, and one-tap minimum brightness.
  * **Classic Buttons & Watch Hardware:** Inline switch to Classic Buttons at any time, Digital Crown turning, watchOS 11+ Double Tap, and Always-On Display 1-tap wake.
  * **Hardware Accessories:** Volume key page turn, Bluetooth page turners, and Mac/iPad keyboard & trackpad shortcuts.
* **Effortless Book Import** — Import from Files, Wi-Fi Transfer, WebDAV, OPDS feeds, web article URLs, or directly from other apps (Files, WeChat, QQ, Safari) via the **`Import to PagePilot`** Share Sheet Action Extension (`PagePilotImportAction`).
* **Public Library & On-Device "For You" Picks** — In supported App Store storefronts (excluding Mainland China), browse Project Gutenberg classics and get on-device Apple Intelligence (`FoundationModels`) personalized book picks (Pro).
* **Editorial Paper Widgets & Quiet Ring Live Activity** — Home Screen widgets (Today's Reading, Continue Reading, Quote) and Lock Screen / Dynamic Island / Watch Smart Stack Live Activity.
* **Journal, Highlights & iCloud Sync** — Wall reading calendar, streaks, daily goals, highlights/notes, shareable literary Quote Postcards, and iCloud Sync (Pro).

## Supported Formats

- **EPUB 2 & 3** (reflowable and fixed layout, instant page curl)
- **PDF**
- **TXT & Markdown** (converted automatically to EPUB)
- **Web Articles** (saved offline as EPUB)
- **CBZ** (comic book archives)
- **Audiobooks** (Readium audiobook / ZAB / audio files)
- **OPDS 1.x & 2.0** feeds & **WebDAV** servers

## Targets & Extensions

| Target | Bundle ID | Role |
| --- | --- | --- |
| `PagePilot` | `com.panyang.PagePilot` | Main iPhone, iPad & Mac Catalyst app |
| `PagePilotWatch` | `com.panyang.PagePilot.WatchRemote` | Companion watchOS page-turn app (embedded in iOS) |
| `PagePilotLiveActivity` | `com.panyang.PagePilot.ReadingLiveActivity` | Editorial Paper Widgets & Quiet Ring Live Activity (embedded in iOS) |
| `PagePilotImportAction` | `com.panyang.PagePilot.ImportAction` | Share Sheet Action Extension using App Group `group.com.panyang.PagePilot` (embedded in iOS) |
| `PagePilotTests` | `com.panyang.PagePilotTests` | Unit & opt-in StoreKit integration test suite |

## Building

This project uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) to generate the Xcode project.

1. Install [XcodeGen](https://github.com/yonaskolb/XcodeGen)
2. Generate the Xcode project:
   ```sh
   make spm
   ```
3. Open `PagePilot.xcodeproj` in Xcode and run

> [!IMPORTANT]
> The Xcode project is committed to the repository. Run `make spm` when changing project templates or regenerating dependencies.
> By default, `make spm` uses Readium `3.9.0` when this repository has no tags. To pin another Readium revision, run `make spm commit=<tag-or-sha>`.

## Mac App and Watch / iPhone Page Turns

Open the `PagePilot` scheme and choose **My Mac (Mac Catalyst)** to build the Mac app. The Mac app uses a cover-grid bookshelf with reading-status filters and opens books in separate, reusable reading windows; the Watch app, Live Activity/Widget extension, and Share Sheet extension are embedded only in iOS builds.

To control the Mac reader from Apple Watch or iPhone Remote:

1. Open PagePilot on Mac and iPhone, enable local network access, and connect both to the same Wi-Fi network.
2. On iPhone, open the **Page Turn (翻页)** tab, choose the nearby Mac, and start turning pages from iPhone Remote or the paired Apple Watch.

Remote page turns to a nearby iPad or Mac require Pro Access on both devices. Keep the Mac reader window open; Mac does not pair directly with Apple Watch or create Live Activities.

See [the Mac reader guide](docs/mac-reader.md) for window behavior, mouse/trackpad input, keyboard shortcuts, and Watch relay setup.

## Signing

Provisioning profiles are not committed to the repository. For local development, set `RD_DEVELOPMENT_TEAM` to your Apple Developer Team ID before generating or archiving the project:

```sh
export RD_DEVELOPMENT_TEAM=<your-team-id>
make spm
```

Use Xcode's signing settings or your release automation to manage development, App Store, Watch, Widget/Live Activity, and Share Sheet Action Extension provisioning profiles locally.

The Mac Debug build uses a local **Mac Catalyst App Development** profile named `PagePilot Mac Catalyst Development`. Register the Mac using the **Provisioning UDID shown by Xcode** (on Apple silicon this can differ from the hardware UUID), include your existing Apple Development certificate and the `com.panyang.PagePilot` App ID, then install the profile locally. Profiles and private signing keys stay outside the repository.

## Documentation

- [CONTEXT.md](CONTEXT.md) — Canonical domain glossary
- [docs/design-system.md](docs/design-system.md) — Painted Study & Darkroom OLED design system
- [docs/mac-reader.md](docs/mac-reader.md) — Mac Catalyst reader & shortcut guide
- [docs/revenuecat.md](docs/revenuecat.md) — RevenueCat SKUs, regional tiers, Paywall A/B v2 & retention offers
- [docs/retention-messaging.md](docs/retention-messaging.md) — Apple Retention Messaging & in-app retention status
- [docs/quick-position-jump.md](docs/quick-position-jump.md) — Quick Position Jump specification
- [docs/agents/submission-flow.md](docs/agents/submission-flow.md) — App Store submission & release flow

## Terms of Use & Privacy Policy

The official terms of use and privacy policy pages are hosted in the `docs/` folder and deployed via GitHub Pages:

* **Terms of Use (EULA)**: [https://pagepilot.doublewaterapps.com/terms.html](https://pagepilot.doublewaterapps.com/terms.html) (aligned with Apple's Standard EULA)
* **Privacy Policy**: [https://pagepilot.doublewaterapps.com/privacy.html](https://pagepilot.doublewaterapps.com/privacy.html) (adheres to local-first privacy principles)

## License

This project is licensed under the BSD 3-Clause License. See [LICENSE](LICENSE) for details.

Copyright (c) 2026 PagePilot. All rights reserved.
Copyright (c) 2026 Readium Foundation. All rights reserved.
