# design-workbench

A standalone plugin, zero-runtime-dependency CLI, and local interactive Co-Design Studio that enables non-designer builders and coding agents to co-design service-specific Web, Apple Native, and 3D design environments and compile them into deterministic tokens and linters.

English | [한국어](README.ko.md)

---

## Core Philosophy

1. **Non-designer first** — Translates everyday product goals and physical metaphors ("like a Braun instrument", "room to breathe", "3D without battery drain") into concrete visual and spatial tokens instead of designer jargon ("glassmorphism", "brutalism").
2. **No 50-template catalog** — Generates 2–3 contrasting, service-specific candidates populated exclusively with `realContent` and tunes them live via plain-language dials in the local Studio.
3. **Compile into a live Design Environment** — Compiles locked choices into `PRODUCT.md`, `DESIGN.md`, W3C DTCG `tokens.json`, `tokens.3d.json`, platform-specific code, a deterministic linter, and a project-specific agent skill (`.agents/skills/<slug>-design/SKILL.md`).
4. **Multi-platform parity (Web + Apple Native + 3D)** — Emits CSS/Tailwind v4, SwiftUI + `Assets.xcassets`, Three.js/React Three Fiber, and RealityKit/SceneKit tokens from a single `.design-env/decisions.json`.

---

## Install & Quickstart

Requires **Node.js `>=20.0.0`** with zero runtime dependencies.

```sh
# 1. Install devDependencies & build
npm install
npm run build

# (Optional) Expose the CLI globally and inspect the plugin/skill files
ln -sf "$PWD/dist/cli.js" ~/.local/bin/design-workbench
```

You can also load the facilitator skill from [skills/design-workbench/SKILL.md](skills/design-workbench/SKILL.md) (e.g., copying or linking `skills/design-workbench` to `~/.agents/skills/design-workbench`, or registering the plugin via [.claude-plugin/plugin.json](.claude-plugin/plugin.json)).

Try the multi-platform ([examples/audio-synth-session.json](examples/audio-synth-session.json)) sample workflow:

```sh
# 2. Initialize a realistic multi-platform (Web + Apple + 3D) example project
mkdir -p /tmp/my-synth-app
node dist/cli.js init --project /tmp/my-synth-app --example

# 3. Launch the local interactive Co-Design Studio (127.0.0.1)
node dist/cli.js studio --project /tmp/my-synth-app
```

Compare candidates and tune dials in Studio, then click **"이 방향으로 디자인 환경 확정 & 컴파일"** (*Lock & Compile Design Environment*) to save `.design-env/decisions.json` and compile the full Design Environment immediately.

---

## 4-Phase Co-Design Workflow

See [SKILL.md](skills/design-workbench/SKILL.md) for the full facilitator protocol.

1. **Phase 1 — Plain-Language Intake**  
   The agent inspects the existing repository first, then asks 4–5 everyday questions (30-second user goal, target platforms, physical object/room metaphor, real copy including long strings, empty states, and error states, plus hard dislikes). See [plain-language-interview.md](skills/design-workbench/references/plain-language-interview.md) for everyday phrase-to-token mappings.
2. **Phase 2 — 2–3 Contrasting Real-Content Candidates**  
   The agent authors `.design-env/session.json` populated exclusively with real service copy (never Lorem Ipsum). It avoids defaulting to 1st-wave purple/indigo SaaS gradients (`#6366F1`/`#8B5CF6`) or 2nd-wave warm-cream (`#F4F1EA`) + terracotta (`#D97757`) clichés. When `platforms` includes `"3d"`, candidates strictly follow [3d-design-contract.md](skills/design-workbench/references/3d-design-contract.md).
3. **Phase 3 — Interactive Local or Remote Studio Co-Design**  
   Launch `design-workbench studio --project <dir>` (bound to `127.0.0.1`) or `design-workbench review --project <dir> --draft <path> --remotedebug` (tokenized HTTPS `cloudflared` tunnel or LAN + RemoteDebug Review Inbox for iPad/iPhone review). Compare any mounted Draft Prototype alongside the live Web specimen, Apple macOS schematic, and interactive drag-orbit 3D stage while adjusting 2D/3D dials, tagging rejected patterns, and leaving plain notes:
   - Click **"수정 요청 저장 (다음 라운드)"** (*Save Revision Request (Next Round)*) — or submit `revise` in RemoteDebug — to write `.design-env/feedback.json` for another refinement pass.
   - Click **"이 방향으로 디자인 환경 확정 & 컴파일"** (*Lock & Compile Design Environment*) — or submit `approve` in RemoteDebug — to write `.design-env/decisions.json` and compile the environment.
4. **Phase 4 — Verification & Downstream Agent Handoff**  
   Verify zero drift and clean invariants with `design-workbench sync-check` and `design-workbench lint`. Downstream coding agents follow [environment-handoff.md](skills/design-workbench/references/environment-handoff.md), consuming only the compiled `.agents/skills/<slug>-design/SKILL.md` and `.design-env/generated/` tokens.

---

## CLI Reference

