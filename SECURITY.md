# Security

Tern Pets is a native Tern plugin. Installing it runs Luau code with the capabilities exposed by Tern; the optional Windows companion is a native executable running with your account's permissions. Neither is an untrusted-code sandbox.

## Reporting a vulnerability

Use the repository's [private vulnerability reporting page](https://github.com/juanangelaalma/tern-pets/security/advisories/new) if GitHub makes it available. If private reporting is unavailable, open a minimal issue asking for a private contact without disclosing exploit details, credentials, or private files. No dedicated security mailbox or response-time guarantee is currently documented.

Include the affected Tern Pets and Tern versions, OS/architecture, local or remote context, reproduction steps, impact, and a proposed fix if available. Remove API keys, personal paths, and terminal contents from attachments. Do not post a working exploit publicly before maintainers have had a chance to respond.

There is no separate long-term-support branch or published security support window. Report against the current source and identify the exact release or commit you used.

## Trust and data boundaries

- The built-in pet and already-imported pets work offline, with no OpenAI account or key. Shell reactions use pane IDs and exit status, not command text or keystrokes.
- Optional import/export and generation helpers run on the Tern host. Paths entered in pack flows refer to that host, which can differ from the desktop in remote sessions.
- Native desktop rendering belongs on the local Windows desktop, not a remote host. The companion uses inherited stdin/stdout, not a listening server. This avoids a public control endpoint but does not make an executable safe to run.
- Mutable settings, pet libraries, and managed runtime files belong under `tern.plugin.data`, separate from the installed plugin code. Back up custom pets before removing that data.
- Packs contain JSON and image data, not executable plugin code. They are validated, but image decoding still depends on the host and image libraries; only import files from sources you trust and keep dependencies current.
- Optional generation sends your description and style to OpenAI, followed by the generated reference image and layout guidance for animation rows. It can incur charges. Terminal commands, output, local files, and unrelated environment variables are not sent by that flow. Do not put secrets in a prompt.

## Native executable distribution

No Authenticode signing, notarization, or signed release-attestation guarantee is currently provided. Windows may warn about an unsigned or unfamiliar executable. Do not disable antivirus or bypass a warning solely because these instructions mention it.

Use a reviewed source build or a release from the repository you intended to trust. Verify the artifact's SHA-256 against the expected release metadata before manually selecting it. A checksum detects changed bytes; a checksum published beside a compromised download does not independently establish publisher identity. Manual trust computes an identity but is not publisher verification. The selected file is re-hashed before each native launch; a mismatch is refused. A manually supplied executable has the same account permissions as a managed one.

The plugin must not silently fetch or execute an arbitrary latest binary. Managed installation requires an explicitly requested, version-pinned artifact and its expected digest; if no trusted release metadata is available, use the source-build/manual route or stay in Docked mode. Do not treat preparation of release automation as evidence that an artifact has been published, signed, or tested.
