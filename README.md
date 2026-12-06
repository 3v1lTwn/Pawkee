# Pawkee 🐾

**Turn your real cat or dog into an animated companion on iPhone, iPad & Mac — with Interactive Playground, Dynamic Island Live Activities, Home Screen Widgets, and 100% offline Apple Vision slicing. Zero API keys.**

> Part of the open-source pet companion family: **[MacPet (macOS)](https://github.com/3v1lTwn/MacPet)** · **[WinPet (Windows)](https://github.com/3v1lTwn/WinPet)** · **[BrowserPet (Chrome / Opera / Safari)](https://github.com/3v1lTwn/BrowserPet)**

<p align="center">
  <a href="https://github.com/3v1lTwn/Pawkee/actions/workflows/ci.yml">
    <img src="https://github.com/3v1lTwn/Pawkee/actions/workflows/ci.yml/badge.svg" alt="CI" />
  </a>
  <img src="https://img.shields.io/badge/iOS-17%2B-007AFF?logo=apple&logoColor=white" alt="iOS 17+" />
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple&logoColor=white" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white" alt="Swift 6.0" />
  <img src="https://img.shields.io/badge/API%20Keys-None-22c55e" alt="Zero API Keys" />
  <img src="https://img.shields.io/badge/License-MIT-blue" alt="MIT License" />
</p>

<p align="center">
  <img src="docs/demo.gif" alt="Pawkee iPhone and Mac Demo" width="760" />
</p>

---

## ✨ Features

- **Universal Apple App (iPhone, iPad & Mac)**: Single SwiftUI + Swift 6 codebase with native iOS CoreHaptics, macOS Trackpad Haptics, PhotosPicker, and macOS Menu Bar quick actions (Throw Ball, Drop Treat, Nap/Wake, Multi-Pet toggles).
- **Multi-Pet Playground + 3 Built-in Pets**: Play simultaneously with up to **3 pets** at once — including built-in **Mochi** (cat), **Biscuit** (pup), and **Pip** (songbird), plus your own custom pets — with friendly `❤️` pet-to-pet greetings!
- **Interactive 60 FPS Toys & Living Mode**: Tap to hop with hearts, rub to pet (120Hz ProMotion-safe), drag & toss with gravity, throw a bouncing tennis ball (`🎾`), drop biscuit treats (`🦴`), chase a red laser pointer (`🔴`), pop floating soap bubbles (`🫧`), and watch pets leap & climb onto shelves!
- **Cozy Care, Bond Levels & Unlockable Accessories**: Non-punishing Energy, Happiness & Fullness meters, Daily Streak & Bond XP leveling that unlocks **Bow Tie**, **Party Hat**, **Sunglasses**, and **Royal Crown** worn live on your pets.
- **Offline Procedural Audio & CoreHaptics Purr Engine**: Zero external audio files — synthesized `AVAudioEngine` sound effects (hop, bounce, crunch, pop, purr chime) paired with a rhythmic CoreHaptics purr pattern on iPhone and trackpad feedback on Mac.
- **CoreMotion Tilt Gravity & Shake-to-Play (iOS)**: Tilt your iPhone to roll balls and treats across the floor, or give it a firm shake to wake napping pets or drop a surprise treat!
- **Offline Live Camera "Photo Booth" & Auto Sky Theme**: Toggle the live camera backdrop to let your pets play on your real desk, or pick **Auto Sky** for dynamic time-of-day lighting (Sunrise, Sunny Day, Golden Sunset, Starry Midnight).
- **Dynamic Island & Home Screen Widgets (`WidgetKit` + `ActivityKit`)**: Send your pet straight to the iPhone Dynamic Island & Lock Screen Live Activity, or pin them on your Home Screen.
- **On-Device 4×3 (12-Pose) Sprite Slicer & 1-Photo Import**: Instant 2-second single-photo cutout or full 4×3 / 4×2 / 3×2 / 2×2 sprite sheet slicing via Apple Vision (`VNGenerateForegroundInstanceMaskRequest`) with **zero network calls and zero API keys**.
- **Cross-Platform Pet Packs**: Fully compatible with `.pawkee`, `.macpet`, `.winpet`, and `.browserpet` archives.

---

## 🛠️ Quick Start

### Open in Xcode (iPhone, iPad & Mac)

```bash
git clone https://github.com/3v1lTwn/Pawkee.git
cd Pawkee
open Pawkee.xcodeproj
```

Select your **iPhone**, **iPad**, or **My Mac** destination in Xcode and press **Run (`⌘R`)**.

### Run Unit Tests (`PawkeeCore` — 70 Tests)

```bash
cd Packages/PawkeeCore
swift test
```

---

## 🗂️ Project Structure

```text
Pawkee/
├── Pawkee.xcodeproj                 # Universal iOS 17+ / macOS 14+ Xcode project
├── Packages/
│   └── PawkeeCore/                  # Shared cross-platform Swift 6 package (70 unit tests)
│       ├── Sources/PawkeeCore/      # 60 FPS engine, toys, Apple Vision slicer, archives, ActivityKit models
│       └── Tests/PawkeeCoreTests/   # Swift Testing suite
├── PawkeeApp/                       # Universal SwiftUI app (Playground, Studio, Settings, MenuBarExtra)
├── PawkeeWidget/                    # WidgetKit Home Screen + Dynamic Island Live Activity extension
├── docs/demo.gif                    # Animated iPhone + Mac showcase
└── .github/workflows/ci.yml         # Automated macOS + iOS Simulator CI
```

---

## 📄 License

MIT License — see [LICENSE](LICENSE) for full details.