```sh
design-workbench init [--project <dir>] [--example]
design-workbench studio [--project <dir>] [--port <n>] [--no-open] [--draft <paths...>] [--remote] [--transport swiftail|cloudflared|lan|local|auto] [--swiftail-hostname <name>] [--swiftail-timeout <sec>] [--ttl <minutes>] [--token <token>] [--remotedebug] [--rd-project <name|path>] [--push-app-link] [--app-review-url] [--wait] [--json]
design-workbench review [--project <dir>] [--draft <paths...>] [--transport swiftail|cloudflared|lan|local|auto] [--swiftail-hostname <name>] [--swiftail-timeout <sec>] [--port <n>] [--ttl <minutes>] [--token <token>] [--remotedebug] [--rd-project <name|path>] [--push-app-link] [--app-review-url] [--wait] [--json] [--open]
design-workbench compile [--project <dir>]
design-workbench sync-check [--project <dir>]
design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
design-workbench host-gate [--list] [--action xcode-mcp-approve|xcode-mcp-allow-folder] [--path <dir>] [--reason <text>] [--remote] [--timeout <sec>] [--json]
```

### Remote Design Draft Review (`review`) & Native Studio App

- **Draft mounting (`--draft` / `session.drafts`)**: Mounts project-local HTML prototypes or static bundle folders at `/drafts/<id>` inside a responsive Studio Draft tab (with iPad/mobile viewport presets and a full-screen link). Paths and symlinks escaping `--project` are rejected.
- **Capability token auth**: Remote transports (`swiftail`, `cloudflared`, `lan`, or `review`) require a 32-byte capability token (`?t=<token>` sets an `HttpOnly; SameSite=Lax` cookie and redirects to a clean URL; API calls also accept `Authorization: Bearer` or `X-Review-Token`).
- **Real-time SSE sync & Native Studio App (`Apps/DesignWorkbenchStudio`)**: `GET /api/events` (SSE) and `POST /api/live-state` synchronize candidate selection, 2D/3D dials, rejected patterns, notes, and `.design-env` / mounted draft file edits live between Web Studio and the universal SwiftUI **Design Studio** app for iPadOS, iOS, and macOS (with Keychain token storage, interactive 3D SceneKit viewport, WKWebView draft preview, and iOS QR scanner).
- **Deep-link & QR launcher (`--push-app-link`, `--app-review-url`)**: Emits `design-workbench://connect?url=<encoded-remote-url>`, renders an in-browser **"Design Studio 앱으로 열기"** modal with scannable QR (`/api/review/qr.svg`) and one-tap connect (`/api/review/connect-info`), includes the deep link in RemoteDebug `summary` (or `review_url` with `--app-review-url`), and attempts `rd link` non-fatally (logging a warning and `{ pushedLink: { ok: false, error } }` instead of aborting startup if RemoteDebug link delivery fails or times out).
- **Swiftail macOS helper (`Packages/DesignWorkbenchSwiftail`)**: `--transport swiftail` spawns `SWIFTAIL_BRIDGE_BIN` (or `~/.local/bin/design-workbench-swiftail --upstream http://127.0.0.1:<port> --hostname <name>`) and consumes JSONL status lines (`needs_login`, `needs_approval`, `waiting_certificate`, `ready`, `error`) to serve tailnet-private HTTPS without public internet exposure, enforcing owner-verified `whoIs` admission and unbuffered SSE streaming. With `--transport auto`, unauthenticated `needs_login` automatically falls back to `cloudflared` HTTPS if available; explicit `--transport swiftail` extends timeouts on `needs_login` (`300s`) or `waiting_certificate` (`180s`, overridable via `--swiftail-timeout <sec>`).
- **RemoteDebug bridge (`--remotedebug`)**: Submits the tokenized `review_url`, draft media, and candidate `option_groups` via `rd review`, and maps `approve` / `revise` / `hold` callbacks on local-only `POST /api/remotedebug-callback` directly to `.design-env/decisions.json` (+ compile) or `.design-env/feedback.json`.
- **Host permission gate (`host-gate`)**: Wraps `kc-secret gate list|request --json` with closed typed actions (`xcode-mcp-approve`, `xcode-mcp-allow-folder`) and OS path validation so agents can trigger `.strict` out-of-band owner approval without interactive `sudo` prompts (requires `kc-secret` deployed with `gate` support and `KC_SECRET_HOST_ADMIN_PASSWORD` stored once in the vault).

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
  references/
    plain-language-interview.md           # Everyday Korean/English -> token axes
    3d-design-contract.md                 # Physical PBR, shadow cap & motion budgets
    environment-handoff.md                # Downstream agent consumption guide
examples/audio-synth-session.json         # Multi-platform Web + Apple + 3D example
src/
  cli.ts                                  # CLI entrypoint
  schema.ts                               # Zero-dependency strict runtime validators
  tokens/resolve.ts                       # Deterministic dial -> DTCG & 3D token math
  compiler/                               # Web, Apple, 3D, Docs, and Skill emitters
  lint/                                   # sync-check & deterministic anti-slop linter
  studio/                                 # 127.0.0.1 HTTP server & Swiss-editorial UI + 3D canvas
  test/                                   # Node native test runner suite
```

## Testing

```sh
npm run typecheck
npm test
```
