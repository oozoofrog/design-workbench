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

# 4. Register the project with the Mac Design Studio catalog and open it directly
design-workbench open --project /tmp/my-synth-app
```

Open **Design Studio** on the Mac (menu bar Hub), or on a once-paired iPhone/iPad, pick the project to edit on the interactive native **Canvas**, compare candidates and tune dials, or press **승인 · 확정** (*Approve & Lock*) to save `.design-env/decisions.json` and compile the full Design Environment. You can also launch standalone `.dwcanvas` documents directly without a project session.

---

## 4-Phase Co-Design Workflow

See [SKILL.md](skills/design-workbench/SKILL.md) for the full facilitator protocol.

1. **Phase 1 — Plain-Language Intake**  
   The agent inspects the existing repository first, then asks 4–5 everyday questions (30-second user goal, target platforms, physical object/room metaphor, real copy including long strings, empty states, and error states, plus hard dislikes). See [plain-language-interview.md](skills/design-workbench/references/plain-language-interview.md) for everyday phrase-to-token mappings.
2. **Phase 2 — 2–3 Contrasting Real-Content Candidates**  
   The agent authors `.design-env/session.json` populated exclusively with real service copy (never Lorem Ipsum). It avoids defaulting to 1st-wave purple/indigo SaaS gradients (`#6366F1`/`#8B5CF6`) or 2nd-wave warm-cream (`#F4F1EA`) + terracotta (`#D97757`) clichés. When `platforms` includes `"3d"`, candidates strictly follow [3d-design-contract.md](skills/design-workbench/references/3d-design-contract.md).
3. **Phase 3 — Native Design Studio Co-Design & Vector Canvas**  
   Run `design-workbench open --project <dir> [--draft <path>]` (`review` and `studio` remain aliases). With **zero localhost HTTP servers**, Mac **Design Studio** (`LocalWorkspaceEngine`) reads `.design-env/` directly and exposes the project catalog to paired iPhone/iPad clients over 1-time Swiftail pairing. Alongside Specimen, Draft HTML, and SceneKit 3D views, the built-in **Canvas** stage delivers a native Figma-class vector editor (infinite zoom/pan, smart snap guides, Frame/Auto Layout with hug/fill/wrap, cubic Bezier Pen & RDP Pencil fitting, CSG Boolean ops, Component Masters & instance overrides, multi-fill/stroke/shadow styling with live Design Workbench token binding, and SVG/PNG/PDF/SwiftUI/CSS export). The decision bar offers four outcomes:
   - **수정 요청** (*Revise*) → `.design-env/feedback.json` for another refinement pass.
   - **승인 · 확정** (*Approve & Lock*) → `.design-env/decisions.json` + compile the environment.
   - **반려** (*Reject*) → `feedback.json` with `decision: "reject"`; **보류** (*Hold*) keeps the review open.
4. **Phase 4 — Verification & Downstream Agent Handoff**  
   Verify zero drift and clean invariants with `design-workbench sync-check` and `design-workbench lint`. Downstream coding agents follow [environment-handoff.md](skills/design-workbench/references/environment-handoff.md), consuming only the compiled `.agents/skills/<slug>-design/SKILL.md` and `.design-env/generated/` tokens.

---

## CLI Reference

```sh
design-workbench init [--project <dir>] [--example] [--no-hub]
design-workbench open [--project <dir>] [--draft <paths...>] [--wait] [--timeout <sec>] [--no-open] [--no-hub] [--json]
design-workbench studio [--project <dir>] [--draft <paths...>] [--wait] [--timeout <sec>] [--no-open] [--no-hub] [--json]
design-workbench review [--project <dir>] [--draft <paths...>] [--wait] [--timeout <sec>] [--no-open] [--no-hub] [--json]
design-workbench hub [register|list|status] [--project <dir>] [--draft <paths...>] [--json]
design-workbench canvas [init|validate|inspect|export] [--project <dir>] [--file <path>] [--format svg|swiftui|css] [--out <path>] [--force] [--json]
design-workbench compile [--project <dir>]
design-workbench sync-check [--project <dir>]
design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
design-workbench host-gate [--list] [--action xcode-mcp-approve|xcode-mcp-allow-folder] [--path <dir>] [--reason <text>] [--remote] [--timeout <sec>] [--json]
```

> The CLI surface is owned by `Packages/DesignWorkbench`; run `design-workbench --help` for the authoritative flag list. Legacy localhost HTTP/tunnel flags (`--port`, `--token`, `--ttl`, `--wake`, `--transport`, `--remote`) were removed in favor of direct file synchronization.

### Native Architecture: Direct Mac Engine + 1-Time Swiftail Pairing + Figma-Grade Canvas

- **Zero localhost HTTP server (`LocalWorkspaceEngine`)**: `Design Studio.app` (`Apps/DesignWorkbenchStudio`) reads `.design-env/` (`session.json`, `canvas.json`, `feedback.json`, `decisions.json`) and an atomic `0600` project catalog (`~/Library/Application Support/design-workbench/projects.json`) directly in-process with zero `127.0.0.1` listeners and zero removable-volume probing at startup.
- **1-time Swiftail Tailnet pairing**: `MacStudioHub` embeds a [Swiftail](https://github.com/oozoofrog/Swiftail) `TailnetNode` (`Packages/DesignWorkbenchSwiftail` → `DesignWorkbenchSwiftailKit`). iPhone/iPad scan the Mac's `design-workbench://pair#...` QR once (port `4747`); afterwards all project & canvas traffic is dispatched directly over Tailnet port `4748` into `LocalWorkspaceEngine` with no iOS VPN extension, per-session tunnels, URLs, or tokens.
- **Figma-grade native Canvas (`CanvasCore` + `CanvasUI` + `.dwcanvas`)**: Supports both project-bound `.design-env/canvas.json` (with live semantic color, radius, spacing, and typography token binding + cross-device sync) and standalone `.dwcanvas` files via SwiftUI `Canvas` + CoreGraphics/CoreText (`SVG`, `@1x/@2x/@3x PNG`, vector `PDF`, `SwiftUI`, `CSS/HTML`).
- **Draft mounting (`--draft` / `session.drafts`)**: Project-local HTML prototypes or static bundle folders render in the native Draft tab (`WKWebView` via the sandboxed `dw-draft://` scheme backed directly by `LocalWorkspaceEngine` on macOS and Tailnet on iOS). Paths and symlinks escaping `--project` are rejected.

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
| `.design-env/canvas.json` | Optional Figma-grade vector canvas document (seed/edited in Canvas tab or `canvas init`) |
| `.design-env/generated/canvas/*` | SVG, `GeneratedCanvasView.swift` (Apple), and HTML/CSS compiled from `.design-env/canvas.json` |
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
