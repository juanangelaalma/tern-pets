# Tern Pets

A little life in your terminal. Tern Pets is a native Tern plugin with a local animated companion that reacts to your shell.

## Install and adopt

1. Use Tern 0.9.33 or later. From this checkout run `tern plugin install ./plugin` (`tern.exe` from WSL; pass a Windows path, e.g. `tern.exe plugin install "$(wslpath -w "$PWD/plugin")"`). For development, use `tern plugin link` instead of `install`.
2. In Tern’s command palette, choose **Show pet companion**. Give Mochi a name and adopt. No model, account, Python, or network is needed for the built-in pet.
3. Run commands in a shell with Tern shell integration. The companion works while commands run, celebrates success, and looks sad after failure. It falls asleep after five minutes of inactivity. Resize the companion, turn off motion or automatic reactions, or use **Hide pet companion** to close the split.
4. For Mochi and other Codex pets, select **Animation speed** (or press **M** with the companion focused) to cycle through original, half, and quarter speed. The preview uses the same speed. Imported and exported pack timing is unchanged.

## Generate or share pets

Install the optional tools on the machine running the Tern host:

```sh
python3 -m pip install -r plugin/tools/requirements.txt
```

On Windows, use `python` instead of `python3`. Tern must be able to find that interpreter and Pillow in its own environment. Packs and generation are not available on iOS, where the SDK cannot start a helper process.

- **Create new pet (optional):** Set `OPENAI_API_KEY` in the environment that starts the Tern host/daemon, then restart the daemon if it was already running. Choose a description and style, then select **Generate pet**. OpenAI receives that text and generates one canonical reference, then receives that generated image and a layout guide for each of the nine animation rows. This can take several minutes and incur up to ten image charges. Terminal commands, output, local files, and other environment variables are not sent.
- **Export pet pack:** Enter a new, absolute local path ending in `.ternpet`. Export never overwrites a file.
- **Import pet pack:** Enter the absolute local path to a `.ternpet` file or a Codex `pet.json`. Keep the Codex manifest and its `spritesheet.webp` (or `spritesheet.png`) in the same folder. No provider or API key is needed, including for externally generated pets.
- **Preview animations:** Step through the animations with Previous/Next or the arrow keys, and pause or play with **A**. You can do this before adoption or from an adopted pet’s companion pane. **Switch pet** cycles through Mochi and adopted pets. Once adopted, pets work offline without Python.

Paths refer to the Tern host, including for remote sessions. Tern 0.9.33 does not expose a native file picker to the plugin. With the companion focused, use the keys shown next to controls; Enter submits and Escape backs out of an editor or pack flow.

## Pack format

Both pack versions use self-contained UTF-8 JSON with embedded images, not archives or executable plugins.

- **Version 1 (legacy):** Up to 8 MiB. Contains `schema_version`, `id`, `name`, `author`, `style`, and `images`. Each state has a PNG `still` and optional GIF `motion`. Idle is required; `working`, `happy`, `sad`, `sleeping`, `greeting`, `thinking`, and `excited` are optional. Existing packs and adopted pets still work.
- **Version 2 (Codex):** Up to 15 MiB. Adds `description` and stores a PNG still and lossless animated WebP for each of the nine [official Codex rows](https://github.com/openai/skills/blob/main/skills/.curated/hatch-pet/references/animation-rows.md), in their original timing. The `1536×1872` atlas has eight columns and nine rows of `192×208` cells. Tern Pets crops the cells without resizing, quantizing color, or flattening alpha. The native companion uses the first idle frame for reduced motion.

In a [Codex manifest](https://github.com/openai/skills/blob/main/skills/.curated/hatch-pet/references/codex-pet-contract.md), set `spritesheetPath` to `"spritesheet.webp"` or `"spritesheet.png"`, not the full filesystem path. Tern Pets accepts the original 9-row atlas (`spriteVersionNumber` omitted or `1`) and the 11-row `1536×2288` atlas (`spriteVersionNumber: 2`). It validates the neutral pose and look-direction rows in the extended atlas but only imports the nine standard animation loops.

Imports validate geometry, frame counts, used and transparent unused cells, and image limits; pack images are saved without metadata. Each embedded asset is capped at 2 MiB. Legacy packs also retain the `1024×1024` per-frame, 64-frame GIF, and 16,777,216 decoded-pixel limits. The local library holds up to 40 custom pets.

## Visual QA and Mochi artwork

Validate a Codex pet and write a contact sheet, nine playable WebP loops, and a timing report to a new directory:

```sh
python3 plugin/tools/pet_qa.py /path/to/pet.json --output-dir /path/to/pet-review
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

## Verification and platform notes

On Windows Tern 0.9.33, we exercised native WebP timing, reduced motion, animation previews, shell reactions, Codex and legacy imports, and v2 export. Mochi passed the official hatch-pet atlas and frame validators. The optional generator was tested offline for reference reuse and request handling; no live paid OpenAI request was made.

Run the format regression tests with `python3 -m unittest discover -s tests`.

Distributed under the [MIT License](LICENSE).
