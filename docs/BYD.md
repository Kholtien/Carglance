# BYD connection (private build)

This fork adds a BYD provider that talks to BYD's overseas cloud the way the BYD app does. It's a Swift port of
[pyBYD](https://github.com/jkaberg/pyBYD) (MIT, commit `f13972c`), the library behind the Home Assistant
[BYD Vehicle](https://github.com/jkaberg/hass-byd-vehicle) integration. pyBYD's licence is in
[licenses/pyBYD-LICENSE.txt](licenses/pyBYD-LICENSE.txt).

**Keep this build private.** `Sources/CarglanceCore/Resources/bangcle_tables.bin` holds cipher tables that pyBYD's
authors extracted from BYD's Android app, and the API is undocumented. Both are excluded by
[CONTRIBUTING.md](../CONTRIBUTING.md), so this can't go upstream, and BYD's terms may not allow it.

## What it does

| Carglance | BYD endpoint |
|---|---|
| Connect | `/app/account/login` (password login, Australia/NZ server `dilinkappoversea-au.byd.auto`) |
| `vehicles()` | `/app/account/getAllListByUserId` |
| `access(to:)` | `/vehicle/vehicleswitch/getLatestConfig` (the car's `functionNo` list) |
| `reading(of:)` | `/vehicleInfo/vehicle/vehicleRealTimeRequest` then `…Result`, plus `/control/getStatusNow` for climate |
| `location(of:)` | `/control/getGpsInfo` then `…Result` |
| `verify(pin:for:)` | `/vehicle/vehicleswitch/verifyControlPassword` |
| `send` / `status` | `/control/remoteControl` once, then `/control/remoteControlResult` with the serial |

Commands: lock, unlock, climate start and stop (automatic mode), flash lights, find car, close windows, and open
windows or boot only where the car declares them. Charging, seats and schedules aren't ported.

Two connections are offered: **BYD (Australia) · read only**, which never offers or sends a command, and
**BYD (Australia)**, which does after the control PIN.

## Where secrets go

- Email and password: the app's existing `ConnectionStore`, in this device's Keychain (`ThisDeviceOnly`, no iCloud).
- Session tokens: memory only. The app signs in again after a relaunch or after 12 hours.
- Control PIN: the app's existing `ControlPINStore`, behind Face ID if you choose. BYD receives its MD5.
- Last lock reading: moved from `UserDefaults` to the Keychain in this fork.
- Network: only `https://dilinkappoversea-au.byd.auto` (and BYD's own picture links). Ephemeral URL session, nothing
  cached on disk, no logging. pyBYD's MQTT push channel isn't used; results are polled.

The login request carries the password in a `signKey` field, inside the Bangcle envelope and TLS, because the
official app does the same.

## What was tested

Without a Mac, nothing here was compiled. `Tests/CarglanceCoreTests/BYDTests.swift` checks the hashes, signatures,
inner AES, Bangcle envelope, climate parameters and whole login and request envelopes against values produced
by pyBYD's own Python code, and runs the provider against a scripted fake cloud. The workflow in
`.github/workflows/build.yml` runs `swift test` on a macOS runner.

## Before trusting it with commands

1. Use a second BYD account that your car is shared with ("Family and friends"), with its own control PIN.
   Signing in here can sign the BYD app out on the main account.
2. Start with the read-only connection and compare each value with the BYD app: battery, both ranges, odometer,
   locks, doors, boot, windows, tyre pressures, climate, charging.
3. Then try flash lights, then lock, then climate. Unlock last.
4. BYD counts wrong control PINs and can lock remote control after a few. The app never retries a refused PIN.
