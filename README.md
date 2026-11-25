# Tern Pets

A little life in your terminal. Tern Pets is a native Tern plugin with a local animated companion that reacts to your shell.

## Install and adopt

1. Use Tern 0.9.33 or later. From this checkout run `tern plugin install ./plugin` (`tern.exe` from WSL; pass a Windows path, e.g. `tern.exe plugin install "$(wslpath -w "$PWD/plugin")"`). For development, use `tern plugin link` instead of `install`.
2. In Tern’s command palette, choose **Show pet companion**. Give Mochi a name and adopt. No model, account, Python, or network is needed for the built-in pet.
3. Run commands in a shell with Tern shell integration. The companion works while commands run, celebrates success, and looks sad after failure. It falls asleep after five minutes of inactivity. Resize the companion, turn off motion or automatic reactions, or use **Hide pet companion** to close the split.

## Generate or share pets

Install the optional tools on the machine running the Tern host:

```sh
python3 -m pip install -r plugin/tools/requirements.txt
```

On Windows, use `python` instead of `python3`. Tern must be able to find that interpreter and Pillow in its own environment. Packs and generation are not available on iOS, where the SDK cannot start a helper process.

- **Create new pet:** Set `OPENAI_API_KEY` in the environment that starts the Tern host/daemon, then restart the daemon if it was already running. Describe the pet, optionally choose a style, and select **Generate pet**. Preview the animations, adopt the result, or choose **Regenerate** to revise the input and try again. Each request may cost money. Only the description and style, plus fixed drawing instructions, are included in the image request. The key is used for authentication only. Terminal commands, output, files, and other environment variables are not included.
- **Export pet pack:** Enter a new, absolute local path ending in `.ternpet`. Export never overwrites a file.
- **Import pet pack:** Enter the absolute local path of the pack, preview it, and adopt it. **Switch pet** cycles through Mochi and adopted custom pets. Once adopted, pets can be used offline without Python or an API key.

Paths refer to the Tern host, including for remote sessions. Tern 0.9.33 does not expose a native file picker to the plugin. With the companion focused, use the keys shown next to controls; Enter submits and Escape backs out of an editor or pack flow.

## Pack format

`.ternpet` is a single UTF-8 schema-v1 JSON document, not an archive or plugin. It contains `schema_version`, `id`, `name`, `author`, `style`, and `images`. Each state in `images` contains a base64-encoded PNG `still` and an optional animated GIF `motion`. The idle image is the preview and fallback. The format supports `idle` (required), `working`, `happy`, `sad`, `sleeping`, `greeting`, `thinking`, and `excited`.

Imports reject unknown fields, duplicate keys, unsupported formats, and oversized images. The helper decodes and re-encodes all rasters, stripping metadata; there are no archive member paths, URLs, scripts, or executable hooks. Limits are 8 MiB per pack, 2 MiB per asset, 1024×1024 per frame, 64 frames per GIF, and 16,777,216 decoded pixels across the pack. The local library holds up to 40 custom pets.

## Architecture

- `plugin/host.luau` owns the Tern Surface Protocol block, settings, and terminal reactions. It listens to Tern’s observed shell-integration events rather than intercepting keystrokes or wrapping commands. It uses pane IDs and exit statuses only. Activity is aggregated across shell panes on the same Tern host; a command already running when the plugin loads may not be observed.
- Tern plays native GIF blobs; the plugin does not poll or send individual animation frames. Settings live in the host’s plugin data, separate from the install directory. Closing the pane keeps your pet and settings; use the palette to reopen it.
- Generation uses the [OpenAI Images API](https://developers.openai.com/api/reference/resources/images/methods/generate) to produce one transparent character. The local Pillow pipeline animates that same sprite in every state, so its colors and identity stay consistent. The provider adapter is separate from the pack format and runtime.
- The installed SDK types (`tern plugin types DIR`) are authoritative for supported APIs. The implementation follows the official [longrun example](https://github.com/stencil-hq/tern-sdk/tree/main/plugins/examples/longrun) for host hooks and retained block render contexts, and the official [native image reference](https://docs.stencil.so/tern/elements/data.html#image) for blob rendering.

## Verification and platform notes

The native companion, shell reactions, customization, pack sharing, and restart persistence were exercised on Tern 0.9.33 for Windows. Generation’s local animation pipeline and provider request handling were verified without a live OpenAI key. Other Tern builds and hosts have not been verified.

Distributed under the [MIT License](LICENSE).
