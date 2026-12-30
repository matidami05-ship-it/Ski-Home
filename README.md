# Ski Home

One iPhone app for every smart device in the house, sorted by room.

## What it connects to

| Service | Devices | What you need |
|---|---|---|
| Apple Home & Matter | GE Cync Matter plugs, Hue, Eve, locks, thermostats, shades, garage doors, sensors, cameras, alarms | Devices added to Apple Home |
| VeSync | Levoit purifiers, humidifiers and fans, Etekcity plugs, switches and bulbs, the Aura thermostat | VeSync email and password |
| Govee | Lights, strips, plugs | Free API key from the Govee Home app |
| LIFX | Bulbs and strips | Personal access token from cloud.lifx.com |
| Home Assistant | Everything on the server | Server address and a long-lived access token |
| UniFi Protect | Cameras: live view, motion and smart-detection events, recordings | Console address, an API key, and a local Protect user for recordings (home Wi-Fi or VPN) |

Cosori air fryers show up as connected but can't be controlled from here.

## What it does

- Home screen with favorites, rooms, scenes and a quick summary (lights on, temperature, locks, power use, air)
- Cameras tab: live view for Apple Home cameras (Aqara and others) and UniFi Protect; UniFi events with thumbnails and recorded clips you can play and share. HomeKit Secure Video recordings open in Apple's Home app, since Apple doesn't let other apps play them.
- Brightness, warmth, color, fan and mist speed, modes, temperature dial, shades, locks, garage, alarms, live cameras
- Scenes that mix devices from any service, plus the scenes from Apple Home and Home Assistant
- Live power use from plugs that measure it
- Add HomeKit and Matter devices by scanning their code
- Rename, hide, favorite and move devices between rooms without changing them in their own app
- Face ID before unlocking a door, opening the garage or changing an alarm
- Tabs on the outer screen of an iPhone Duo, and a sidebar on the inner one
- A demo home to look around in

## Good to know

- Matter devices need a home hub (HomePod or Apple TV) in Apple Home.
- VeSync has no official API. The app sends the same requests as VeSync's own app, following the open-source [pyvesync](https://github.com/webdjoe/pyvesync) project (MIT). If VeSync changes something, that part can stop working until it's updated.
- Passwords and keys are kept in the iPhone's Keychain and only sent to their own service.

## Install (TestFlight)

Every push to `main` compiles the app, signs it and uploads it to TestFlight.

One-time setup:

1. Repo › Settings › Secrets and variables › Actions: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_CONTENT`, `APPLE_TEAM_ID` (same values as the other Ski apps). The same API key unlocks the saved signing certificate in `signing/`, so no new certificate is created.
2. App Store Connect › Apps › **+** › New App, bundle ID `com.skistudio.home`, then re-run the workflow.

The `screenshots` file on each workflow run has pictures of the app with its demo home.

## Project

SwiftUI, iOS 18 or later. The Xcode project is generated from `project.yml` with XcodeGen.

- `SkiHome/Core` — device model, the hub that combines every service, storage
- `SkiHome/Providers` — one file per service
- `SkiHome/Views` — screens and controls
