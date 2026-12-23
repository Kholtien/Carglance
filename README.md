<img src="App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="Carglance icon">

# Carglance

What a car's iPhone app could feel like: native, quick and useful without opening it. Built with SwiftUI, with no third-party dependencies.

Carglance runs with a **simulated car**. It doesn't include a connection to a real one.

<p>
  <img src="docs/images/dashboard.jpg" width="24%" alt="Dashboard with range, battery, controls and climate">
  <img src="docs/images/charging.jpg" width="24%" alt="Dashboard while charging, with a green glow under the car">
  <img src="docs/images/climate.jpg" width="24%" alt="Climate, with the car seen from above and controls for each seat">
  <img src="docs/images/status.jpg" width="24%" alt="Vehicle status, with tyre pressure beside each wheel">
</p>
<p>
  <img src="docs/images/live-activity.jpg" width="48%" alt="Charging Live Activity in the Dynamic Island">
  <img src="docs/images/widget.jpg" width="48%" alt="Medium Home Screen widget with range, battery and three buttons">
</p>

## What's in it

- **Dashboard:** range, battery, locks and quick controls. You can rearrange the cards and choose from three layouts.
- **Climate:** temperature, duration, and heating and cooling for each seat. The car turns to show its cabin as you open the page.
- **Vehicle status:** tyre pressure beside each wheel, plus doors, windows, warning lights and fuel for hybrids.
- **Charging:** power, time left and a charging schedule.
- **Widgets:** small, medium, large and Lock Screen, with buttons you choose.
- **Live Activity:** charging progress on the Lock Screen and in the Dynamic Island.
- **Siri and Shortcuts:** check range, charging or locks, lock or unlock, and open climate.
- **iPhone Duo:** a two-column layout when there's room.

It also handles the less visible parts: a control PIN with Face ID, confirmation before opening the car, a saved dashboard when you're offline, and clear labels when a reading is old or missing.

## Run it

You need a Mac with Xcode. Carglance is tested with Xcode 27.1 and supports iOS 17 and later.

1. Clone the repository and open `Carglance.xcodeproj`.
2. Choose an iPhone simulator and press Run.
3. Tap **Explore demo**.

To run it on your own iPhone, create `Config/Local.xcconfig` with your own values. Git ignores this file.

```
DEVELOPMENT_TEAM = YOURTEAMID
BUNDLE_ID = com.yourname.carglance
```

The widgets share data with the app through an App Group, which Xcode creates from your bundle ID.

## How it's organized

| Folder | Contents |
|---|---|
| `Sources/CarglanceCore` | Models, the provider interface, the simulated car, storage and artwork |
| `App` | The app |
| `Widgets` | Widgets and the Live Activity |
| `Shared` | The refresh action used by both |
| `Tests`, `UITests` | Unit and UI tests |

The app talks to a car only through [`VehicleProvider`](Sources/CarglanceCore/VehicleProvider.swift). The simulated car is one implementation. [Writing a provider](docs/PROVIDERS.md) explains how to add another.

## Contribute

Ideas, designs and code are all welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first, because there are limits on which car connections can be included.

## License

The code is available under the [MIT License](LICENSE). **The car artwork isn't included in that license.** See [NOTICE.md](NOTICE.md).

Carglance is an independent project and isn't affiliated with or endorsed by BYD or any other car maker.
