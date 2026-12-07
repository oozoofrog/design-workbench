# design-workbench

A pure **Swift 6 native** plugin, `design-workbench` CLI, and Mac/iPad/iPhone **Design Studio** app that enables non-designer builders and coding agents to co-design service-specific Web, Apple Native, and 3D design environments and compile them into deterministic tokens and linters.

English | [한국어](README.ko.md)

---

## Core Philosophy

1. **Non-designer first** — Translates everyday product goals and physical metaphors ("like a Braun instrument", "room to breathe", "3D without battery drain") into concrete visual and spatial tokens instead of designer jargon ("glassmorphism", "brutalism").
2. **No 50-template catalog** — Generates 2–3 contrasting, service-specific candidates populated exclusively with `realContent` and tunes them live via plain-language dials in the local Studio.
3. **Compile into a live Design Environment** — Compiles locked choices into `PRODUCT.md`, `DESIGN.md`, W3C DTCG `tokens.json`, `tokens.3d.json`, platform-specific code, a deterministic linter, and a project-specific agent skill (`.agents/skills/<slug>-design/SKILL.md`).
4. **Multi-platform parity (Web + Apple Native + 3D)** — Emits CSS/Tailwind v4, SwiftUI + `Assets.xcassets`, Three.js/React Three Fiber, and RealityKit/SceneKit tokens from a single `.design-env/decisions.json`.

---

## Install & Quickstart

Pure Swift 6 — **zero Node.js / npm dependency**, no Web UI, no tunnels. Requires macOS 15+ with Xcode 27 (Swift 6).

```sh
# 1. Build the native CLI (Packages/DesignWorkbench) and expose it on PATH
swift build -c release --package-path Packages/DesignWorkbench
ln -sf "$PWD/Packages/DesignWorkbench/.build/release/design-workbench" ~/.local/bin/design-workbench

# 2. Build & install the Mac Design Studio app (embedded Swiftail Hub)
xcodebuild -project Apps/DesignWorkbenchStudio/DesignWorkbenchStudio.xcodeproj \
  -scheme DesignWorkbenchStudio -destination "platform=macOS,arch=arm64" build
```

You can also load the facilitator skill from [skills/design-workbench/SKILL.md](skills/design-workbench/SKILL.md) (e.g., copying or linking `skills/design-workbench` to `~/.agents/skills/design-workbench`, or registering the plugin via [.claude-plugin/plugin.json](.claude-plugin/plugin.json)).

Try the multi-platform ([examples/audio-synth-session.json](examples/audio-synth-session.json)) sample workflow:

```sh
# 3. Initialize a realistic multi-platform (Web + Apple + 3D) example project
mkdir -p /tmp/my-synth-app
design-workbench init --project /tmp/my-synth-app --example

# 4. Register the project with the Mac Design Studio Hub and start a review
design-workbench review --project /tmp/my-synth-app
```

Open **Design Studio** on the Mac (menu bar Hub), or on a once-paired iPhone/iPad, pick the project, compare candidates and tune dials, then press **승인 · 확정** (*Approve & Lock*) to save `.design-env/decisions.json` and compile the full Design Environment.

---

## 4-Phase Co-Design Workflow

See [SKILL.md](skills/design-workbench/SKILL.md) for the full facilitator protocol.

1. **Phase 1 — Plain-Language Intake**  
   The agent inspects the existing repository first, then asks 4–5 everyday questions (30-second user goal, target platforms, physical object/room metaphor, real copy including long strings, empty states, and error states, plus hard dislikes). See [plain-language-interview.md](skills/design-workbench/references/plain-language-interview.md) for everyday phrase-to-token mappings.
2. **Phase 2 — 2–3 Contrasting Real-Content Candidates**  
   The agent authors `.design-env/session.json` populated exclusively with real service copy (never Lorem Ipsum). It avoids defaulting to 1st-wave purple/indigo SaaS gradients (`#6366F1`/`#8B5CF6`) or 2nd-wave warm-cream (`#F4F1EA`) + terracotta (`#D97757`) clichés. When `platforms` includes `"3d"`, candidates strictly follow [3d-design-contract.md](skills/design-workbench/references/3d-design-contract.md).
