# Writing a provider

A provider connects Carglance to a car or service. It translates between that service and the app's own types. The app handles the rest: confirmations, PIN storage, Face ID, offline data, widgets and Live Activities.

Check [what can't be included](../CONTRIBUTING.md#what-cant-be-included) before you start.

## Start small

Four methods are enough for a working dashboard. This example reads a car from a server you run yourself:

```swift
import Foundation

struct HomeServerProvider: VehicleProvider {
    let server: URL
    var id: String { "home-server:\(server.absoluteString)" }

    private struct Status: Decodable {
        let battery: Double?
        let rangeKm: Double?
        let locked: Bool?
        let readAt: Date
    }

    func vehicles() async throws -> [Vehicle] {
        [Vehicle(id: "car", name: "My car", model: "Hatchback")]
    }

    func access(to vehicle: Vehicle) async throws -> [Feature: Capability] {
        [.lock: Capability(.verified)]
    }

    func reading(of vehicle: Vehicle) async throws -> VehicleSnapshot {
        let (data, response) = try await URLSession.shared.data(from: server.appending(path: "status"))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw VehicleError.offline }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let status = try decoder.decode(Status.self, from: data)
        return VehicleSnapshot(vehicle: vehicle, updated: status.readAt, battery: status.battery,
                               range: status.rangeKm, locked: status.locked)
    }

    func send(_ command: Command, to vehicle: Vehicle, pin: String?, reading: VehicleSnapshot?) async throws -> CommandReceipt {
        guard command == .lock else { throw VehicleError.unsupported }
        var request = URLRequest(url: server.appending(path: "lock"))
        request.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: request)
        let accepted = (response as? HTTPURLResponse)?.statusCode == 200
        return CommandReceipt(accepted ? .confirmed : .rejected("The server refused the command."))
    }
}
```

Then describe it in `Providers.available`. The app builds the connection form from the fields and saves the values in the Keychain:

```swift
public static let available: [ProviderKind] = [
    ProviderKind(
        id: "home-server",
        name: "Home server",
        help: "Enter the address of your server, starting with https://.",
        fields: [.init(id: "address", title: "Address")],
        connect: { values in
            let provider = try HomeServerProvider(address: values["address"])
            _ = try await provider.reading(of: provider.vehicles()[0])
            return provider
        },
        restore: { values in try HomeServerProvider(address: values["address"]) }
    )
]

extension HomeServerProvider {
    init(address: String?) throws {
        guard let address, let url = URL(string: address), url.scheme == "https" else {
            throw VehicleError.invalid("Enter an address that starts with https://.")
        }
        self.init(server: url)
    }
}
```

`connect` should check that the values work. `restore` runs at launch, so it shouldn't use the network.

For a complete example, see [`DemoProvider`](../Sources/CarglanceCore/DemoProvider.swift).

## Rules that keep people safe

- **Leave unknown values nil.** Never replace a missing value with zero, "locked" or "closed".
- **Date a reading by when the car took it.** Set `updated` to that time, not to when you received it. The app marks readings as old after two minutes.
- **Send a command once.** Don't retry in `send`, even after a timeout.
- **Only report `.confirmed` when the car has done it.** If the service only accepted the request, return `.accepted` with a reference. The app then calls `status(of:command:vehicle:)` for up to 16 seconds.
- **Mark a feature `.verified` only if this account can use it on this car.** Leave out anything the car doesn't have, and the app hides it.

## Optional features

| To support | Do this |
|---|---|
| A control PIN | Return `true` from `requiresPIN` and check it in `verify(pin:for:)`. The app asks for it, and can save it behind Face ID. |
| Location | Implement `location(of:)` and include `.location` in `access`. |
| Charging schedules | Implement `schedule(of:)` and accept `.saveSchedule`. The app reads the schedule back before calling it saved. |
| One-way controls | List the commands the car refuses in `Capability.blocked`, such as `Command.openWindows.id`. |
| A picture of the car | Set `Vehicle.picture` to an HTTPS link. Use a transparent background, with the front of the car facing left. |

## Errors

Throw a `VehicleError` so the app can respond properly:

| Error | What the app does |
|---|---|
| `.offline`, `.busy` | Keeps the last reading and the controls it already checked |
| `.signedOut` | Forgets the saved connection and asks the user to connect again |
| `.denied` | Removes everything it saved about that car |
| `.unsupported` | Hides or explains the feature |
| `.wrongPIN` | Deletes the saved PIN and asks for it next time |
| `.invalid("…")` | Shows your message |

## Units

Distances are in kilometres, temperatures in Celsius, tyre pressure in bar and charging power in kilowatts. The app converts distance and pressure to the user's choice.
