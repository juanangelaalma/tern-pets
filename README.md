# Tern Pets

A little life in your terminal. Tern Pets is a native Tern plugin with a local animated companion that reacts to your shell.

## Preview

![Tern Pets gallery showing the selected Byte companion and Mochi in My pets](assets/screenshots/pet-gallery.png)

![Tern Pets customization settings for Byte](assets/screenshots/pet-customization.png)

See [installation and updates](docs/installation.md), [platform support](docs/platform-support.md), and [troubleshooting](docs/troubleshooting.md) for distribution details.

## Install and open Pets

1. Use Tern 0.9.36 or later. Install with `tern plugin install github.com/juanangelaalma/tern-pets/plugin`. From a checkout, use `tern plugin install ./plugin` (`tern.exe` from WSL; pass a Windows path, e.g. `tern.exe plugin install "$(wslpath -w "$PWD/plugin")"`). For development, use `tern plugin link ./plugin` instead of `install`.
2. From a terminal tab, choose **Open pet settings** in Tern’s command palette. Mochi is available immediately; the built-in pet needs no account, Python, or network.
3. Choose a card in **My pets**, then **Show pet**. **Hide pet** closes the companion without changing your selection; **None** clears the active pet.
4. Open **Customize** to rename the selected pet, choose its size, control motion and terminal reactions, or change its placement. Codex pets offer original, half, and quarter speed without changing the imported or exported pack timing.

