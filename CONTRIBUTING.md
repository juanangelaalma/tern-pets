# Contributing to Tern Pets

Issues and pull requests are welcome in the [Tern Pets repository](https://github.com/juanangelaalma/tern-pets). Do not include API keys, private terminal output, or personal pet files in reports. For sensitive issues, follow [SECURITY.md](SECURITY.md).

## Working locally

Use Tern 0.9.36 or later. Link the plugin directory, not the repository root:

```sh
tern plugin link ./plugin
```

On Windows use PowerShell; from WSL invoke `tern.exe` with `wslpath -w` as described in the [installation guide](docs/installation.md). Linking uses your working files; installing copies them. The built-in Mochi pet needs neither Python nor the optional Windows executable. See the [runtime architecture](docs/runtime-architecture.md) before changing host/window boundaries or data paths.

Keep changes focused and describe the behavior before and after. For reports, include Tern and plugin versions, OS and architecture, local/WSL/remote context, exact steps, expected result, and the visible error. Screenshots should exclude private terminal content.

## Checks to describe in a pull request

Run the checks relevant to your change and report what you actually ran; distinguish source review from interactive validation:

- Pack and generator changes: `python3 -m unittest discover -s tests` (install `plugin/tools/requirements.txt` first).
- Rust companion changes: `cargo test --locked --manifest-path overlay/Cargo.toml`; use the Windows build and smoke instructions in [Windows native companion](docs/windows-companion.md).
- UI or lifecycle changes: exercise settings, Show/Hide, Dock/Float, reduced motion, shell reactions, and reload with the affected Tern version.
- Artwork changes: use the contact-sheet and animation review instructions in the [README](README.md#visual-qa-and-mochi-artwork). Structural validation alone does not establish visual quality.

Generation can make paid OpenAI requests. Tests should not need a live key or incur charges. Do not claim untested platforms, signing, or completed interactive checks.

Update the relevant documentation and add an entry under **Unreleased** in [CHANGELOG.md](CHANGELOG.md). Keep mutable state under `tern.plugin.data`; never write into the installed plugin directory. Never commit credentials, personal pet libraries, build output, or downloaded native binaries.

## Licensing and public distribution

The existing [LICENSE](LICENSE) is the repository's current license text. Do not choose, replace, or change license terms as part of packaging work without the owner's confirmation. Confirm permission to redistribute contributed artwork and dependencies; do not assume a pack's format grants rights to its images. Preserve applicable notices in distributed artifacts.

Publishing a release, pushing a tag, and submitting a community listing are separate maintainer actions, not implied by preparing a pull request. See [community submission](docs/community-submission.md) for the current Awesome Tern format and release prerequisites.
