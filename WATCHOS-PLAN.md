# Plan: Apple Watch output for Soma Mobile apps

Status: watch packaging and opt-in finite-state complications are implemented.
See the Apple Watch section in GRADUAL.md for commands and supported families.
On the watchOS 26.2 Series 11 simulator, the Activity Digital face displayed
the counter in its top-left slot. Tapping it opened the app, and incrementing
the counter changed the face from 1 to 2. The unsigned device project also
builds. Physical-device installation remains open.

## Goal

Build the same checked Mobile programs that `soma ios` packages today as
standalone Apple Watch apps:

- `soma watch app.soma --output App.app` packages a watchOS simulator app
  that installs with `xcrun simctl install`.
- `soma watch app.soma --device-project DIR` writes a signable Xcode project
  that runs on your own paired watch from Xcode, with no TestFlight or App
  Store step.

The Mobile vocabulary, model, reducers and the build itself stay the same.
Only a few runtime fragments and the packager change.

## How `soma ios` works today

| Piece | File | Role |
|---|---|---|
| Mobile vocabulary | `theories/Soma/Mobile.v` | `make_app`, `TextApp`, `LiveApp`, `PortableApp` and their widgets |
| Swift generation | `toplevel/somaMobile.ml` (+ `somaMobileTerms.ml`, `somaMobilePortable.ml`) | `soma build` writes `NAME.swift` beside the `.vo` |
| Runtime fragments | `toplevel/somaMobileViews.ml`, `toplevel/somaMobileMedia.ml` | Swift helpers included when a program uses those widgets |
| HTML output | `toplevel/somaMobileBrowser.ml` | Standalone HTML for portable apps (unaffected) |
| Packager | `topbin/soma-ios.py`, started by `"ios" :: args` in `topbin/soma.ml` | Simulator `.app` via `swiftc`, or an XcodeGen device project |
| Checks | `dev/mobile-check.sh`, `dev/mobile-ui/` | Deterministic generation, simulator UI smoke tests |

`soma build` writes the Swift once, with no platform input. The plan keeps it
that way: one Swift source that compiles for both iOS and watchOS, with the
platform chosen at packaging time.

## Findings (checked against Xcode 26.2, watchOS 26.2 SDK)

Each runtime fragment was type-checked on its own with
`xcrun --sdk watchsimulator swiftc -typecheck -target arm64-apple-watchos10.0-simulator`:

| Fragment | watchOS errors | Cause |
|---|---|---|
| `SomaMobileMedia.files` | 0 | — |
| `SomaMobileMedia.audio` (`RecordAudio`) | 0 | `AVAudioRecorder`, `AVAudioSession` and `AVAudioApplication` exist on watchOS |
| `SomaMobileViews.preview` (`ImagePreview`, `AudioPreview`) | 0 | `UIImage`, `AVKit.VideoPlayer` and `AVPlayer` exist on watchOS |
| `SomaMobileViews.common` | 7 | `UIKeyboardType`, `.keyboardType(_:)`, `UIAccessibility.post` |
| `SomaMobileMedia.photo` (`Photo`) | 26 | `UIImagePickerController`, `UIViewControllerRepresentable`, `AVCaptureDevice` (no camera) |

`import UIKit` itself compiles on watchOS, since watchOS has a UIKit subset.
`AccessibilityNotification.Announcement(_:).post()` type-checks on both iOS 17
and watchOS 10.

The rest of the generated app uses `URLSession`, `UserDefaults`,
`NavigationStack`, `navigationDestination(item:)`, two-parameter `onChange`,
`ScrollView`, `Canvas` and CoreText font registration. All of these exist on
watchOS 10, which is the deployment target matching the current iOS 17 floor.
Step 1 confirms this on whole generated apps.

XcodeGen 2.45.4 can generate a single-target, watch-only app: target
`type: application`, `platform: watchOS`, `deploymentTarget: "10.0"`, with
`WKApplication` and `WKWatchOnly` set to true. It builds for `watchsimulator`,
and the resulting `Info.plist` has `MinimumOSVersion` 10.0 and the watch device
family. No iOS companion target is needed.

## Design decisions

1. **One Swift source.** Guard platform differences with `#if os(watchOS)` /
   `#if os(iOS)` inside the runtime fragments, so `soma build` output is
   unchanged and the iOS and watchOS packages come from the same file.
