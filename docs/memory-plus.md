# Memory+ strategy

## What Memory+ is

Memory+ is an optional set of memory-management behaviors inside the app. It
keeps Rocram's footprint lower and reacts before iOS terminates the app for
memory pressure (jetsam). It is a manager, not a RAM upgrade.

## What Memory+ is not

- It does **not** add physical RAM.
- It does **not** raise the jetsam limit or bypass it.
- It does **not** create swap. iOS manages compression and paging itself; an
  app cannot configure a swap file.
- It does **not** claim that the `increased-memory-limit` entitlement is active
  unless the running app actually has it (checked at runtime via the available
  memory API and logged).

## Real capabilities on iOS

| Capability | API | Use in Rocram |
|---|---|---|
| Available memory before the limit | `os_proc_available_memory()` | Primary signal. Changes during the lifecycle; read every second. |
| Footprint and compressed size | `task_vm_info` (`phys_footprint`, `compressed`) | Display and logs. Footprint is what jetsam charges. |
| Memory pressure | `DispatchSource.makeMemoryPressureSource` | Triggers trimming before a jetsam warning. |
| Memory warning | `UIApplication.didReceiveMemoryWarningNotification` | Second trigger for aggressive trim. |
| Physical RAM | `ProcessInfo.physicalMemory` | Shown for context only, never used as a budget. |
| Purgeable / cache memory | `NSCache` with cost limits; dropping references | Texture, image, and metadata caches. |

## Adaptive levels

`MemoryMonitor` publishes a `MemoryLevel` each second:

| Level | Trigger | Memory+ action |
|---|---|---|
| `normal` | available > 25 % of physical RAM | Keep caches at profile budget |
| `warning` | available ≤ 25 % or system pressure warning | Trim every cache to 70 % of its budget |
| `critical` | available ≤ 10 % or system pressure critical, or memory warning | Trim to 40 %, drop all decoded image/icon caches, trim log buffer to the last 500 entries |
| `emergency` | available ≤ 5 % | Trim to 10 %, drop all non-essential caches, pause background maintenance, ask the engine to release unused texture memory |

Trimming is implemented by `CacheCoordinator`, which holds a list of
`TrimmableCache` objects. Each trim returns the number of bytes freed. The
coordinator logs the level, target, and freed bytes per cache. The Developer
Console shows this as memory diagnostics.

## Resources that count toward the budget

1. Engine texture and asset cache (only when the engine is linked; Rocram
   registers a bridge).
2. Application icon cache and preview images in the Library.
3. Log buffer (`LogStore`, bounded).
4. Download metadata and manifest cache.
5. Translation/shader caches on disk (not in RAM; cleared by Storage Management,
   not by pressure).

## Why not virtual memory tricks

- `mmap`/`vm_allocate` can reserve address space, but pages become resident when
  touched and count against the footprint. Reservation is not memory.
- The `extended-virtual-addressing` entitlement only enlarges address space.
- The `increased-memory-limit` entitlement may raise the app limit on supported
  devices when the provisioning profile grants it. It is not guaranteed and
  does not apply to all apps. Rocram requests it in its optional entitlements
  file when the signing profile supports it and otherwise reports the real
  limit from `os_proc_available_memory()`.
- Memory compression and paging are system-managed. Applications cannot tune
  them.

## Measurement

Memory+ shows: footprint, compressed bytes, available memory, level, and the
last trims with freed bytes. Before/after comparisons must come from a running
build; none have been taken yet.
