# Platform and runtime support

Use Tern 0.9.36 or later. API availability depends on the installed Tern SDK and execution context, not just the OS name.

| Environment | Docked / floating Tern pet | Import, export, generation | Native desktop companion |
| --- | --- | --- | --- |
| Local Windows desktop | Plugin display path; see README for recorded versions | Optional host Python and Pillow; generation also needs a key | Existing Tern 0.9.36 runner when host and desktop are the same machine; depends on undocumented persistent process APIs |
| macOS / Linux desktop | Uses Tern's native UI APIs; not a claim of interactive validation | Requires a host with supported process APIs and Python/Pillow | No native renderer distributed for these platforms |
| Windows desktop viewing WSL or a remote host | Tern UI stays in the viewing window | Helpers and pack paths belong to the host, not necessarily Windows | Unsupported: the current host-side runner cannot provide a local desktop bridge |
| iOS / browser client | Depends on the client's Tern UI support; not a claim of tested parity | iOS cannot launch the helper; host capabilities determine remote flows | No native desktop renderer |

The project's recorded tests are in [README verification notes](../README.md#verification-and-platform-notes) and the [Windows companion reference smoke run](windows-companion.md#reference-smoke-run). They describe specific runs, not a compatibility certification or evidence that the current plugin can launch a sidecar.

## Why native display is limited

The host and window halves of a plugin are different execution contexts. Host processes execute where the session is hosted. Runtime installation/trust actions belong in the window context, but the existing native runner executes on the host. It is therefore usable only when host and desktop are the same Windows machine. The documented `tern.process.run` API does not establish the persistent inherited stdin/stdout transport required by the renderer; the current-version runner uses additional APIs observed in Tern 0.9.36.

Preparing or verifying a runtime file is separate from launching it. The existing native runner is retained as current-version behavior, not presented as public-SDK support. A portable local desktop bridge for remote sessions remains blocked on a supported lifecycle and transport. Use Docked or Float when those requirements are not met. The Rust renderer and its protocol can also be exercised explicitly outside automatic plugin launch.

See [runtime architecture](runtime-architecture.md) for ownership and [troubleshooting](troubleshooting.md) for recovery steps.
