# Architecture overview

## 1. Constraints that shape the design

1. **One process.** A sandboxed iOS app cannot `fork`/`exec` a Windows program or
   a Wine server. Wine, the CPU translator, and the graphics layer must run
   inside the Rocram process. Wine's server runs as a thread. Madeira proved
   this model on stock iOS.
2. **JIT is required for usable speed.** FEX-Emu's dynamic recompiler (and
   Box64's DynaRec) writes ARM64 code at runtime. On stock iOS this only works
   while a debugger is attached to a process that has `get-task-allow`. Without
   JIT the engine can only interpret, which is far too slow for Roblox.
3. **iOS 26 TXM/SPTM needs a second step.** On TXM-capable hardware (StikDebug
   classifies iPhone 14,2 and later, which includes the iPhone 13 Pro Max, as
   TXM-capable on iOS 26), attaching a debugger is not enough. Each executable
   memory region must be prepared through a breakpoint protocol handled by the
   StikJIT script (`universal.js`). The engine's JIT allocator must implement
   that protocol.
4. **Memory is capped per process by jetsam**, not by physical RAM. On a 6 GB
   iPhone the practical limit for a foreground app is roughly 2–3 GB and varies
   with system pressure. Studio alone asks for 3 GB minimum.
5. **No App Store distribution.** JIT through a debugger, unsigned executable
   downloads, and the Review Guidelines (2.5.2 and 4.7) rule it out. Rocram is
   sideloaded, like Madeira.

## 2. Layers

```
┌──────────────────────────────────────────────────────────────────────┐
│ UI Layer (SwiftUI)                                                   │
│  Home · Library · Performance · Memory+ · Developer · Settings       │
└───────────────▲──────────────────────────────────────────────────────┘
                │ observes @Published state, sends user intents
┌───────────────┴──────────────────────────────────────────────────────┐
│ App layer (Rocram target)                                            │
│  AppModel · JITManager · InstallationManager · MemoryPlusManager     │
│  PerformanceMonitor · CPUMonitor · MemoryMonitor · InputManager      │
│  EngineCoordinator · CacheCoordinator · DeveloperConsole             │
└───────┬──────────────────┬───────────────────┬───────────────────────┘
        │ pure logic       │ Mach / Metal /    │ external boundary
┌───────▼──────────┐ ┌─────▼─────────────┐ ┌───▼──────────────────────┐
│ RocramCore       │ │ iOS platform      │ │ Emulation Engine          │
│ (Swift package)  │ │ APIs              │ │ (not in this repository)  │
│ settings, logs,  │ │ sysctl, task_info,│ │ FEX-Emu + Wine ARM64EC +  │
│ Roblox API,      │ │ os_proc_available_│ │ DXMT + D3D12 runtime      │
│ manifest, ZIP,   │ │ memory, Metal,    │ │ JIT allocator with iOS 26 │
│ PE reader, rules │ │ thermalState,     │ │ breakpoint protocol       │
│                  │ │ GameController    │ │                           │
└──────────────────┘ └───────────────────┘ └───────────────────────────┘
```

The engine is a separate build output (static libraries and frameworks) linked
into the app. The repository keeps a hard boundary: the app never pretends the
engine is present. `EngineCoordinator` checks for the engine's component files
and reports each missing component by name.

## 3. Component dependency diagram

```mermaid
flowchart TD
    UI[SwiftUI Views] --> AM[AppModel]
    AM --> JIT[JITManager]
    AM --> INST[InstallationManager]
    AM --> PERF[PerformanceMonitor]
    AM --> MEM[MemoryPlusManager]
    AM --> ENG[EngineCoordinator]
    AM --> LOG[DeveloperConsole / LogStore]
    AM --> SET[SettingsStore]
    AM --> INP[InputManager]

    JIT --> SJ[JITBuiltInHost]
    SJ --> SD[StikDebug URL scheme, optional]
    SJ --> SJF[RocramJITHelper.appex: StikJIT.framework]
    JIT --> JT[JIT self-test: MAP_JIT + arm64 code + TXM protocol]

    INST --> API[RobloxDeploymentAPI]
    INST --> MAN[PackageManifest]
    INST --> ZIP[ZipArchive / Inflate]
    INST --> PE[PEParser]
    INST --> COMP[CompatibilityAnalyzer]
    INST --> FS[InstallStore on disk]

    PERF --> CPU[CPUMonitor thread_info]
    PERF --> MEM
    PERF --> THERM[ProcessInfo.thermalState]
    PERF --> DISP[CADisplayLink]
    PERF --> LOG

    MEM --> MP[MemoryMonitor task_vm_info]
    MEM --> MPS[Memory pressure source]
    MEM --> CC[CacheCoordinator]
    CC --> C1[Log buffer]
    CC --> C2[Icon / asset caches]
    CC --> C3[Engine texture cache when engine is present]

    ENG --> JIT
    ENG --> PERF
    ENG --> INP
    ENG --> ENGINE[Embedded engine]

    UI --> CORE[RocramCore]
    API --> CORE
    MAN --> CORE
    ZIP --> CORE
    PE --> CORE
    COMP --> CORE
    SET --> CORE
    LOG --> CORE
```

## 4. Modules

