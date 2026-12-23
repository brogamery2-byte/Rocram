# Technology selection

## Decision summary

| Concern | Chosen approach | Main alternative not chosen | Why |
|---|---|---|---|
| Execution model | Hybrid: API compatibility layer + dynamic binary translation + native graphics translation, all inside one iOS process | Full system virtualization (QEMU, UTM) | UTM SE runs without JIT and is slow. Roblox Studio needs 3–8 GB RAM; emulating an entire PC inside a ~2–3 GB jetsam limit is not practical. |
| x86-64 → ARM64 | **FEX-Emu** (as used by Madeira) | Box64 | FEX-Emu is proven on stock iOS inside Madeira with Wine ARM64EC. Box64's iOS evidence is an interpreter-only experiment with a static Linux ELF. |
| Windows APIs | **Wine 11.x built for ARM64EC**, patched for iOS, server as a thread | Box64 + upstream Wine; ReactOS; custom Win32 layer | Wine ARM64EC keeps Wine native; only the app's own x64 code is translated. Upstream Wine does not support iOS process facilities. |
| Direct3D 9/10/11 | **DXMT** (D3D → Metal) | DXVK + MoltenVK | DXVK needs Vulkan features that MoltenVK does not expose on iOS; a DXVK maintainer states it cannot run on iOS with MoltenVK. |
| Direct3D 12 | A Metal-based D3D12 runtime (Madeira's) | none verified | Needed only if a target app uses D3D12. Roblox uses D3D11. |
| Graphics backend | **Metal** directly | OpenGL ES / Vulkan | Native on A15 (Apple GPU family 8), shared memory, current Apple API. |
| JIT | **StikDebug** URL scheme and/or **StikJIT.framework** in a helper extension, with a real `MAP_JIT` self-test | TrollStore JIT launch; AltJIT | TrollStore only supports iOS ≤ 17.0. StikDebug/StikJIT support iOS 17.4+ and iOS 26 with the TXM breakpoint protocol. |
| App language | Swift 6 + SwiftUI (iOS 17.4 deployment for the shell; engine requires iOS 26) | Objective-C/UIKit | SwiftUI is the current Apple default; RocramCore stays testable off-device. |
| Distribution | Sideload only (SideStore, AltStore, Sideloadly) | App Store | Debugger-attached JIT and downloaded Windows binaries conflict with guidelines 2.5.2 and 4.7. |
| Engine license boundary | Engine is a separate build; app code is MIT | Linking GPL engine into an MIT app | GPL-3.0 requires the combined distributed work to be GPL-3.0-or-later. |

## Alternatives evaluated

### Full system virtualization (QEMU / UTM)

UTM SE emulates a full PC on iOS without JIT (it uses QEMU's interpreter /
threaded TCG). It can boot small systems, but it cannot provide the GPU
acceleration Roblox needs, and a Windows 10/11 guest plus Studio does not fit in
an iOS app's memory budget. **Rejected as the main path.** QEMU remains useful
for tests that do not need graphics.

### Dynamic binary translation only (Box64) + Wine

Box64 (MIT) translates Linux x86-64 user programs to ARM64 and wraps native
libraries. It requires JIT for DynaRec. The only public iOS experiment found
(WiSHbox / GameHubIOS) runs a static Linux ELF in interpreter mode; there is no
evidence of Windows programs, Roblox, or Studio. **Rejected for v1; kept as a
possible second CPU backend behind the engine boundary.**

### FEX-Emu + Wine ARM64EC + DXMT (Madeira's stack)

Madeira (GPL-3.0-or-later with a converter exception) runs unmodified Windows
x64 games on non-jailbroken iOS 26 using FEX-Emu, Wine 11.4 built for ARM64EC,
and DXMT, all in one process; its D3D12 path is its own Metal runtime. Two
games are publicly listed as playable, and the project explicitly says
compatibility and performance vary. This is the only public evidence of this
class of software running on iOS. **Chosen.**

Risk: Madeira is a research project and changes quickly. Its forks, not
upstream, contain the iOS work. Pin a known commit when integration starts.

### Graphics translation

- **DXVK** translates D3D to Vulkan. It requires Vulkan features MoltenVK does
  not offer on iOS (DXVK issue #4886); no first-party mobile driver support.
- **MoltenVK** (Apache-2.0) translates Vulkan to Metal and supports iOS. It is
  not a D3D layer.
- **DXMT** (MIT upstream, Madeira's changes GPL) translates D3D 9/10/11 straight
  to Metal. **Chosen** for D3D11, which is the renderer Roblox documents.

## Roblox feasibility notes

- **Roblox Player, Windows x64**: 64-bit Windows 10/11, DirectX 10+ feature
  level; WineHQ entry rated "Garbage" because of anti-cheat. Roblox announced
  restrictions on third-party emulator access in 2025 and keeps emulator access
  for experiences a user may edit. Roblox's Terms of Use (§9.2) forbid
  modifying or circumventing the service. **Not a supported target.** The
  installation manager can still download and inspect the official package, and
  the compatibility report explains the blockers.
- **Roblox Studio, Windows x64**: Qt/C++ desktop application with a Direct3D
  renderer; Windows 10 minimum, macOS 10.14 minimum, 3 GB RAM minimum, 8 GB
  recommended. There is no iPhone or Android Studio. **Experimentally possible
  at best**; not verified.
- **Apple Silicon macOS builds** of Player and Studio exist (native arm64,
  `setup.rbxcdn.com/mac/arm64/...`). They are Mach-O apps that need macOS
  frameworks and cannot run on iOS. Documented for completeness only.
- **Roblox for iOS**: native App Store app, the supported path for playing on
  iPhone. It is not Roblox Studio.

## Licensing

| Component | License | Reuse plan |
|---|---|---|
| Rocram app and RocramCore (this repo) | MIT | Own code |
| Madeira | GPL-3.0-or-later + converter exception | Build as external engine. Distribution that combines it with Rocram must be GPL-3.0-or-later. |
| FEX-Emu | MIT upstream; Madeira fork changes GPL-3.0-or-later | Via Madeira fork |
| Wine | LGPL-2.1-or-later | Via Madeira fork |
| DXMT | MIT upstream; Madeira fork changes GPL-3.0-or-later | Via Madeira fork |
| StikJIT.framework | MPL-2.0 | Bundled in helper extension if built-in JIT is enabled |
| StikDebug | AGPL-3.0 | Separate app; Rocram only opens its URL scheme |
| Box64 | MIT | Possible future CPU backend |
| MoltenVK | Apache-2.0 | Not used |
| DXVK | Zlib | Not used |
| Roblox packages | Roblox Terms of Use | Downloaded at the user's request from official servers; not redistributed |

Because the engine and the shell have different licenses, the repository keeps
them as separate builds. The engine is never committed here.