2. **A new `soma watch` command,** sharing the packager with `soma ios`. The
   packager takes a platform (`ios`, the default, or `watchos`).
   `soma ios --platform watchos` can be an alias.
3. **Reject `Photo` on watch at packaging time,** with a clear diagnostic.
   Generated Swift already marks camera use with `// soma-requires: camera`,
   and the packager already reads those markers for privacy checks. The camera
   fragment also gets an `#if os(iOS)` guard, so a watch type-check never sees
   UIKit picker types.
4. **Watch-only apps,** not iPhone apps with an embedded watch extension.
   They install and run without an iPhone counterpart. A companion app can come
   later.
5. **watchOS 10 deployment target,** the API level equivalent to iOS 17.

## Implementation steps

### 1. Baseline: type-check whole generated apps for watchOS

Before editing anything:
1. Run `soma build` on each example: `mobile_counter`, `mobile_text`,
   `mobile_feed`, `mobile_catalog` and `mobile_portable`.
2. Type-check each `.swift` against the watchOS simulator SDK.
3. Record the full error list. The fragment results above predict that only
   `Field`, `OperationStatus` and `Photo` fail.

If the app scaffold in `somaMobile.ml` also fails anywhere, fold that into
step 2.

### 2. Runtime guards (`toplevel/somaMobileViews.ml`, `toplevel/somaMobileMedia.ml`)

- **Field keyboard.** Replace `let keyboard: UIKeyboardType` in `MobileField`
  with a Soma-owned `enum MobileKeyboard { case \`default\`, emailAddress, URL, numberPad }`.
  - On iOS, map it to `UIKeyboardType` and apply `.keyboardType`, inside
    `#if os(iOS)`.
  - On watchOS, ignore it: text entry is dictation, Scribble or the keyboard.
  - The generator in `somaMobilePortable.ml` (the `MobileField(... keyboard:.<case>`
    line) keeps emitting the same case names, so generated text doesn't change.
- **Status announcements.** Change `MobileStatus` to use
  `AccessibilityNotification.Announcement(next).post()` on both platforms,
  which also drops `UIAccessibility`.
- **Photo.** Wrap `SomaMobileMedia.photo` in `#if os(iOS)` ... `#endif`.
- **Layout fit on watch:**
  - Under `#if os(watchOS)`, ignore `Layout`'s optional maximum width.
  - Keep the existing outer `ScrollView` in `MobileScreen`.
  - Check that the portable root (`NavigationStack { MobileScreen(...) }`)
    scrolls on a 41 mm screen.
  - Adjust only what the smoke tests or screenshots show is broken.
- iOS output must stay functionally identical. `dev/mobile-check.sh`'s
  determinism checks keep passing, and the iOS UI tests still pass.

### 3. Packager (`topbin/soma-ios.py`, `topbin/soma.ml`)

- **Command.** In `topbin/soma.ml`, add `"watch" :: args` next to `"ios"`,
  starting the same helper with a leading `--platform watchos`. Update the
  help text and usage errors to say `soma watch`.
- **Platform table** in `soma-ios.py`:

  | | iOS (today) | watchOS |
  |---|---|---|
  | SDK | `iphonesimulator` | `watchsimulator` |
  | swiftc target | `ARCH-apple-ios17.0-simulator` | `ARCH-apple-watchos10.0-simulator` |
  | `CFBundleSupportedPlatforms` | `iPhoneSimulator` | `WatchSimulator` |
  | `UIDeviceFamily` | `[1, 2]` | `[4]` |
  | `MinimumOSVersion` | `17.0` | `10.0` |
  | Extra keys | `LSRequiresIPhoneOS`, `UILaunchScreen` | `WKApplication: true`, `WKWatchOnly: true` |
  | `SomaMobileTarget` | `simulator` | `watch-simulator` |
  | XcodeGen `platform` / `deploymentTarget` | `iOS` / `17.0` | `watchOS` / `10.0` |

- Keep `SomaMobileTarget` distinct per platform, so `publish()` refuses to
  replace an iOS bundle with a watch bundle or the reverse.
- **Camera check.** For `watchos`, a `// soma-requires: camera` marker fails
  with: "soma watch: Photo needs a camera, which Apple Watch lacks; remove it
  or build with soma ios".
