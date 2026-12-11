# PagePilot Remote — Desktop Browser Extension (Chrome / Edge / Arc / Brave)

Control any webpage on your Mac or Windows desktop hands-free using **PagePilot** on iPhone or **Apple Watch** over the same local Wi-Fi — no mouse, no cloud server, sub-20ms latency.

## Features
- **Hands-Free Flipping & Scrolling**: Tap/swipe on iPhone Phone Control or rotate/tap on Apple Watch to flip pages in Chrome, Edge, Arc, or Brave.
- **Smart Auto Mode**:
  - Sends native `ArrowRight` / `ArrowLeft` page turns for **WeRead Web (微信读书网页版)**, **Kindle Cloud Reader**, **Google Play Books**, **Google Slides**, **PowerPoint Online**, **reveal.js**, **Pitch**, and **SpeakerDeck**.
  - Smoothly scrolls the active scroll container (including inner scrollers like **Notion**, **Feishu / Lark**, **PDF.js**, **Substack**, **Medium**, **Wikipedia**, and blogs) with configurable step distance (`70%` / `85%` / `95%`).
- **One-Click Send to PagePilot Shelf**: Push the current browser tab's rendered DOM directly to iPhone PagePilot to convert into a clean offline EPUB (even for logged-in pages!).

## Quick Install (Developer / Unpacked MVP)

1. Open Chrome (`chrome://extensions`), Edge (`edge://extensions`), Arc, or Brave.
2. Enable **Developer mode** (top right).
3. Click **Load unpacked** and select this `browser-extension/` directory.
4. On your iPhone, open **PagePilot → Settings / Desk → Phone Control → Browser**.
5. Click the **PagePilot Remote** icon in your browser toolbar, enter the `IP:Port` and 4-digit `PIN` shown on iPhone, and click **Connect**.

> Both your computer and iPhone only need to be on the same Wi-Fi network (or iPhone Personal Hotspot). Once connected, your paired Apple Watch automatically controls the browser whenever no book is open on iPhone.
