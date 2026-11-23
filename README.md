# BetterBoard

An iOS keyboard that looks like Apple's, with Gboard's best features:
**hold for symbols** (each letter shows a small symbol in its corner — hold the
key and release to type it), touch-aware autocorrect, next-word predictions,
GIFs, clipboard history, an emoji panel and custom themes.

No third-party code: Apple frameworks only. Installs with a free Apple ID.

## Build on a Mac
1. Install XcodeGen once:
   ```bash
   brew install xcodegen
   ```
2. Generate the Xcode project (it isn't committed):
   ```bash
   xcodegen generate
   ```
3. Open `BetterBoard.xcodeproj` in Xcode and run the **BetterBoard** scheme in the
   Simulator, or on your iPhone (sign in with your Apple ID under
   **Signing & Capabilities** for both targets).

## Build without a Mac (GitHub Actions)
1. Push to `main` (or run the **Build** workflow manually). Wait for it to finish (~5 min).
2. Download the `.ipa` (Windows):
   ```powershell
   ./scripts/get-ipa.ps1
   ```
3. Open [Sideloadly](https://sideloadly.io), plug in the iPhone, drag in
   `build/BetterBoard.ipa`, sign in with your Apple ID, Start.

## On the iPhone
1. **Settings › General › VPN & Device Management** → trust your Apple ID.
   (First time only: also turn on **Settings › Privacy & Security › Developer Mode**.)
2. Open the BetterBoard app and follow the setup steps.
3. Optional: turn on **Allow Full Access** for key sounds, vibration, GIFs and
   clipboard history. Typing, autocorrect and predictions work without it.

With a free Apple ID the app stops working after 7 days — just reinstall.

See [PLAN.md](PLAN.md) for the design decisions and the full feature list.
