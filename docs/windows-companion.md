# Windows native companion

Tern Pets still works as a Tern pane without any executable. The optional Windows sidecar adds two modes to **Open pet settings → Customize → Display mode**:

- **Docked:** the existing Tern pane. Its existing floating PiP placement also remains available.
- **Tern Overlay:** a transparent companion bounded by the associated Tern window. Focus that window while selecting the mode. The pet follows it, hides when it is minimized, and by default hides when it is no longer active. Turning off that last preference keeps the pet just above its Tern window, not above unrelated windows.
- **Desktop Companion:** a transparent companion you can drag between monitors. Disable **Always on top** to let other windows cover it.

Drag the visible sprite to move it, click it to greet, or right-click it for settings and quick actions. Fully transparent pixels pass input through. If you turn on **Click-through**, use **Open pet settings** in Tern's command palette to turn it off again. **Remember position** saves Desktop and Tern Overlay positions separately. **Reset position** returns the current mode to its default corner. No AI provider or Python process is needed to render an installed pet.

**Distribution boundary:** native mode is retained as working current-version behavior on a local Windows Tern 0.9.36 host, not as a public-SDK guarantee. The documented SDK does not provide `process.spawn` or streaming child handles. A supported portable desktop bridge remains blocked; do not use the host-side runner for WSL or remote sessions. Docked and floating Tern modes do not need it. See [platform support](platform-support.md) and [runtime architecture](runtime-architecture.md).

## Build and install

For the existing current-version native runner, use a local Windows Tern 0.9.36 build exposing the required persistent process APIs, Windows 10/11, Rust 1.88 or newer, and the Visual Studio Desktop development with C++ workload including a Windows SDK. From a local checkout in Windows PowerShell:

```powershell
.\scripts\build-windows.ps1
tern plugin install .\plugin
```

The build uses `overlay/Cargo.lock` and builds `x86_64-pc-windows-msvc` in `target/windows-overlay`. It stages the executable and Mochi's original atlas under `plugin/assets`. The build script does not download a prebuilt sidecar. Cargo may fetch locked source dependencies; pass `-Offline` to require a populated local Cargo cache. For development, use `tern plugin link .\plugin` instead.

After building, copy `plugin/assets/tern-pets-overlay.exe` to `runtime/manual/tern-pets-overlay.exe` under the window-local plugin data directory. Choose **Use manual runtime…**, review and confirm **Trust manual runtime**, then select a native display mode. The bundled executable is not automatically selected. On upgrade, close the native companion, rebuild, reinstall with `tern plugin install .\plugin --force` (or reload a linked plugin), replace the manual runtime, and explicitly trust the changed file again. A regular plugin install without first building the sidecar is also supported. If the binary is missing or exits unexpectedly, Tern uses the docked companion when a target pane is available. Select a native display mode again to retry; it does not restart in a loop.

## Integration and limits

The existing implementation uses `tern.process.spawn`, `Child:write`, `Child:close_stdin`, and streaming stdout observed in the installed Tern 0.9.36 surface. These are absent from the public SDK documentation and must not be presented as portable supported APIs. The runtime uses inherited pipes, not sockets, a web server, or a public named pipe. Closing stdin ends the sidecar; an explicit shutdown also exits. A Win32 session mutex prevents duplicate companions for the same plugin data directory. A compatible process is reused while its plugin host still owns its pipes. A new plugin instance starts a fresh process; it cannot attach to the previous VM's private pipes.

The installed SDK exposes `WindowCx:window_key`, but not a native `HWND`. When you select Tern Overlay, the window VM runs a short identification command in the same executable. The command resolves the calling GUI process's top-level window and returns its handle. The companion then tracks that specific window, even if another Tern window becomes foreground. It refuses an ambiguous association. The companion is launched on the plugin host; native desktop modes are intended for local Windows sessions. Remote hosts without a local Windows runtime continue to use Docked mode.

The standalone sidecar accepts newline-delimited JSON over inherited stdin/stdout. Start it with `--builtin-root <assets> --data-root <plugin-data>`, then send `{"type":"hello","version":1}` and wait for `ready`. Commands include `set_pet`, `set_display_mode`, `set_owner`, `set_animation`, `set_preferences`, `set_visible`, `reset_position`, and `shutdown`. The Rust declarations in [`overlay/src/protocol.rs`](../overlay/src/protocol.rs) are the authoritative field schema. `set_pet` accepts `builtin`, a hash-keyed `library` pet, or a standalone `codex` directory. The renderer decodes `pet.json` and its original PNG or WebP atlas directly. Already-imported portable packs retain their existing equivalent assets: lossless animated WebP rows for Codex v2 and the original PNG/GIF assets for legacy v1.

## Validate on Windows

```powershell
cargo test --locked --manifest-path overlay/Cargo.toml
.\scripts\test-windows-overlay.ps1
```

The Windows smoke script exercises the live window, checks native styles and shutdown, samples per-process CPU and working set, and writes a cropped desktop screenshot and JSON evidence under `target/windows-smoke`. CPU is reported relative to one logical core. For visual QA, inspect the screenshot and try moving the companion across a contrasting wallpaper or application, clicking through the empty corners, switching applications, minimizing and maximizing Tern, and removing or changing the scaling of a secondary monitor. Those interactions are not inferred from a successful build.

### Reference smoke run

The x64 Windows GNU release built from WSL and ran on the interactive Windows desktop. The smoke run reached a visible window in **624 ms** and produced a **1,163,776-byte** executable. These are one run's measurements, not minimum requirements or MSVC results.

| Mode | Sample | CPU, one logical core | Working set |
| --- | ---: | ---: | ---: |
| Animated | 2.01 s | 0% reported | 18.1 MiB |
| Static idle | 2.02 s | 0% reported | 18.1 MiB |
| Hidden | 2.01 s | 0% reported | 18.1 MiB |

The short CPU samples recorded no process-time tick; that does not imply zero work. The same desktop also completed a greeting, accepted a drag without changing the foreground window, opened a native popup menu, and exited on stdin closure while that menu was open.

An isolated Tern 0.9.36 session also switched through all three display modes, followed the associated window as it moved, hid and restored the overlay on minimize and restore, and recovered the saved desktop position after restarting the sidecar. Removing the executable returned the pet to the docked pane. Only one physical display was available, so mixed-DPI and monitor removal were not exercised.

## Executable trust and runtime preparation

No Authenticode signing or signed attestation is currently provided. Review the source or verify a release artifact's expected SHA-256 before trusting it; do not disable security tools to bypass an unsigned-binary warning. A checksum alone does not independently prove publisher identity. See [SECURITY.md](../SECURITY.md#native-executable-distribution).

The source build above stages an executable under `plugin/assets` for you to copy to the manual runtime path and explicitly trust. It is not an automatic execution fallback. Native mode requires either that manual trust decision or a managed verified selection. Packaged code is read-only runtime input; do not write mutable data into it.

Settings also offer explicit managed/manual runtime preparation; see [installation](installation.md#optional-windows-native-runtime). Managed installation needs an actual pinned release URL and digest and must remain unavailable without them. A manually trusted executable belongs at `runtime/manual/tern-pets-overlay.exe` under window-local `tern.plugin.data`. These window-local preparation actions do not move the existing host-side process runner or make remote native launch supported.

The reference measurements above are retained historical evidence, not fresh checks of this distribution work or proof of compatibility with future Tern versions.
