# HEMMA – Technical Architecture

## Product decisions (locked)
- Name: HEMMA
- Platform: iPhone first
- Distribution: sideloaded IPA as the first delivery
- Smart-home source: Apple HomeKit
- Accessory ecosystem: Matter accessories already paired to Apple Home
- Visual direction: combination of the five supplied references; dark premium
- Widget: room buttons plus a large primary all-lights button

## System boundaries
HEMMA is a controller and presentation layer over the user's existing Apple Home. It does not replace Apple Home, act as a Matter commissioner, or create a separate accessory database.

SwiftUI screens -> Feature/domain layer -> HomeKit adapter -> Apple Home (including supported Matter accessories).

## Core engineering rules
1. HomeKit is the source of truth. Do not maintain a competing copy of device state.
2. Discover capabilities from services and characteristics. Never show dimming, color or color-temperature controls unless the accessory supports them.
3. Distinguish on, off, unavailable and unknown. A missing or stale value must never be presented as confirmed off.
4. A command is pending until HomeKit reports completion. Surface errors; do not optimistically claim success.
5. Bulk all-lights actions target light-capable accessories only, not every switch or outlet.
6. Avoid duplicate writes and serialize conflicting commands per characteristic, including brightness and color controls.
7. Request only permissions needed for the current feature set.
8. Keep the first release local and simple; no backend or account system.

## Initial modules
- App: app lifecycle and root navigation.
- DesignSystem: colors, typography, cards, controls and motion.
- HomeKit: authorization, discovery, observation and commands.
- Features/Dashboard: home summary and favorites.
- Features/Rooms: room list and room detail.
- Features/Devices: accessory list and capability-specific controls.
- Features/Scenes: read and activate supported HomeKit scenes.
- WidgetExtension: widget timeline and App Intents, implemented after core control is stable.
- Tests: domain mapping and command-state tests.

## First release scope
- Read homes and rooms.
- Discover accessories and supported light controls.
- On/off, brightness and color writes with per-characteristic pending-command locking and HomeKit completion/error feedback.
- Brightness where supported.
- Room-level overview.
- Favorite rooms, persisted locally and surfaced on the dashboard.
- Widget with room buttons and a prominent all-lights action, once entitlement and widget execution are validated.

## Widget implementation (current code; device validation pending)
- The WidgetKit extension is in `HEMMAWidget/HEMMAWidget.swift` and provides medium and large lighting shortcut widgets.
- Each widget button invokes `ToggleWidgetLightIntent` directly. The intent is compiled into both the app and widget extension; the extension implementation currently sets `openAppWhenRun = false` and uses its own `HMHomeManager` controller to perform HomeKit writes.
- The app target adds `ForegroundContinuableIntent` conformance in `HEMMA/App/WidgetIntentForegroundMode.swift`. Do not describe the current widget as a deep link: the active widget buttons are App Intent buttons, not URL buttons.
- Widget status is shared through the `group.se.hemma.shared` App Group suite. The main app refreshes and publishes observed light states; the widget intent also refreshes snapshots and requests a timeline reload after successful actions.
- A single-device status is written to the shared store only after its HomeKit write completes. For a room action, every light must be reachable and have a readable state before the operation starts. The room snapshot is invalidated before the multi-light write and is published as the requested state only after every write succeeds. A failed or partial operation must not be presented as a confirmed room state.
- CI verifies that the widget extension is embedded in the built app and has the WidgetKit extension point. This is a packaging check, not proof that widget actions work on a physical device.
- Physical-device validation is still required for widget gallery visibility, App Group entitlement/signing, HomeKit authorization in the widget execution process, actual accessory writes, failure handling and timeline refresh. Until that is completed, do not claim that the widget is production-verified.


## Explicitly deferred
- Matter commissioning / pairing.
- Cameras and live video.
- Energy analytics unless accessories expose reliable energy characteristics.
- Custom cloud sync.
- Complex automation authoring.
- Apple Watch app.

## Widget validation constraints
- Keep the CI Xcode 16.4 / iOS 18.5 SDK and iOS 17 deployment target as the compatibility baseline until the workflow is deliberately upgraded and verified.
- App Intent execution differs between the main app and widget extension. The current source deliberately has separate target membership and runtime behavior; do not replace it with a deep-link design or newer App Intents APIs without a minimal build-and-device test against the actual CI SDK.
- App Group access depends on matching entitlements and signing in both targets. A successful compile or embedded-extension check does not validate the entitlement on a sideloaded device.
- HomeKit authorization is determined from `HMHomeManager.authorizationStatus`; never infer authorization merely because the homes callback ran.
- Widget state is a cached presentation snapshot, not a live HomeKit connection. Unknown, stale or failed values must never be shown as confirmed off or confirmed on.
- Before calling widget control stable, test a real light and a multi-light room on a physical iPhone, including unreachable accessories, a failed write, app termination, HomeKit permission denial and a widget timeline refresh.


### Apple documentation reviewed
- [Adopting App Intents to support system experiences](https://developer.apple.com/documentation/appintents/adopting-app-intents-to-support-system-experiences)
- [IntentExecutionTargets](https://developer.apple.com/documentation/appintents/intentexecutiontargets)
- [Configuring the runtime behavior of your app intents](https://developer.apple.com/documentation/appintents/configuring-the-runtime-behavior-of-your-app-intents)
- [AppIntent.supportedModes](https://developer.apple.com/documentation/appintents/appintent/supportedmodes)