3. **Phase 3 — Native Design Studio Co-Design**  
   Run `design-workbench review --project <dir> [--draft <path>]`. The project appears in the Mac **Design Studio** Hub catalog (and on any once-paired iPhone/iPad) without URLs or tokens. Compare any mounted Draft Prototype alongside the native specimen, Apple macOS schematic, and interactive SceneKit 3D stage while adjusting 2D/3D dials, tagging rejected patterns, and leaving plain notes. The decision bar offers four outcomes:
   - **수정 요청** (*Revise*) → `.design-env/feedback.json` for another refinement pass.
   - **승인 · 확정** (*Approve & Lock*) → `.design-env/decisions.json` + compile the environment.
   - **반려** (*Reject*) → `feedback.json` with `decision: "reject"`; **보류** (*Hold*) keeps the review open.
4. **Phase 4 — Verification & Downstream Agent Handoff**  
   Verify zero drift and clean invariants with `design-workbench sync-check` and `design-workbench lint`. Downstream coding agents follow [environment-handoff.md](skills/design-workbench/references/environment-handoff.md), consuming only the compiled `.agents/skills/<slug>-design/SKILL.md` and `.design-env/generated/` tokens.

---

## CLI Reference

```sh
design-workbench init [--project <dir>] [--example] [--no-hub]
design-workbench review [--project <dir>] [--draft <paths...>] [--port <n>] [--ttl <minutes>] [--token <token>] [--transport hub|local|auto] [--no-hub] [--remotedebug] [--rd-project <name|path>] [--wait] [--json]
design-workbench studio [--project <dir>] [--draft <paths...>] [--port <n>] [--ttl <minutes>] [--token <token>] [--transport hub|local|auto] [--no-hub] [--remotedebug] [--rd-project <name|path>] [--wait] [--json]
design-workbench hub [register|wake|list|status] [--project <dir>] [--draft <paths...>] [--wake] [--ttl <minutes>] [--json]
design-workbench compile [--project <dir>]
design-workbench sync-check [--project <dir>]
design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
design-workbench host-gate [--list] [--action xcode-mcp-approve|xcode-mcp-allow-folder] [--path <dir>] [--reason <text>] [--remote] [--timeout <sec>] [--json]
```

> The CLI surface is owned by `Packages/DesignWorkbench`; run `design-workbench --help` for the authoritative flag list.

### Native Architecture: Mac Hub + 1-Time Swiftail Pairing

