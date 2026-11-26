# Tern Pets

A native [Tern](https://www.tern.dev/) plugin that brings an animated companion into your terminal. Pets can react to shell activity, live in a Tern pane or float above it, and be customized or shared as portable packs.

![Tern Pets gallery showing Byte and Mochi](assets/screenshots/pet-gallery.png)

![Tern Pets customization settings for Byte](assets/screenshots/pet-customization.png)

## Features

- **A companion in your terminal:** Start with Mochi, the built-in pet. No account, API key, Python, or network connection is needed for normal use.
- **Shell-aware reactions:** The pet responds to shell activity using pane IDs and exit statuses—not command text or keystrokes.
- **Flexible placement:** Dock the pet in a split or float it above the current Tern tab. Floating mode reserves no split space.
- **A customizable library:** Select, rename, resize, and manage Mochi and imported pets. Adjust motion, activity reactions, and placement.
- **Portable pet packs:** Import and export pets, including Codex-format animation packs. Imported pets work offline.
- **Optional pet creation:** Generate a pet from a description with the optional OpenAI image provider.

## Quick start

You need **Tern 0.9.36 or later**. Install the plugin from a terminal:

```sh
tern plugin install github.com/juanangelaalma/tern-pets/plugin
```

Then open Tern’s command palette and choose **Open pet settings**. Select a pet under **My pets**, then choose **Show pet**. Use **Customize** to change its name, size, motion, reactions, and placement.

To install from a local checkout instead:

```sh
tern plugin install ./plugin
```

For development, use `tern plugin link ./plugin`. From WSL when targeting Windows Tern, use `tern.exe` and a Windows path:

```sh
tern.exe plugin install "$(wslpath -w "$PWD/plugin")"
```

See the [installation guide](docs/installation.md) for updates, removal, and optional runtimes.

## Floating companion

Choose **Float pet companion** in Tern’s command palette to place the pet above the current tab. Drag it to another corner or pane. Choose **Dock pet companion** to return it to a split; **Hide pet companion** and **Show pet companion** control visibility without changing the selected pet.

Floating uses Tern’s PiP surface and snaps to a corner, stashes, or docks when you release a drag. Free placement is not supported. The floating companion and its drag target resize with the **Size** setting, subject to the available pane space.

## Import, export, and create pets

Import or export from **Pet actions** below the preview. Pack paths are absolute paths on the Tern host, including in remote sessions. Export does not overwrite an existing file. Imported pets play without Python.

Both pack formats are self-contained UTF-8 JSON with embedded images; they are not archives or executable plugins:

- **Legacy packs:** Up to 8 MiB. Include a PNG still per state and optional GIF motion. Idle is required.
- **Codex packs:** Up to 15 MiB. Include a PNG still and lossless animated WebP for each of nine animation rows, preserving the original timing. The standard atlas is `1536×1872`, arranged as eight columns by nine rows of `192×208` cells. The extended 11-row atlas is also accepted.

For optional import/export and generation tools, install dependencies on the machine running the Tern host:

```sh
python3 -m pip install -r plugin/tools/requirements.txt
```

Use `python` on Windows. Tern must be able to find that interpreter and Pillow. To generate a pet, set `OPENAI_API_KEY` in the environment that starts the Tern host or daemon, then restart the daemon if it was already running. Generation sends your description and style, then the generated reference image and animation layout guidance to OpenAI. It can take several minutes and make up to ten image requests, which may incur charges. Terminal commands, output, local files, and unrelated environment variables are not sent.

To preview animation rows, use **Previous** and **Next** or the arrow keys; press **A** to pause or play. See [Mochi artwork and visual QA](#mochi-artwork-and-visual-qa) for atlas review and regeneration.

## Optional Windows companion

On a local Windows host, you can optionally build **Tern Overlay** or **Desktop Companion** for desktop placement and per-pixel click-through. This current-version implementation relies on persistent process APIs observed in Tern 0.9.36 but absent from the public SDK documentation. It is not a portable bridge for WSL or remote hosts. Docked and floating Tern modes do not need the executable.

Native executables are unsigned unless a release explicitly states otherwise. Review [native executable trust and limitations](SECURITY.md#native-executable-distribution) and the [Windows companion guide](docs/windows-companion.md) before installing one. See [platform support](docs/platform-support.md) for environment-specific details.

## Mochi artwork and visual QA

Mochi is original, full-color, vector-rigged artwork. The [Codex package](assets/mochi) and [character reference](assets/mochi/character.svg) are included. The bundled Tern pack is prebuilt; artwork authoring tools are not runtime dependencies.

Validate a Codex pet and create a contact sheet, playable WebP loops, and timing report:

```sh
python3 pet_qa.py /path/to/pet.json --output-dir /path/to/pet-review
```

Review the contact sheet for identity, clipping, transparency, and direction, and play the loops to check for size or baseline jumps. Structural validation alone does not establish visual quality.

To regenerate the bundled Tern pack from the artwork source:

```sh
npm install --prefix assets/mochi
npm run --prefix assets/mochi render
python3 plugin/tools/pack.py import assets/mochi/pet.json > plugin/assets/mochi.ternpet
```

## Development

The installable plugin is `plugin/`. Link it into Tern while developing:

```sh
tern plugin link ./plugin
```

Run the format regression tests:

```sh
python3 -m unittest discover -s tests
```

For changes to the Rust companion, see the [Windows companion guide](docs/windows-companion.md) and [contribution guidelines](CONTRIBUTING.md). The [runtime architecture](docs/runtime-architecture.md) describes host/window ownership, data paths, shell reactions, and native runtime limitations.

## Contributing and support

Issues and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a change, and use [SECURITY.md](SECURITY.md) for vulnerability reports. For troubleshooting, include the Tern and plugin versions, operating system, and whether the host is local, WSL, or remote. Remove API keys, private terminal output, and personal pet files from reports.

Useful project guides:

- [Installation and updates](docs/installation.md)
- [Platform support](docs/platform-support.md)
- [Troubleshooting](docs/troubleshooting.md)
- [Windows native companion](docs/windows-companion.md)
- [Runtime architecture](docs/runtime-architecture.md)
- [Changelog](CHANGELOG.md)

## License and distribution

The repository includes a [LICENSE](LICENSE) file containing MIT text. The owner’s intended licensing terms and rights to redistribute the included artwork and dependencies have not been confirmed. Do not treat the file as confirmation that those rights have been cleared; public distribution remains subject to owner confirmation.
