# Notice

Carglance is an independent project. It isn't affiliated with, endorsed by or sponsored by BYD or any other car maker.

## Car artwork

These files show a BYD Han, including its badge:

- `Sources/CarglanceCore/Resources/CarArtwork.xcassets`
- `docs/images`

BYD's name, badge and vehicle designs belong to their owner. The images only illustrate the app. **The MIT License doesn't cover them**, and it gives you no right to use BYD's trademarks or designs.

If you distribute your own version, replace the artwork first. All of it is in the one asset catalog:

| Image | Size | Used for |
|---|---|---|
| `Car-<color>` | 1320 × 648 | Dashboard |
| `Car-<color>-widget` | 630 × 309 | Widgets and Live Activities |
| `Car-<color>-compact` | 84 × 42 | Dynamic Island and Lock Screen |
| `Cabin-<color>` | 576 × 1200 | Climate and vehicle status, from above |

The camera move between the outside and overhead views is fitted to these images. For a different car, set its `artwork` to `.generic`. The app then uses the picture your provider supplies, or a car symbol, along with a plain overhead diagram.