| Module | Location | Responsibility | Depends on |
|---|---|---|---|
| Settings Manager | `RocramCore/Settings`, `Rocram/Managers` | Typed settings persisted as JSON: resolution scale, FPS limit, quality, profile, JIT method, input, logging. | Foundation |
| Developer Console | `RocramCore/Logging`, `Rocram/Features/Developer` | Thread-safe ring buffer of log entries with severity, category, search, export. | Foundation |
| Roblox Installation Manager | `RocramCore/Roblox`, `Rocram/Managers/Installation` | Official version API, deployment history, manifests, downloads with progress, ZIP extraction, install records, storage accounting. | RocramCore |
| Compatibility analysis | `RocramCore/Compatibility` | Reads PE headers and imports of a package, detects architecture and DirectX/anti-cheat indicators, produces findings with confidence and sources. | RocramCore |
| JIT Manager | `Rocram/Managers/JIT`, `Rocram/Features/JIT` | Detects debugger/entitlement state, runs a real JIT self-test, builds StikDebug URLs, reports TXM status from StikJIT when linked, never assumes success. | Darwin, Security SPI (optional), StikJIT.framework (optional) |
| Emulation Engine boundary | `Rocram/Managers/Engine` | Protocol the engine implements, component inventory check, launch preconditions (JIT ready, engine present, installation valid), error reporting. | JIT Manager |
| Memory+ Manager | `Rocram/Managers/Memory`, `Rocram/Features/Memory` | Memory readings, pressure handling, cache trimming levels, action log. | Mach, Dispatch |
| Performance Manager | `Rocram/Managers/Monitoring` | CPU (per-thread), memory, thermal state, display refresh, session frame statistics from the engine. | Mach, UIKit, QuartzCore |
| Input Manager | `Rocram/Managers/Input`, `Rocram/Features/Controls` | Touch-to-mouse configuration, virtual keyboard/mouse state, key mapping, external keyboard/mouse and controller detection. | UIKit, GameController |
| UI Layer | `Rocram/Features`, `Rocram/DesignSystem` | Views only. No emulator logic in views. | AppModel |

## 5. Key flows

### JIT enable flow

1. User picks a method: Built-in StikJIT (default), StikDebug, or Wait for
   Debugger.
2. `JITManager` checks `get-task-allow` with `SecTaskCopyValueForEntitlement`.
   Missing → state `failed(reason)` and stop.
3. For Built-in StikJIT: probe TXM/SPTM status through the bundled
   `RocramJITHelper.appex`; prepare checks LocalDevVPN and the Developer Disk
   Image through StikJIT.framework. Then `JITBuiltInHost` sends an `enable`
   request (host PID, pairing data, force-script flag) to the helper. The
   helper runs `StikJIT.enableJIT` on one serial queue. For StikDebug: open
   `stikdebug://enable-jit?bundle-id=…&pid=…` (plus `script-name=universal.js`
   when TXM is present). Opening the URL is **not** success.
4. The manager waits for the process to become debugged and for the JIT
   self-test to pass. Without TXM, the helper attaches and detaches, and the
   plain self-test maps one page with `MAP_JIT`, writes `mov w0, #42; ret`,
   calls it, and frees the page. With TXM present, the helper keeps the
   `universal.js` script attached; the manager calls `JIT26PrepareRegion`
   (`brk #0xf00d`), runs the code in the prepared region, then calls
   `JIT26Detach`. Only a correct return value (42) marks JIT `active`.
   When TXM status is unknown, the manager stops with a message instead of
   risking a crash from an unprepared executable region.
5. If the wait times out or the self-test fails, the state is
   `unavailable`/`failed` with the reason. No fallback method runs silently.

### Engine launch flow

`EngineCoordinator.launch(installation:)` checks, in order: engine components
present, JIT `active`, installation record valid, compatibility verdict not
`blocked`. On the first failure it returns a typed error and logs it. When all
checks pass it calls the engine boundary; in this build the engine boundary
always reports `engineNotLinked`, because the engine binaries are a separate
build (Milestone 4).

### Memory pressure flow

`MemoryMonitor` publishes available memory and available bytes
(`os_proc_available_memory`). `MemoryPlusManager`, when enabled, maps pressure
to a trim level: normal → keep caches, warning → trim to 70 %, critical → trim to
40 % and drop decoded image and icon caches. Trims call registered
`TrimmableCache` implementations and log how many bytes each freed.

## 6. Architectural decisions

- **AD-1: Single process, Wine server as a thread.** Follows Madeira; iOS
  forbids the multi-process Wine model.
- **AD-2: FEX-Emu + Wine ARM64EC + DXMT over Box64 + Wine + DXVK + MoltenVK.**
  Madeira runs this exact stack on stock iOS; DXVK's maintainers say DXVK does
  not run on iOS with MoltenVK. See technology selection.
- **AD-3: Keep pure logic in a cross-platform Swift package.** URL building,
  manifest and PE parsing, ZIP extraction, compatibility rules, settings, and
  log storage can be compiled and tested on Linux. Platform code stays thin.
- **AD-4: JIT readiness is proven by execution, not by flags.** A `MAP_JIT`
  mapping alone does not prove that generated code can run. The self-test does.
- **AD-5: The installation manager uses only official Roblox endpoints.**
  Version listing comes from the public deployment log, packages from the
  manifest at `setup.rbxcdn.com`. Old deployments may have missing files; this
  is reported, not hidden.
- **AD-6: The engine is an external, replaceable component.** The app talks to
  a protocol (`EmulationEngine`). Replacing FEX/Wine/DXMT or adding Box64 later
  does not touch the UI or the managers.
- **AD-7: No simulated values.** Monitors read kernel counters. Session FPS
  shows "—" until the engine reports frames.
