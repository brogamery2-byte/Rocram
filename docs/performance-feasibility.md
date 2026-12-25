# Performance feasibility assessment

## Target

30–40 FPS on an iPhone 13 Pro Max, where achievable. No number in this document
is a measurement. None was taken on a device. They are engineering estimates
that must be checked in Milestone 8.

## What costs time

| Cost | Where it comes from | Mitigation |
|---|---|---|
| x86-64 → ARM64 translation | FEX-Emu translates x64 code once and caches ARM64 blocks; Luau bytecode and physics run translated | JIT required; block cache in Memory+ owned memory; prefer ARM64EC Wine so only app code is translated |
| Windows API calls | Wine translates Win32/D3D calls | ARM64EC keeps Wine native; avoids translating Wine itself |
| D3D11 → Metal | DXMT translates state and shaders | Shader cache on disk; separate caches for pipeline states |
| GPU | Roblox draws through D3D11 on an A15 GPU (family 8) | Resolution scale, shadows, MSAA, texture quality settings; render at reduced internal resolution and upscale |
| Memory | Jetsam limit, compressed memory | Caches with cost, pressure-driven trimming, texture budget |
| Heat | Sustained load throttles the A15 | Thermal-state policy reduces resolution and FPS cap at `serious`/`critical` |
| iOS overhead | Debugger attach for JIT is not a per-frame cost | none needed |

## Frame budget

At 30 FPS a frame is 33.3 ms; at 40 FPS, 25 ms. On the A15's two performance
cores, a translate-once/cached FEX workload leaves most of the frame for the
engine and GPU. The real risk is not average CPU speed but (a) translated
physics and Luau-heavy experiences, and (b) GPU-bound rendering at high
resolution. The 60 Hz display with a 30 or 40 FPS cap gives an even 2-frame or
1.5-frame cadence, so a 30 FPS cap is the safer default for frame pacing on a
60 Hz panel.

## Performance profiles

Profiles are stored settings. The engine applies them; Rocram shows the values
that will be applied and never claims the effect until a session runs.

| Setting | Performance | Balanced (default) | Quality |
|---|---|---|---|
| FPS cap | 30 | 40 | 60 |
| Internal resolution scale | 0.6× | 0.8× | 1.0× |
| MSAA | off | 2× (engine support permitting) | 4× |
| Shadow quality | low | medium | high |
| Texture budget (Memory+) | 256 MB | 512 MB | 768 MB |
| Shader cache | on | on | on |
| Thermal policy | step down early | step down at `serious` | step down at `critical` |

## Monitoring (real measurements only)

- **Session FPS / frame time:** from the engine's present callback. Shows "—"
  when no session runs. The Performance screen never invents a value.
- **Display refresh:** `CADisplayLink` timestamp deltas, labelled as the app's
  display link, not as game FPS.
- **CPU:** per-thread `thread_info(THREAD_BASIC_INFO)` for this process, summed
  user + system time over wall time, normalised by core count. This is the
  app's own CPU use, not system-wide CPU.
- **Memory:** `task_vm_info` (`phys_footprint`, `compressed`),
  `os_proc_available_memory()` (may change at any time), and `ProcessInfo`
  physical memory.
- **Thermal:** `ProcessInfo.thermalState` (nominal, fair, serious, critical).

## What cannot be promised

- 30–40 FPS for Roblox. Roblox Player is blocked by anti-cheat and policy.
  Studio is unverified. Estimates for Studio are additionally constrained by
  memory (3 GB minimum against an observed 2–3 GB per-process limit).
- Sustained FPS without throttling. The A15 throttles under long GPU+CPU load.
- Any number for a future engine build. Measure first, then publish.

## Measurement plan (Milestone 8)

1. Build a session harness that plays a fixed Roblox Studio test place (if
   Studio runs) or a reference D3D11 workload for 10 minutes.
2. Record frame times from the engine present callback, CPU, footprint,
   available memory, and thermal state at 1 Hz.
3. Compare profiles at 0.6× / 0.8× / 1.0× resolution and 30 / 40 / 60 caps.
4. Report p50, p95 frame time, 1% low FPS, thermal state timeline, and peak
   footprint. Publish only measured results.