- **Privacy.** Keep `microphone` and `localNetwork` from `NAME.ios.json`. A
  `camera` entry is ignored for watch builds. Reuse the existing file rather
  than adding a `.watch.json`.
- **Default output name:** `NAME.app`, the same as iOS. Callers pass
  `--output` to keep both.

### 4. Real-device path (no TestFlight)

`soma watch app.soma --bundle-id com.example.app --device-project DIR` writes
an XcodeGen project with the single watch-only target above. To install:
1. Open `DIR/SomaMobile.xcodeproj` and choose a signing team. A free Apple ID's
   personal team works.
2. Pick the paired watch as the destination and Run.

Document the requirements in `GRADUAL.md`:
- The watch must be paired with an iPhone that Xcode can see.
- Developer Mode must be on (watch Settings › Privacy & Security, available
  after Xcode first connects).
- Free-team builds expire after 7 days and need re-running from Xcode.
- The first install over the iPhone link can be slow.

Optionally, try `xcrun devicectl device install app --device <watch>` for
command-line reinstalls once a signed build exists. Treat it as a note, not a
requirement.

### 5. Checks

- **`dev/mobile-check.sh`:** when `xcrun --sdk watchsimulator --show-sdk-path`
  succeeds, type-check every example's generated Swift for watchOS and iOS
  (`swiftc -typecheck`). Skip with a message when the SDK is missing.
- **New `dev/mobile-watch-check.sh`:**
  - `soma watch` packages `mobile_counter`, `mobile_text` and `mobile_feed`.
  - Each installs and launches on a booted watch simulator (`SIMULATOR_UDID`).
  - It asserts `soma watch mobile_catalog.soma` fails with the camera
    diagnostic.
  - It asserts the produced `Info.plist` keys match the platform table above.
- **Watch UI smoke tests:** add a `bundle.ui-testing` target for `platform: watchOS`
  to `dev/mobile-ui/project.yml`, reusing `CounterTests` and `TextTests` where
  their queries carry over. Confirm Xcode 26 runs XCUITest on watch simulators
  before relying on it. If it doesn't, the launch-and-screenshot check in
  `mobile-watch-check.sh` is the fallback.
- **Camera-free catalog variant:** add one to the examples
  (`mobile_catalog_watch` or a parameter), so `Post`, `Upload` and
  `RecordAudio` are exercised on watch.

### 6. Documentation

- Add a "Native Apple Watch apps" section to `GRADUAL.md` after the iOS
  section, covering:
  - the commands;
  - the supported widgets, which is all of them except `Photo`;
  - the `Field` keyboard being ignored;
  - the device install steps from step 4;
  - the check scripts.
- Mention `soma watch` wherever `soma ios` is documented, for example in the
  help output.

## Acceptance criteria

- `soma watch` packages all camera-free examples for the watch simulator, and
  they launch and respond to taps there.
- `soma watch mobile_catalog.soma` fails before compiling, with the camera
  diagnostic.
- `soma ios` output and behaviour are unchanged: `dev/mobile-check.sh` and the
  iOS UI smoke tests pass.
- A `--device-project` watch project builds for `watchos` with automatic
  signing and runs on a paired watch.
- `GRADUAL.md` documents all of the above.

## Risks and open questions

- **Small screens.** Rows of buttons (`Row`, `Layout Across`) and long
  `Each`/`Keyed` lists may need watch styling, such as vertical stacking under
  a width threshold. Handle it from screenshots rather than speculatively.
- **Networking.** `URLSession` on watch goes through the paired iPhone or
  Wi-Fi. Local-network catalog endpoints (`localNetwork`) need checking on a
  real watch, not just the simulator.
- **Audio.** Watch recording works, but microphone permission prompts and
  interruption behaviour differ. Verify on hardware.
- **Persistence.** `UserDefaults` is per device. A watch app's saved model is
  separate from an iPhone app's. Syncing would need WatchConnectivity and is
  out of scope.
- **XCUITest on watchOS** availability in this Xcode, as noted in step 5.

## Later (out of scope here)

- Watch-specific views alongside the shared model, for example an optional
  `watch_view` on `PortableApp`.
- Additional complication layouts and model types, and dedicated Smart Stack views.
- Digital Crown input and haptics as widgets.
- An iOS companion that embeds the watch app, and model sync between the two.
