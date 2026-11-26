# Troubleshooting

First record Tern version, plugin version, OS, and whether the session host is local, WSL, or remote. Do not include credentials or private terminal output in a report.

## Plugin does not install or settings are missing

Install the directory containing `plugin.toml`: `tern plugin install ./plugin`, not the repository root. Extract an archive before installing it. Use Tern 0.9.36 or later and consult its CLI help if a flag is rejected. From WSL use Windows `tern.exe` and a translated Windows path; a Linux path is not a Windows installation path. Open **Open pet settings** from a terminal tab after installation.

## Pet is hidden, too small, or not where expected

Select Mochi or a custom pet in **My pets**, then **Show pet**. **None** clears the active pet; **Hide pet** does not. Try **Dock pet companion** to return from PiP, or **Float pet companion** to float it. A small pane can constrain the apparent size. Floating placement snaps to corners; it is not free desktop placement, and its rectangular drag target is not sprite-shaped.

Settings opens in its own tab and targets the terminal tab it was opened from. Closing settings does not close the pet. If the original pane/tab no longer exists, reopen settings from the intended terminal tab.

## Shell reactions are missing or end early

Tern shell integration must report command start/exit events. A command already running when the plugin loads may not be observed. Work animation intentionally returns to idle after five seconds even if an interactive command is still running. Exit can still trigger a later reaction. Activity is shared across shell panes on the host, so another pane may be the source. The plugin does not inspect command text.

## Import, export, or generation fails

- Install Pillow using the Python interpreter visible to the Tern host, not just the shell where you opened settings. On Windows that interpreter is `python`; elsewhere it is `python3`.
- Use an absolute path on the session host. A local desktop path does not refer to a remote host's filesystem. iOS cannot start the helper.
- For a Codex import, keep `pet.json` and its atlas together. `spritesheetPath` must be `spritesheet.webp` or `spritesheet.png`, not a full path.
- Export to a new `.ternpet` path; export deliberately refuses to overwrite files.
- Respect format and image limits in the [README](../README.md#pack-format). The library holds at most 40 custom pets. Invalid geometry or images must be corrected at the source, not bypassed.
- For generation, set `OPENAI_API_KEY` in the host/daemon environment before starting it. A new shell environment does not update an existing daemon. Check the visible error before retrying; another generation request may incur new charges.

## Windows runtime is unavailable or native mode does not start

The existing native runner depends on persistent process APIs observed in Tern 0.9.36 but absent from public SDK documentation. It requires the plugin host and desktop to be the same Windows machine. Installing an executable cannot fix a missing process API or bridge a remote host to the local desktop. Use Docked or floating mode when those requirements are not met. See [platform support](platform-support.md).

Managed installation is unavailable when a pinned release URL/digest is not configured. This is a trust boundary, not a reason to use an arbitrary download. Manual selection requires an explicitly trusted executable in the window-local `runtime/manual` directory under plugin data. Do not confuse a remote host's data with the desktop's data. An executable staged under `plugin/assets` is not an automatic fallback: copy it to the manual runtime path and explicitly trust it in settings.

If Windows flags a native executable, do not disable security tools to get past the warning. Review its source/provenance and [native distribution guidance](../SECURITY.md#native-executable-distribution). Installing or trusting the runtime does not resolve missing process APIs or provide a supported remote desktop bridge.

## Reset or report

Try selecting Mochi and returning to Docked mode before resetting anything. Export important custom pets before deleting plugin data; reinstalling code and deleting a library are different actions. Report the visible error, exact reproduction steps, and versions through [CONTRIBUTING.md](../CONTRIBUTING.md). Security-sensitive reports follow [SECURITY.md](../SECURITY.md).