On a local Windows host, you can optionally build **Tern Overlay** or **Desktop Companion** for free placement and per-pixel click-through. See [Install the native companion](docs/windows-companion.md). This current-version implementation relies on persistent process APIs observed in Tern 0.9.36 but absent from the public SDK documentation; it is not a portable desktop bridge for WSL or remote hosts. The existing Tern pane and floating placement do not need the executable. Native executables are unsigned unless a release explicitly states otherwise; review [native distribution trust](SECURITY.md#native-executable-distribution) before installing one.

## Floating pet mode

Open Tern’s command palette and choose **Float pet companion** to place the animated pet directly above the current tab, with no visible card and no split space reserved. Drag the character to another corner or pane. **Dock pet companion** returns it to a regular split. **Hide pet companion** closes it in this tab; **Show pet companion** reopens it in the last used mode. The last floating corner is saved locally. While the same tab and owner are still available in this window, Tern Pets also reuses the pane you dragged it over.

**Open pet settings** opens a dedicated, scrollable Tern tab, whether the companion is docked, floating, or hidden. Its visibility and placement controls target the terminal tab you opened it from. Closing Settings does not close the companion. Tern’s SDK doesn’t let plugins add a section to the built-in Settings window, so Tern’s regular tab and window chrome remain visible. The gallery shows Mochi and your imported or generated pets, not Codex’s bundled collection.

The **Size** setting updates the floating character and its drag target immediately. On a small pane, Tern can limit the available space, so larger sizes may be scaled down to fit.

### Native limits

The floating pet uses [Tern PiP](https://docs.stencil.so/tern/reference/api-window.html#layout-cx). Its invisible rectangular drag target is not shaped to the sprite; outside it, pointer input passes through to the terminal. A [drag release](https://docs.stencil.so/tern/reference/events.html#float_moved) snaps to a corner, stashes the pet, or docks it. Free placement is not supported.

The effect uses real alpha compositing, not a background color matched to the terminal. On Tern 0.9.36, the plugin stylesheet scopes the chrome overrides to the companion’s native PiP label. Tern does not provide a stable pane-kind selector on the outer wrapper, so a future Tern build may require a stylesheet update. Native [surface overlays](https://docs.stencil.so/tern/elements/chrome.html#overlay) are view-local and cannot replace the PiP across panes.

## Generate or share pets

Install the optional tools on the machine running the Tern host:

```sh
python3 -m pip install -r plugin/tools/requirements.txt
```

On Windows, use `python` instead of `python3`. Tern must be able to find that interpreter and Pillow in its own environment. Packs and generation are not available on iOS, where the SDK cannot start a helper process.

- **Create pet (optional):** Set `OPENAI_API_KEY` in the environment that starts the Tern host/daemon, then restart the daemon if it was already running. Choose a description and style, then select **Generate pet**. OpenAI receives that text and generates one canonical reference, then receives that generated image and a layout guide for each of the nine animation rows. This can take several minutes and incur up to ten image charges. Terminal commands, output, local files, and other environment variables are not sent.
- Open **Pet actions** under the preview to import a pack or export or delete the selected custom pet. Export also works for Mochi. Delete asks for confirmation. **Refresh pets** reloads the local library without restarting Tern.
- **Export:** Enter a new, absolute local path ending in `.ternpet`. Export never overwrites a file.
- **Import:** Enter the absolute local path to a `.ternpet` file or a Codex `pet.json`. Keep the Codex manifest and its `spritesheet.webp` (or `spritesheet.png`) in the same folder. No provider or API key is needed. Adopted pets work offline without Python.
- **Preview animations:** Step through animations with Previous/Next or the arrow keys, and pause or play with **A**.

Paths refer to the Tern host, including for remote sessions. The SDK doesn’t expose a native file picker to the plugin. In Pets, press Tab or Shift+Tab to move between controls, Enter or Space to activate, and Escape to close a disclosure or go back. Pack flows show their own keys. Bind the Pets palette commands from Tern’s keyboard settings.

## Pack format

Both pack versions use self-contained UTF-8 JSON with embedded images, not archives or executable plugins.

- **Version 1 (legacy):** Up to 8 MiB. Contains `schema_version`, `id`, `name`, `author`, `style`, and `images`. Each state has a PNG `still` and optional GIF `motion`. Idle is required; `working`, `happy`, `sad`, `sleeping`, `greeting`, `thinking`, and `excited` are optional. Existing packs and adopted pets still work.
- **Version 2 (Codex):** Up to 15 MiB. Adds `description` and stores a PNG still and lossless animated WebP for each of the nine [official Codex rows](https://github.com/openai/skills/blob/main/skills/.curated/hatch-pet/references/animation-rows.md), in their original timing. The `1536×1872` atlas has eight columns and nine rows of `192×208` cells. Tern Pets crops the cells without resizing, quantizing color, or flattening alpha. The native companion uses the first idle frame for reduced motion.

In a [Codex manifest](https://github.com/openai/skills/blob/main/skills/.curated/hatch-pet/references/codex-pet-contract.md), set `spritesheetPath` to `"spritesheet.webp"` or `"spritesheet.png"`, not the full filesystem path. Tern Pets accepts the original 9-row atlas (`spriteVersionNumber` omitted or `1`) and the 11-row `1536×2288` atlas (`spriteVersionNumber: 2`). It validates the neutral pose and look-direction rows in the extended atlas but only imports the nine standard animation loops.

Imports validate geometry, frame counts, used and transparent unused cells, and image limits; pack images are saved without metadata. Each embedded asset is capped at 2 MiB. Legacy packs also retain the `1024×1024` per-frame, 64-frame GIF, and 16,777,216 decoded-pixel limits. The local library holds up to 40 custom pets.

## Visual QA and Mochi artwork

Validate a Codex pet and write a contact sheet, nine playable WebP loops, and a timing report to a new directory:

```sh
python3 pet_qa.py /path/to/pet.json --output-dir /path/to/pet-review
```

Review the sheet for identity, clipping, transparency, and direction; play the loops to check for size or baseline jumps. An atlas passing structural validation is not a substitute for watching it.

Mochi is original full-color, vector-rigged artwork. Its [Codex package](assets/mochi) and [canonical character reference](assets/mochi/character.svg) are included. The bundled Tern copy is prebuilt; artwork authoring tools are not runtime dependencies. To regenerate it from the artwork source:

```sh
npm install --prefix assets/mochi
npm run --prefix assets/mochi render
python3 plugin/tools/pack.py import assets/mochi/pet.json > plugin/assets/mochi.ternpet
```

## Architecture

- `plugin/host.luau` owns the Tern Surface Protocol block, settings, and terminal reactions. It uses pane IDs and exit statuses from Tern’s shell integration, not keystrokes or command text. A command start shows working for up to five seconds; the companion then returns to idle even if an interactive command remains open. Tern Pets still reacts to that command’s eventual exit. Activity is aggregated across shell panes on the same Tern host; a command already running when the plugin loads may not be observed.
- The installed Tern 0.9.33 SDK renders animated WebP and GIF blobs, but exposes no source rectangle or sprite-atlas playback API on native images. On import, the Pillow adapter crops the atlas and packages one lossless WebP loop per row. Tern plays them directly, with no plugin frame timer. The companion maps shell work, success, failure, and greeting to Codex `running`, `jumping`, `failed`, and `waving`. Inactivity holds idle still; every row is available in the preview.
- The optional [OpenAI Images API](https://developers.openai.com/api/reference/resources/images/) provider is separate from the pack and runtime. All nine pose-strip requests use the same canonical character image. The local pipeline uses the same frame size and baseline across rows, rejects unusable strips instead of fabricating poses, and validates the resulting atlas.
- The installed SDK types (`tern plugin types DIR`) are authoritative for supported APIs. The implementation follows the official [longrun example](https://github.com/stencil-hq/tern-sdk/tree/main/plugins/examples/longrun) for host hooks and retained block render contexts, and the official [native image reference](https://docs.stencil.so/tern/elements/data.html#image) for blob rendering.

See [runtime architecture](docs/runtime-architecture.md) for host/window ownership, local versus remote paths, mutable data, and the native SDK blocker.

## Verification and platform notes

On Windows Tern 0.9.33, we exercised native WebP timing, reduced motion, animation previews, shell reactions, Codex and legacy imports, and v2 export. Mochi passed the official hatch-pet atlas and frame validators. The optional generator was tested offline for reference reuse and request handling; no live paid OpenAI request was made.

Run the format regression tests with `python3 -m unittest discover -s tests`.

## Contributing and distribution

Read [CONTRIBUTING.md](CONTRIBUTING.md), [SECURITY.md](SECURITY.md), and [CHANGELOG.md](CHANGELOG.md). [Community submission guidance](docs/community-submission.md) covers release prerequisites and the actual Awesome Tern `list.yml` format. Preparing these files does not publish a release or submit a listing. The existing license is unchanged; owner confirmation of licensing and redistribution rights remains a public-release gate.

The existing [LICENSE](LICENSE) file contains MIT text, but the owner's intended licensing terms and rights to redistribute included artwork and dependencies must be confirmed before public distribution. No license terms were selected or changed during this preparation.
