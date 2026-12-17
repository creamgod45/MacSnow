![alt text](/MacSnow.png)

MacSnow v1.0.0 — Holiday Release ❄️

Welcome to the initial launch of MacSnow, a lightweight, high-performance holiday utility designed to bring a peaceful winter landscape directly to your macOS desktop. Inspired by classic vintage screen savers but re-engineered from scratch for modern hardware, MacSnow lets highly detailed vector snowflakes drift gently across your screen and float over your open windows.

This utility has been built from the ground up to be ultra-lean and energy-efficient so you can safely run it in the background all holiday season without draining your battery or spinning your Mac's fans.

![alt text](/MacSnow-screenshot.jpg)

Key Features

• High-Quality Crystal Geometries: Features randomized, mathematically generated 6-pointed star and needle crystal snowflake designs that slowly rotate and tumble as they fall.

• GPU-Accelerated Rendering: Utilizes an optimized vector symbol caching architecture. Complex snowflake shapes are drawn exactly once into your graphics memory on launch and transformed using hardware matrices, keeping CPU overhead down to a negligible 0%–1%.

• Seamless Multi-Display Support: Automatically detects your monitor setup and spawns transparent, click-through animation canvases across all connected displays.

• Interactive Control Center: Includes a dedicated, floating configuration panel to customize your snowfall in real time:

	• Start/Stop Toggle: Instantly activate the snowfall or halt processing to clear graphics memory completely.
	• Velocity Slider: Seamlessly scale the storm's velocity from a tranquil, creeping drift up to a dense, heavy gale.
	• Flake Scale Slider: Dynamically resize the flakes from a fine, subtle winter mist up to 2x larger, fluffy crystals.

Installation & Launch Instructions (Gatekeeper Bypass)

Because this application is built independently without an official Apple Developer certificate, macOS Gatekeeper will protectively flag it on your first launch. To run MacSnow safely:

1. Download the attached MacSnow.app.zip file from the assets section below and unzip it.
2. Drag MacSnow.app into your local Applications folder.
3. Do not double-click the app to open it first. Instead, Right-click (or Control-click) the app icon and select Open.
4. When the security prompt pops up asking to confirm the unverified developer, click Open to grant a permanent, local system exception.

---

## 讀取天氣資訊同步 (Weather Sync) — added in this fork

A new **讀取天氣資訊同步** switch in the control panel makes the snowfall follow the real weather of a city you choose (Chinese or English names, e.g. `Taipei`, `台北`, `東京`, `London`). Weather comes from [Open-Meteo](https://open-meteo.com) (free, no API key) and refreshes every 10 minutes.

| Weather | Effect |
| --- | --- |
| Wind speed | Faster fall: 0 km/h = 1×, 30 km/h = 2×, 60+ km/h = 3× |
| Wind direction | Flakes drift sideways the way the wind blows |
| Rain / snow amount | More flakes: 0 mm = 1×, 5 mm = 2×, 10+ mm = 3× (any precipitation ≥ 1.5×, thunderstorm ≥ 2.5×) |

Privacy: only the city name you type and its coordinates are sent to Open-Meteo. No location permission is requested.

Other changes: changing speed (slider or weather) no longer makes flakes jump; the switch and city are remembered between launches.

## 桌面積雪 (Snow accumulation)

With the **桌面積雪** switch on (default), flakes that reach the bottom of the screen settle into a soft, lumpy snow drift that slowly gets thicker. Each landing flake adds snow where it lands, so heavier snowfall (more flakes, bigger flakes, faster fall, or stormy weather with 讀取天氣資訊同步) builds the drift faster. The drift tops out at **10 pt**, so it only covers a thin strip along the bottom edge of the Dock. Clicks pass straight through it. **清除** clears the drift; pausing keeps the snow on the ground.

### Build from source

Requires the Xcode command line tools, Apple Silicon:

```bash
./build.sh            # builds build/MacSnow.app
./build.sh --install  # builds and installs to /Applications
```

The app icon is drawn in code by `Icon/make_icon.swift`; `build.sh` turns `Icon/AppIcon-1024.png` into `AppIcon.icns`. To change it, edit the script and run `xcrun swift Icon/make_icon.swift Icon/AppIcon-1024.png`.
