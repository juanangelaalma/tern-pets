# Product Requirements Document: Tern Pets

**Version:** 0.1.0  
**Status:** Draft  
**Platform:** Tern Terminal  
**Product type:** Open-source plugin

## 1. Product Overview

Tern Pets is a virtual companion plugin for Tern Terminal that allows developers to create, customize, and interact with personalized animated pets that react to their terminal activity.

Inspired by Codex Pets, users can generate unique companions using natural language descriptions and bring them into their daily development environment.

**Tagline:** A little life in your terminal.

## 2. Vision

Transform the terminal from a purely functional workspace into a more personal, expressive, and enjoyable development environment.

Every developer should be able to have a unique digital companion without interrupting their workflow.

## 3. Product Principles

- **Personalized:** Every user can create their own unique pet.
- **Non-intrusive:** Pets should never interrupt development activities.
- **Lightweight:** Minimal CPU and memory consumption.
- **Local-first:** Pet assets and configurations are stored locally.
- **Extensible:** Developers can create and share custom pet packs.
- **Provider-agnostic:** No mandatory dependency on a specific AI provider.

## 4. Target Users

- Developers using Tern Terminal.
- Developers who enjoy personalizing their development environment.
- AI-assisted developers and coding agent users.
- Creators interested in designing and sharing virtual companions.

## 5. Core User Stories

### US-01: Adopt a Default Pet

As a user, I want to adopt a predefined pet so that I can immediately experience Tern Pets without configuring an AI provider.

**Acceptance criteria:**
- At least one built-in animated pet is available.
- Users can assign a name to their pet.
- The pet appears inside a dedicated Tern pane.
- No external API is required.

### US-02: Generate a Custom Pet

As a user, I want to generate a pet from a natural language description so that I can have a unique virtual companion.

**Example prompt:**

> A tiny orange pixel-art cat wearing a wizard hat, with sleepy eyes and a curious personality.

**Acceptance criteria:**
- Users can provide a textual description.
- The generator produces visual assets for the pet.
- The generated pet maintains visual consistency across animations.
- Users can preview the pet before adopting it.
- Generated assets are stored locally.
- Users can regenerate unsuccessful results.

### US-03: React to Terminal Activity

As a developer, I want my pet to react to terminal activity so that it feels connected to my development workflow.

**Acceptance criteria:**

| Terminal event | Pet reaction |
|---|---|
| No active command | Idle |
| Command started | Working |
| Command completed successfully | Happy |
| Command failed | Sad |
| Extended inactivity | Sleeping |

- Reactions must not block terminal execution.
- Temporary reactions return to the appropriate default state.
- Users can disable automatic reactions.

### US-04: Customize Pet

As a user, I want to personalize my companion so that it reflects my preferences.

**Acceptance criteria:**
- Rename a pet.
- Change the active pet.
- Adjust display size.
- Enable or disable animations.
- Hide or show the pet pane.

### US-05: Import and Export Pets

As a user, I want to share my generated pets with other developers.

**Acceptance criteria:**
- Export a pet as a portable pet pack.
- Import a compatible pet pack.
- Validate manifests and image assets before importing.
- Importing a pet must not execute arbitrary code.

### US-06: Persist Pet Configuration

As a user, I want my companion to remain available across terminal sessions.

**Acceptance criteria:**
- The active pet is saved locally.
- Pet names and preferences survive application restarts.
- Previously generated assets can be reused without additional AI calls.

## 6. Pet Generation Workflow

1. User selects Create New Pet.
2. User describes the desired appearance.
3. User selects an optional visual style.
4. The generation provider creates the character.
5. The generation pipeline produces animation assets.
6. Assets are validated and packaged.
7. User previews the generated pet.
8. User adopts the pet.
9. The pet becomes available inside Tern.

## 7. Pet Animation States

| State | Description | Priority |
|---|---|---|
| Idle | Breathing, blinking, subtle movement | P0 |
| Working | Focused or active expression | P0 |
| Happy | Celebratory animation | P0 |
| Sad | Disappointed or confused expression | P0 |
| Sleeping | Resting animation | P1 |
| Greeting | Welcome animation | P1 |
| Thinking | Thinking expression | P2 |
| Excited | Special celebration | P2 |

Animations should preserve the character's identity, proportions, colors, and visual style.

## 8. Technical Architecture

### Tern Plugin

