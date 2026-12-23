# Development roadmap

Status of each milestone in this repository. "Done here" means code exists in
this repository and, for RocramCore, is covered by tests that ran. It does not
mean the feature was verified on an iPhone.

## Milestone 1 — Repository analysis and research — done

- Repository was empty (README + MIT license).
- Research deliverables in `docs/`: architecture, technology selection,
  compatibility matrix, performance feasibility, memory strategy, iOS
  limitations, research notes, this roadmap.

## Milestone 2 — Core foundation — done here

- XcodeGen project (`project.yml`), app shell, six-section navigation
  (Home, Library, Performance, Memory+, Developer, Settings).
- `RocramCore`: settings model and store, log store, Roblox API client,
  manifest parser, ZIP reader (pure Swift inflate), PE reader, compatibility
  analyzer, frame statistics, memory level logic.
- `AppModel` wiring managers into the UI. Design system (dark-first).

## Milestone 3 — JIT integration — implemented here (device verification pending)

- JIT Manager with real checks: `get-task-allow` entitlement, debugger flag
  (`P_TRACED`), MAP_JIT self-test, StikDebug URL builder and opener, wait loop,
  TXM status through the helper, setup instructions, failure reasons in the
  console.
- Built-in StikJIT (default method): `RocramJITHelper` app extension links
  `StikJIT.framework` (fetched by `scripts/fetch-stikjit.sh`, pinned 2.0.1); the
  app starts it with a private `NSExtension` call and sends JSON requests
  (probe, prepare, enable, reset DDI). Pairing file import lives in
  `Documents/StikJIT/pairingFile.plist` and is never logged.
- iOS 26 TXM/SPTM: the plain self-test runs only when TXM is known absent. With
  TXM present, Rocram waits for the attach, prepares a region through the
  `brk #0xf00d` protocol (`JIT26Protocol.c`), runs `mov w0, #42; ret`, and calls
  the detach breakpoint. TXM unknown stops with a message instead of guessing.
- CI (`.github/workflows/build.yml`) builds the app and helper unsigned on
  macOS 26 and runs the RocramCore tests.
- Not verified on a device yet: no iPhone was available. Helper attach, DDI
  mount, and the TXM region test have not run on real hardware.

## Milestone 4 — Emulation engine — in progress (boundary only)

Implemented here: engine protocol, component inventory check, launch
preconditions, engine settings model, engine screen states.

Not implemented here: the engine itself. It is the Madeira-style stack (FEX-Emu
fork, Wine ARM64EC fork with server-as-thread, DXMT, D3D12 runtime), built
separately and linked in. Required pieces for the next step:

        1. Build FEX, Wine, DXMT from pinned Madeira commits for iOS (macOS + Xcode
   toolchain; toolchain inputs are not in Madeira's repo).
2. Implement the JIT allocator with the iOS 26 breakpoint protocol. The app
   already carries the protocol calls (`JIT26Protocol.c`) for its self-test;
   the engine allocator needs the same calls for its code regions.
3. Expose a small C/Objective-C bridge: start(executablePath, args, env),
   present callback (for FPS), input events, shutdown.
4. Link into `Rocram` and implement `EngineBoundary` against the protocol.
5. Confirm licensing (GPL-3.0+ for combined distribution).

## Milestone 5 — Roblox installation — done here (inspection verified; Studio launch pending)

- Version browser: current version per binary type, deployment history,
  download of the manifest for a chosen deployment.
- Download with progress, cancellation, ZIP extraction, install records,
  update check, removal, storage accounting.
- Package inspection: PE architecture, subsystem, imported DLLs; compatibility
  findings (D3D11 imports, anti-cheat indicators, x64 vs arm64).
- Expected results from the analyzer: Windows Player → blocked (anti-cheat /
  policy); Windows Studio → needs investigation (x64, D3D11, memory);
  macOS packages → unsupported (Mach-O, not PE).
- Open: actual launch of Player (blocked) and Studio (experiment).

## Milestone 6 — Performance and Memory+ — done here (device measurements pending)

- Monitors: per-thread CPU, `task_vm_info` footprint, available memory, thermal
  state, display refresh.
- Performance profiles stored and exposed to the engine settings.
- Memory+ levels, pressure source, cache coordinator, trim actions, logs.
- No FPS numbers are shown without an engine session.
- Open: measure on the iPhone 13 Pro Max; add engine frame callback.

## Milestone 7 — Roblox Studio — investigation done, implementation pending

- Feasibility documented. Studio is x64 Windows (Qt/C++ + D3D11), needs 3 GB
  RAM minimum; macOS build is arm64 Mach-O and cannot run.
- Next: attempt a Studio launch on the engine when Milestone 4 is complete;
  record which dependency fails first (if any) in the Developer Console.
- Studio input needs: precise pointer, scroll, keyboard shortcuts, window
  focus. Rocram's controls screen has options; mapping is applied by the engine
  bridge when available.

## Milestone 8 — Testing and optimization — not started

- Requires a Mac with Xcode, an iPhone 13 Pro Max, sideloading, StikDebug
  setup, and the engine build. Nothing in this session was run on a device.
- Plan in [performance-feasibility.md](performance-feasibility.md#measurement-plan-milestone-8).
