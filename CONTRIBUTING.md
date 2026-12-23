# Contributing

Thanks for helping. Good places to start are new widgets, layouts, accessibility, translations, support for other body shapes, and original car artwork.

For anything large, open an issue first so we can agree on the approach.

## What can't be included

These apply to pull requests, issues and comments:

- **Code, keys, certificates or tables taken from a car maker's app or firmware**, or anything derived from them.
- **Connections to private services** that the operator hasn't documented for outside developers or given permission to use.
- **Anyone's real data**, including VINs, account details, tokens, locations and recorded network traffic. Use made-up values in tests.
- **Car maker logos, icons or photos.** The artwork that's already here is covered in [NOTICE.md](NOTICE.md).

A provider can be included when it uses a public API whose terms allow it, or a service that you run yourself.

## Make a change

1. Fork the repository and create a branch.
2. If you add, move or remove a file, or change `project.yml`, install [XcodeGen](https://github.com/yonaskolb/XcodeGen) and run `xcodegen`. Commit the updated project.
3. Run the tests:

   ```sh
   swift test
   xcodebuild test -project Carglance.xcodeproj -scheme Carglance \
     -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
   ```

4. For a visual change, include before and after screenshots. Check dark mode, large text and Reduce Motion.

## Guidelines

- **Stay native.** Use Apple's frameworks and controls, and avoid new dependencies.
- **Be honest about the car's state.** Show a missing value as missing, and an old one as old. Never guess.
- **Send each command once.** The car may have acted on it even if the reply was lost.
- **Keep private data private.** Widgets never receive lock status, location or connection details.

By contributing, you agree to license your work under the [MIT License](LICENSE).
