# Runtime architecture

## Installed code and mutable data

`plugin/plugin.toml` identifies the installable plugin. Tern installs the contents of `plugin/`, not the rest of the repository. Treat `tern.plugin.dir` as read-only packaged code and assets. The bundled Mochi pack lives there; imported pets and other mutable state belong under `tern.plugin.data`.

Host and window contexts must not assume their filesystems or plugin data directories are the same. A remote host's pet library is not automatically a local Windows directory. Native runtime preparation uses window-local plugin data: managed files use `runtime/<pinned-version>/<sha256>/tern-pets-overlay.exe` (currently configured for runtime version `0.1.0`), while an explicitly trusted manual executable uses `runtime/manual/tern-pets-overlay.exe`. Installation is separate from launch and never an implicit consequence of opening settings.

## Host half

`host.luau` owns persistent settings, the pet library, surface blocks, and shell-reaction state. It consumes pane IDs and exit statuses from shell integration, not command text or keystrokes. Reactions aggregate across shell panes on the same host. A start shows work for up to five seconds, then returns to idle; the eventual exit can still trigger a reaction. Commands already running at plugin load may not be observed.

`jobs.luau` invokes optional Python tools through the host process API. Import, export, generation, and their entered paths therefore belong to that host. The Pillow adapter converts validated atlases into lossless row animations. Adopted pets play directly through Tern's image renderer without Python or a per-frame Luau timer.

## Window half

`window.luau` handles native Tern UI placement and window-local effects. Docked and floating companions use Tern surfaces/PiP; they are not transparent OS desktop windows. Runtime trust and preparation actions execute here. The existing native process runner still lives on the host, so preparation alone does not bridge remote host and desktop filesystems or make remote native launch supported.

The installed SDK types and official documentation are authoritative. The public shared APIs document `runtime.os`, `fetch`, filesystem operations, and bounded `process.run`; they do not document `runtime.arch`, `tern.sha256`, filesystem rename, `process.spawn`, or streaming child handles. Code must not assume those APIs exist. In particular, downloading a verified executable does not create a supported persistent process channel.

The installer uses bounded Windows PowerShell execution to compute the on-disk SHA-256. Managed downloads are fetched, checked against a committed expected digest, then selected in saved state. Manual trust records the file's computed identity; it does not verify its publisher. Neither action auto-runs the executable: each native launch re-hashes the selected file and compares it with the approved identity before passing it to the existing runner.

## Optional Rust renderer and SDK blocker

`overlay/` contains the Windows native renderer. It consumes newline-delimited JSON on inherited stdin/stdout, decodes sprites locally, and implements transparent desktop windows and hit testing. The protocol is defined in [`overlay/src/protocol.rs`](../overlay/src/protocol.rs). It has no public listening socket; closing its controlling stdin ends it.

The existing current-version runner uses a persistent child and window-identification bridge. The [Windows guide](windows-companion.md) records working Tern 0.9.36 runs and measurements. This implementation is preserved, but is not a supported public SDK contract: with only documented `process.run`, the plugin cannot maintain the renderer's bidirectional streaming lifecycle. A portable, SDK-supported native launch path remains blocked. Use the existing runner only for a local Windows host and desktop on a compatible Tern build; otherwise use Docked/floating UI.

A future supported bridge must preserve local desktop ownership, explicit executable trust, shutdown/reload cleanup, and separation from remote host paths. Source builds and standalone smoke tests do not demonstrate end-to-end plugin launch on the documented SDK.

## External services and trust

Only optional generation calls OpenAI. It sends the requested description/style and generated reference/layout inputs; it does not send terminal content. Runtime and artwork generation dependencies are separate. See [SECURITY.md](../SECURITY.md) for executable trust, pack parsing, and privacy boundaries.