Responsible for:
- Rendering the companion.
- Listening to terminal events.
- Managing animation states.
- Handling user interactions.
- Persisting preferences.
- Loading local pet packs.

Technologies:
- Luau
- Tern Plugin SDK
- Tern native UI elements
- CSS

### Pet Generator

Responsible for:
- Processing natural language descriptions.
- Communicating with image generation providers.
- Generating animation assets.
- Processing transparent backgrounds.
- Validating output.
- Creating portable pet packs.

The generator should be decoupled from the plugin runtime.

### Pet Pack

A portable, data-only package containing a manifest, preview image, and animation assets.

Suggested structure:

```
wizard-cat/
  pet.json
  preview.png
  animations/
    idle.gif
    working.gif
    happy.gif
    sad.gif
    sleeping.gif
```

Example manifest:

```json
{
  "schema_version": 1,
  "id": "wizard-cat",
  "name": "Milo",
  "author": "local-user",
  "style": "pixel-art",
  "animations": {
    "idle": "animations/idle.gif",
    "working": "animations/working.gif",
    "happy": "animations/happy.gif",
    "sad": "animations/sad.gif",
    "sleeping": "animations/sleeping.gif"
  }
}
```

## 9. MVP Scope

### In Scope

- Native Tern companion pane.
- One built-in animated pet.
- Four core animation states.
- Terminal activity reactions.
- Custom pet generation through one AI provider.
- Pet preview and adoption.
- Local persistence.
- Pet pack import and export.

### Out of Scope

- AI chatbot or conversational companion.
- Hunger, health, and survival mechanics.
- Experience points and leveling.
- Multiplayer pets.
- Online pet marketplace.
- Cloud synchronization.
- Audio effects.
- Floating desktop overlays.
- Deep integration with individual coding agents.

## 10. Non-functional Requirements

### Performance
- Never block shell execution.
- Avoid unnecessary rendering when hidden.
- Avoid continuous expensive polling.
- Image generation must not block the plugin UI.
- Follow Tern SDK runtime and execution limits.

### Privacy
- Never send terminal commands, source code, environment variables, or terminal output to AI providers.
- Only send explicit pet-generation inputs.
- Keep provider credentials outside exported pet packs.

### Reliability
- Fall back to the idle animation when an animation is unavailable.
- Handle missing or corrupted assets gracefully.
- Handle generation failures without crashing the plugin.
- Continue functioning without an internet connection after adoption.

### Security
- Validate imported pet manifests.
- Reject unsafe file paths and unsupported asset formats.
- Treat generated and imported pet packs as data, not executable plugins.

## 11. Development Milestones

| Milestone | Deliverable |
|---|---|
| M0 | Tern SDK exploration and technical feasibility |
| M1 | Native companion pane and default pet |
| M2 | Animation state machine and terminal reactions |
| M3 | Pet generation pipeline |
| M4 | Pet preview, adoption, and persistence |
| M5 | Import, export, documentation, and public release |

## 12. Definition of Done

The MVP is considered complete when a user can:

- Install the Tern Pets plugin.
- Open the companion pane.
- Adopt a built-in pet without AI configuration.
- Generate a personalized animated pet from a prompt.
- Observe the pet reacting to terminal commands.
- Restart Tern without losing their companion.
- Share their pet pack with another user.

## 13. Future Opportunities

- Coding agent activity awareness.
- Custom animation states.
- Community pet gallery.
- Additional generation providers.
- Pet accessories and cosmetics.
- Achievement-based reactions.
- Shared pets across devices.

## 14. Technical References

- https://docs.stencil.so/tern/index.html
- https://docs.stencil.so/tern/reference/api-host.html
- https://docs.stencil.so/tern/reference/api-window.html
- https://docs.stencil.so/tern/guides/hooks.html
- https://docs.stencil.so/tern/elements/data.html
- https://docs.stencil.so/tern/guides/io.html
- https://github.com/stencil-hq/tern-sdk

## 15. Implementation Instructions

Before implementing the product, inspect the installed Tern version, its SDK type definitions, and official example plugins.

Validate image rendering, animated asset playback, block lifecycle, shell integration, event propagation, and local persistence.

Start with Milestone 0 and Milestone 1. Do not implement the AI generation pipeline until the core companion runtime has been validated.

Do not invent unsupported Tern APIs. Document technical limitations and architectural decisions as implementation progresses.