- **Mac `Design Studio.app` = always-on Hub** (`Apps/DesignWorkbenchStudio`, `MacStudioHub`): a menu bar host listening on loopback (`127.0.0.1:4389`, discovered via `0600` `~/Library/Application Support/design-workbench/hub.json`) with an atomic `0600` project catalog (`projects.json`) and an on-demand wake coordinator that launches the native `design-workbench review` binary (`~/.local/bin/design-workbench`, `/opt/homebrew/bin`, `/usr/local/bin`) for idle projects. The catalog loader reads only `projects.json` and never probes project directories (avoids macOS removable-volume TCC prompts).
- **1-time Swiftail Tailnet pairing**: the Hub embeds a [Swiftail](https://github.com/oozoofrog/Swiftail) `TailnetNode` (`Packages/DesignWorkbenchSwiftail` → `DesignWorkbenchSwiftailKit`). iPhone/iPad scan the Mac's `design-workbench://pair#...` QR once (port `4747`); afterwards all project traffic (HTTP + SSE) is multiplexed over Tailnet port `4748` with no iOS VPN extension, per-session tunnels, URLs, or tokens.
- **Accepted deep links**: only `design-workbench://pair#...` (pairing offer) and `design-workbench://session?project=<id>` (focus a Hub project). Manual URLs, `design-workbench://connect?...`, and `http(s)://` links are rejected.
- **Draft mounting (`--draft` / `session.drafts`)**: Project-local HTML prototypes or static bundle folders render in the native Draft tab (WKWebView via the `dw-draft://` scheme on iOS). Paths and symlinks escaping `--project` are rejected.
- **Real-time sync**: SSE + live-state patches keep candidate selection, 2D/3D dials, rejected patterns, notes, and `.design-env` / draft file edits synchronized between the CLI review server and the SwiftUI **Design Studio** app (macOS, iPadOS, iOS).

### Compiled Design Environment

| Path | Description |
| --- | --- |
| `PRODUCT.md` | 30-second value proposition, target platforms, sensory references, real copy & stress states |
| `DESIGN.md` | Design direction narrative + synced token table inside `<!-- design-workbench:tokens:start/end -->` |
| `.design-env/tokens.json` | W3C DTCG 2D tokens (Light / Dark / High-Contrast Light / High-Contrast Dark) |
| `.design-env/tokens.3d.json` | 3D lighting rig, PBR materials, camera, performance & reduced-motion budgets (when `3d` enabled) |
| `.design-env/generated/web/tokens.css` | CSS Custom Properties (Light / Dark / High-Contrast / Reduced-Motion) |
| `.design-env/generated/web/tailwind-theme.css` | Tailwind CSS v4 `@theme` mapping |
| `.design-env/generated/apple/DesignTokens.swift` | SwiftUI semantic `Color`, Dynamic Type `Font`, spacing/radius, and `ReduceMotion` helpers |
| `.design-env/generated/apple/Assets.xcassets/` | Universal Light / Dark / High-Contrast Color Sets (`Contents.json`) |
| `.design-env/generated/3d/scene-tokens.ts` | Three.js / React Three Fiber typed scene tokens and `prefersReducedMotion3D()` |
| `.design-env/generated/3d/RealitySceneTokens.swift` | RealityKit / SceneKit `PhysicallyBasedMaterial` specs, lighting, camera, and frame budgets |
| `.design-env/allowlist.json` | Explicit lint waivers (`ruleId`, `path`, `reason`) with automatic stale-entry detection |
| `.agents/skills/<slug>-design/SKILL.md` | Project-specific compiled design skill for downstream coding agents |

### Deterministic Linter

- **Hard Blocking Invariants (`exit 1`)**
  - `design-md-sync`: Drift between the `DESIGN.md` token block and `.design-env/tokens*.json`
  - `web-raw-hex`, `web-transition-all`: Hardcoded hex color literals and `transition: all` in Web files
  - `apple-raw-color`, `apple-fixed-font-size`, `apple-magic-frame`: Raw color literals, fixed `.font(.system(size:))`, and magic `.frame(width:height:)` dimensions in SwiftUI
  - `3d-raw-hex`, `3d-missing-reduced-motion`, `3d-excessive-shadow-lights`: Hardcoded 3D hex literals, unguarded continuous animation loops without reduced-motion checks, and more than 2 shadow-casting lights
- **Soft Advisory Slop Warnings (`exit 0`, or `exit 1` with `--strict-advisory`)**
  - `slop-purple-hero-gradient`, `slop-warm-cream-terracotta`, `slop-decorative-step-markers`, `slop-3d-neon-bloom`
  - Honors `.design-env/allowlist.json` waivers and automatically flags unused stale allowlist entries.

---

## Repository Layout

```text
.claude-plugin/plugin.json                # Claude/Agent plugin manifest
skills/design-workbench/
  SKILL.md                                # Co-design facilitator protocol
  references/                             # Interview mapping, 3D contract, handoff guide
examples/audio-synth-session.json         # Multi-platform Web + Apple + 3D example
Packages/
  DesignWorkbench/                        # Swift 6 core library + native `design-workbench` CLI
  DesignWorkbenchSwiftail/                # DesignWorkbenchSwiftailKit (Tailnet pairing/HTTP bridge)
Apps/DesignWorkbenchStudio/               # Design Studio (macOS Hub + iPadOS/iOS client)
```

## Testing

```sh
swift test --package-path Packages/DesignWorkbench
xcodebuild -project Apps/DesignWorkbenchStudio/DesignWorkbenchStudio.xcodeproj \
  -scheme DesignWorkbenchStudio -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO -only-testing:DesignWorkbenchStudioTests test
```
