# Public release and community submission

This is preparation guidance, not authorization to publish, push a tag, or open a third-party pull request.

## Before publication

- Obtain the owner's confirmation of licensing. The existing [LICENSE](../LICENSE) contains MIT text; distribution preparation does not choose or change those terms. Confirm artwork and dependency redistribution rights and preserve required notices.
- Review the exact installed `plugin/` payload. Tern copies its contents, so exclude secrets, personal data, build caches, and unrelated development files. Confirm that release archives extract to a directory with `plugin.toml` and that the [installation instructions](installation.md) match that layout.
- Confirm version, changelog, actual platform evidence, artifact names, expected SHA-256 values, and download URLs against the release you intend to make. Do not configure a fabricated digest or advertise a nonexistent binary. Preparing CI is not a completed release.
- State that native binaries are unsigned unless signing has actually been configured and verified. A checksum is integrity metadata, not an Authenticode signature. Explain the Windows-only, local-host restriction and the undocumented persistent-process dependency; do not advertise a portable SDK-supported desktop bridge.
- Obtain permission before publishing releases, pushing tags, or submitting the community listing. No submission is performed by this document.

## Version 0.1.0 publication commands

The checked-in workflow runs on a `v*` tag and creates the GitHub Release; these commands are a maintainer recipe only. **Do not run them until** the owner confirms license/artwork rights, the runtime executable digest is independently verified and committed in `plugin/runtime.luau`, and a clean Tern install plus required platform tests pass.

From the reviewed release commit:

```sh
cargo fmt --manifest-path overlay/Cargo.toml --all -- --check
cargo clippy --manifest-path overlay/Cargo.toml --locked --all-targets -- -D warnings
cargo test --manifest-path overlay/Cargo.toml --locked --all-targets
python3 -m unittest discover -s tests
git tag v0.1.0
git push origin v0.1.0
```

The tag push starts the workflow; it publishes a Windows x64 binary, plugin ZIP, and `SHA256SUMS`. No remote action was taken during this preparation. Do not publish if the checksum pin cannot be established for the exact release binary.

## Awesome Tern

The actual [Awesome Tern contribution guidelines](https://github.com/theblazehen/awesome-tern/blob/main/CONTRIBUTING.md) require editing [`list.yml`](https://github.com/theblazehen/awesome-tern/blob/main/list.yml) and opening a pull request. **Do not edit its README**: it is generated after merge. Re-read the live guidelines before submitting because the format can change.

Use the section where readers would look for the project. **Other** is the appropriate fallback if no more specific section fits; do not invent a new section without first opening an issue there. Add the project once. Use `kind: plugin` because the main product is the Luau plugin, even though it has an optional native renderer.


## Suggested GitHub repository metadata

- **Description:** Animated pet companions for Tern with shell-activity reactions, customizable and Codex-compatible pet packs, and optional Windows native display.
- **Topics:** `tern-plugin`, `tern`, `terminal`, `pets`, `luau`, `windows`

Set these on the repository only after confirming the public repository description and release scope. The `tern-plugin` topic is the one Tern specifically recommends for discoverability.
Proposed entry, using the repository's configured public identity:

```yaml
    - name: Tern Pets
      url: https://github.com/juanangelaalma/tern-pets
      kind: plugin
      description: Adds an animated pet companion with terminal reactions, customizable pets, and optional pet generation.
```

The description is one plain sentence, starts with a capital letter, ends with a period, and does not repeat the name. Most sections sort by GitHub stars; do not depend on the insertion position. A repository-root URL does not need `repo:`; links into a repository require `repo: owner/name` for status and stars.

Awesome Tern can discover a screenshot from the project's README (the first qualifying PNG/JPG/GIF/WebP, excluding badges, logos, and banners). Add a `screenshot:` URL only when a real public image is available and reviewed, or use `screenshot: none` to disable the dropdown. Do not fabricate a screenshot or include private terminal content. Social posts and videos do not belong in the list.

The README currently has no tracked public screenshot. Adding and reviewing one remains a release-presentation gap; do not link ignored local captures or claim that a hosted demo exists.

Before an authorized pull request, run Awesome Tern's own `mise run check` in that repository and let its CI validate the YAML. Those are submission checks, not evidence that Tern Pets itself has been installed or tested. No community repository is modified here.
