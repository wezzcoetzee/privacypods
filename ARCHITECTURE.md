# Architecture

PrivacyPods is a macOS menu bar app that reads AirPods head motion, blurs the displays its owner is not looking at, and locks the Mac when they walk away. It is one Swift module and one process with no server: sensors feed a single coordinator, which decides what to cover and when to lock.

The [README](README.md) covers behaviour, settings and building, [Core/README.md](Sources/PrivacyPods/Core/README.md) the shared types, protocols and module ownership, and [docs/PERMISSIONS.md](docs/PERMISSIONS.md) each permission.

## Topology

```mermaid
flowchart LR
    pods["AirPods"]
    input["Keyboard and pointer"]

    subgraph app["PrivacyPods process"]
        head["HeadTracking"]
        gaze["Gaze"]
        presence["Presence"]
        coord["App: AppCoordinator"]
        overlay["Overlay"]
        ui["App: menu bar and windows"]
    end

    capture["ScreenCaptureKit"]
    lock["login.framework or pmset"]
    profiler["IOBluetooth and system_profiler"]
    defaults[("UserDefaults")]

    pods -->|"motion via CoreMotion"| head
    input -->|"NSEvent monitors, Carbon hotkey"| gaze
    head -->|"samples, wear state"| coord
    gaze -->|"gaze state, input activity"| coord
    coord -->|"head events, anchors"| gaze
    coord -->|"wear, gaze, input"| presence
    profiler -->|"signal strength"| presence
    presence -->|"presence state"| coord
    coord -->|"displays to blur"| overlay
    capture -->|"display frames"| overlay
    coord -->|"lock"| presence
    presence -->|"ScreenLocker"| lock
    ui -->|"pause, anchor, settings"| coord
    coord -->|"settings"| defaults
```

The directories under `Sources/PrivacyPods/` never call each other. [`ProviderFactory`](Sources/PrivacyPods/App/ProviderFactory.swift) builds every provider and [`AppCoordinator`](Sources/PrivacyPods/App/AppCoordinator.swift) is the only reader of their streams, so any cross-module behaviour is wired there. `ScreenLocker` lives in `Presence` but the coordinator drives it.

## Main flow

```mermaid
sequenceDiagram
    participant H as HeadTracking
    participant C as AppCoordinator
    participant G as Gaze
    participant P as PresenceEngine
    participant O as Overlay
    participant L as ScreenLocker

    G-->>C: sustained input at the cursor
    C->>G: anchor that display to the current head pose
    H-->>C: head sample or wear change
    C->>G: ingest
    C->>P: ingest
    G-->>C: looking at a display, away, or unknown
    C->>P: ingest gaze
    C->>O: set the displays to blur
    P-->>C: away since a time
    C->>C: AwayPolicyRunner weighs elapsed time
    C->>O: blur every display
    C->>L: lock
    L-->>C: screen-locked notification
    C->>C: close the run gate
```

Two decisions stay separate. Gaze chooses what to blur while the owner is at the Mac (`BlurMode.displaysToBlur`). Presence drives the away escalation, which covers every display whatever the blur mode, even Off.

**The run gate** is `enabled && not locked`. Closing it stops head tracking, input monitors, presence and the hotkey, clears the overlay, resets the escalation and drops the anchors. Start any new sensor or timer behind it.

## Away lifecycle

What [`AwayPolicyRunner`](Sources/PrivacyPods/Presence/AwayPolicyRunner.swift) has done about an absence:

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Blurred: "away past the blur delay"
    Idle --> LockHeld: "away past the lock delay, or lock immediately"
    Blurred --> LockHeld: "away past the lock delay"
    Blurred --> Idle: "presence no longer away"
    LockHeld --> Idle: "owner looks at a pre-lock anchor"
    LockHeld --> Idle: "failed lock dismissed"
    LockHeld --> Idle: "run gate closes (lock took, or pause)"
```

`LockHeld` means a lock was asked for and is pending or failed. Presence alone never leaves it, because a passer-by's typing looks like the owner's return. For the same reason an anchor recorded after the lock request does not count. If the anchors are gone (the AirPods disconnected), only dismissing or pausing clears it.

## Boundaries and constraints

| Rule | What breaks otherwise |
|---|---|
| Missing head data is `unknown`, never `away` or "not worn". Presence turns it into `away` only when the AirPods disconnect soon after being worn and no input follows ([`AwayEvidence`](Sources/PrivacyPods/Presence/AwayEvidence.swift)) | The Mac locks while its owner is reading, or because an iPhone took the AirPods |
| `FailMode` governs blur only | A sensor gap would become a lock |
| A lock counts only once the screen-locked notification arrives | The `pmset` fallback sleeps the displays without locking unless "Require password" is immediate |
| Each `events` stream has one consumer | A second `for await` loop splits the events between them |
| Motion is requested through `AppCoordinator.request(_:)` | The probe starts the motion stream outside the run gate |
| Run the app through LaunchServices, not as a binary from a terminal | TCC blames the terminal and the process is killed with `SIGABRT` ([spike](spike/README.md)) |
| A covered display stays covered when capture fails or has not started | The live screen shows through |
| The overlay sits below the menu bar | Pause becomes unreachable once every display is covered |
| Anchors are session-scoped and never persisted | The headphones' reference frame changes when the stream restarts, so a saved anchor points nowhere |
| New `AppSettings` fields decode with a fallback | Stored preferences are discarded on upgrade |

## Key decisions

| Chosen | Rejected | Why |
|---|---|---|
| Continuous anchoring from typing and pointer movement | One-time calibration | Yaw is relative and drifts within minutes |
| A failed lock keeps the blur until the owner is provably back | Clearing it on any input | Input cannot tell the owner from a passer-by ([#10](https://github.com/wezzcoetzee/privacypods/pull/10)) |
| `SACLockScreenImmediate` from the private `login.framework` | `CGSession -suspend` | The latter no longer exists on macOS 26 |
| `system_profiler` for signal strength when IOBluetooth gives none | `IOBluetoothDevice.rawRSSI()` alone | It returned 0 for every device on macOS 26.6 ([spike](spike/README.md), 2026-09-21). The subprocess is slow, so proximity only corroborates |
| Carbon `RegisterEventHotKey` for the anchor shortcut | `NSEvent` monitor | Works without Input Monitoring |
| A flat scrim over the blurred frame | `NSGlassEffectView` | It refracts what is behind the window, which leaks it |
| 480 px, 4 fps capture, surfaces released after 15 s idle | Larger captures and overlay windows kept alive | Background memory, GPU and CPU cost ([#12](https://github.com/wezzcoetzee/privacypods/pull/12)) |
| No App Sandbox, no App Store | Sandboxed distribution | The private lock call and the TCC permissions do not survive the sandbox |
