# Installation and updates

Use Tern 0.9.36 or later. The installable unit is **`plugin/`**, which contains `plugin.toml`, Luau modules, styles, the built-in pack, and optional Python tools. The repository root is a development checkout, not the plugin entry point.

## Install from GitHub

```sh
tern plugin install github.com/juanangelaalma/tern-pets/plugin
```

The final `/plugin` selects the repository subdirectory containing `plugin.toml`; do not omit it. This follows Tern's documented `github.com/OWNER/REPO/PATH` install form. Use `tern.exe` when targeting Windows Tern from WSL. Installing from GitHub requires network access and trusts the code fetched from that repository; use a reviewed checkout when you need to control the exact source revision.

## Install from a checkout or unpacked source archive

Download the source from the [Tern Pets repository](https://github.com/juanangelaalma/tern-pets) at the release or commit you intend to trust, then run from its root:

```sh
tern plugin install ./plugin
```

In Windows PowerShell:

```powershell
tern plugin install .\plugin
```

From WSL, target the Windows Tern installation with a Windows path:

```sh
tern.exe plugin install "$(wslpath -w "$PWD/plugin")"
```

A prepared plugin archive must be extracted before installation; pass the directory containing `plugin.toml`. Tern copies the plugin directory, including files other than `.git`. Do not put credentials, personal packs, build caches, or development output inside it. Files outside that directory are not installed automatically.

The repository-root command `tern plugin install github.com/juanangelaalma/tern-pets` does not select the plugin entry point; use the `/plugin` form above. See Tern's [plugin CLI reference](https://docs.stencil.so/tern/reference/cli.html) for commands supported by your version.

Open a terminal tab, choose **Open pet settings** in Tern's command palette, select Mochi, and choose **Show pet**. No Python, native executable, network connection, or account is needed for Docked or floating Tern mode.

## Optional pack tools and generation

Install the Python requirements on the machine running the Tern host:

```sh
python3 -m pip install -r plugin/tools/requirements.txt
```

On Windows use `python`. Tern's host must resolve that interpreter and Pillow; an activated terminal environment does not necessarily change a daemon that is already running. Follow your Python installation's virtual-environment guidance if pip rejects changes to the system environment.

Import and export paths are absolute paths on the host, including in remote sessions. Existing imported pets play without Python. Generation additionally needs `OPENAI_API_KEY` in the host/daemon environment and can make up to ten paid image requests. See the [README](../README.md#generate-or-share-pets) for privacy and pack details.

## Optional Windows native runtime

Native display is a **local Windows, current-version implementation**, not a portable SDK guarantee. The existing Tern 0.9.36 runner relies on persistent process APIs absent from the public SDK documentation. Use it only when the plugin host and desktop are the same Windows machine. Docked and floating Tern modes do not need that executable; see [platform support](platform-support.md).

Settings provide **Install native runtime…** and **Use manual runtime…** as explicit runtime preparation actions. A managed download requires pinned release metadata and checksum verification; if no published artifact is configured, it is unavailable rather than falling back to an arbitrary URL. Confirm the displayed version, source, and trust implications before choosing **Download verified runtime**.

For a manual source build, follow [Windows native companion](windows-companion.md). Copy the resulting executable from `plugin/assets/tern-pets-overlay.exe` to `runtime/manual/tern-pets-overlay.exe` under the window-local plugin data directory, then choose **Use manual runtime…** and **Trust manual runtime** only if you trust that executable. A bundled executable is not automatically selected or executed. No signing guarantee is provided; read [SECURITY.md](../SECURITY.md#native-executable-distribution).

Runtime preparation does not auto-run the executable. Manual trust computes and records its SHA-256 using Windows PowerShell, but does not verify publisher identity. Managed files are stored under `runtime/0.1.0/<sha256>/tern-pets-overlay.exe` after on-disk digest verification. The host re-hashes the selected file before each native launch and refuses a mismatch. Select a native display mode to request execution, subject to the local-host and current-version limitations above.

## Update, development, and removal

Close any manually started native companion before replacing its executable. Install an updated plugin from the same directory layout:

```sh
tern plugin install ./plugin --force
```

For development, use `tern plugin link ./plugin` instead. A link uses the source tree directly; do not link an untrusted checkout. Reload as supported by your installed Tern CLI after changes.

Remove the plugin with the documented CLI command:

```sh
tern plugin remove tern-pets
```

Tern preserves plugin data on removal. Do not delete it unless you intend to remove the saved settings and custom pet library. There is no automatic plugin update command: install the intended source again with `--force`. Runtime upgrades are separate; the current code pins the companion to `0.1.0` and does not update it automatically.

Mutable files belong under the context's `tern.plugin.data`, not the installed code directory. Updating code is not an instruction to delete that data. Export important custom pets before a reset or removal. For errors, see [troubleshooting](troubleshooting.md).
