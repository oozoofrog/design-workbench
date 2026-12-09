---
name: design-workbench
description: Co-design a non-slop, service-specific Web, Apple Native, and 3D design environment with non-designer builders through plain-language intake, 2–3 real-content contrasting proposals, live native Design Studio dialing, and deterministic token + linter compilation.
---

# design-workbench — Co-Design Facilitator Protocol

Use this skill when starting UI/3D design from scratch or unifying an existing product's look and spatial behavior without resorting to generic AI templates.

**Core rule**: Never present a pre-baked 30-template catalog and never ask non-designers for designer jargon ("glassmorphism", "brutalism", "triadic harmony"). Translate everyday goals into 2–3 contrasting service-specific proposals, dial them live in the native Design Studio app, and compile the locked decisions into a permanent Design Environment.

## Phase 1: Plain-Language Intake
1. If a codebase already exists, inspect it first (framework, platforms, existing copy, brand assets, Swift/Xcode/Three.js files) so you do not ask questions the repo already answers.
2. Ask **4–5 everyday questions** in plain language:
   - **30-second goal**: What does a user finish in the first 30 seconds?
   - **Target platforms**: Web, Apple Native (macOS/iOS/visionOS), and/or interactive 3D?
   - **Everyday feel comparison**: Which physical object, tool, or room should this feel like? (See `references/plain-language-interview.md` for mapping everyday Korean/English phrases to concrete token axes.)
   - **Real copy & edge states**: Ask for real labels, a realistic long string (file name, title, or Korean/English mix), an empty state, and an error message. Never use Lorem Ipsum.
   - **Hard dislikes**: Anything they definitely do NOT want (e.g., purple SaaS gradients, nested cards, noisy 3D neon glow).

## Phase 2: Generate 2–3 Contrasting Domain Candidates
1. Write `.design-env/session.json` conforming to `SessionSpec` (run `design-workbench init --project <dir>` if you want a valid skeleton, or `--example` to inspect a full Web + Apple + 3D reference).
2. Populate `realContent` exclusively with the user's actual service copy, metrics, workspace rows, long-string stress test, empty state, and error state.
3. Author **2 to 3 genuinely distinct** `candidates`:
   - Contrast them along real axes (density, temperature, surface materiality, typography voice, and 3D lighting/camera if `3d` is enabled).
   - **Anti-slop default rule**: Do NOT default to 1st-wave purple/indigo SaaS gradients (`#6366F1`/`#8B5CF6`) or 2nd-wave warm-cream (`#F4F1EA`) + terracotta (`#D97757`) unless the user explicitly requested them.
   - If `platforms` includes `"3d"`, follow `references/3d-design-contract.md` strictly for every candidate's `default3D`.

## Phase 3: Native Design Studio Co-Design & Interactive Vector Canvas
1. Register and open the project with the native Swift `design-workbench` CLI (no Node.js, no Web UI, no localhost HTTP server). Mac **Design Studio** reads project files directly via `LocalWorkspaceEngine` and syncs with paired iPhone/iPad clients over 1-time Swiftail pairing.
   ```sh
   # Register the project in the Mac catalog and open Design Studio
   design-workbench open --project <dir> [--draft docs/design/draft.html] [--wait] [--json]
   # (`review` and `studio` remain CLI aliases for `open`)

   # Persistent Mac catalog management (zero deep links)
   design-workbench hub [register|list|status] [--project <dir>] [--draft docs/design/draft.html] [--json]

   # Interactive Canvas document schema validation, inspection, and headless export
   design-workbench canvas [init|validate|inspect|export] [--project <dir>] [--format svg|swiftui|css] [--out <path>] [--json]

   # Approve Xcode MCP folder gates without interactive sudo prompts (via kc-secret)
   design-workbench host-gate --action xcode-mcp-allow-folder --path <dir> --reason <text> --json
   ```
   - `session.drafts` (optional array of `{ id, label, path, candidateId?, entryPoint? }`) or repeatable `--draft <path>` mounts project-local HTML/bundle prototypes inside Design Studio's Draft tab (`dw-draft://`). Paths escaping `projectDir` are rejected.
   - **Zero-HTTP Mac Engine & 1-Time Swiftail Pairing**: On macOS, **Design Studio** runs `LocalWorkspaceEngine` backed directly by `.design-env/` (`session.json`, `canvas.json`, `feedback.json`, `decisions.json`) and atomic `0600` `projects.json`, exposing Swiftail ports `4747`/`4748` for paired iPhone/iPad sync with zero `127.0.0.1` HTTP listeners.
   - **Native Figma-Grade Canvas (`Canvas` stage + `.dwcanvas`)**: Users can sketch or refine layouts in the Canvas tab using Frames, Auto Layout, cubic Bezier Pen & freehand Pencil paths, CSG Boolean ops, Components/Overrides, and live semantic token bindings, syncing straight to `.design-env/canvas.json`.
   - `ProjectDecisionWatcher` monitors `.design-env/` for `decisions.json` and `feedback.json` changes cleanly without running a local HTTP server.
2. Walk the user through comparing the Canvas boards, live specimens, mounted Draft Prototype, and interactive 3D stage while adjusting the plain-language dials (정보 밀도, 온도감, 경계 선명도, 모서리 촉감, 움직임, plus 3D 조명/재질/카메라/모션 예산), tagging rejected patterns ("이런 건 빼주세요"), and adding plain notes.
3. Handle the user's Studio or RemoteDebug outcome:
   - **Approve & Compile** (`.design-env/decisions.json` saved, `status: "finalized"`): Design Studio's **승인 · 확정** automatically runs the compiler, or proceed to Phase 4 to verify.
   - **Revise / Round 2 refinement** (`.design-env/feedback.json` saved with `decision: "revise"`, `status: "feedback_received"`): Read `feedback.json`, increment `session.round`, refine the 2–3 candidates around the user's notes and rejects, overwrite `.design-env/session.json`, and invite the user to reopen the project in Design Studio.
   - **Reject** (`.design-env/feedback.json` saved with `decision: "reject"`, `status: "rejected"`): Stops waiting (`--wait` resolves with `decision: "reject"`) so the coordinator replaces rejected directions cleanly before the next round.
   - **Hold** (`status: "held"`): Marks the review held while keeping the session and `--wait` listener open until the user later approves, requests revision, or rejects.

## Phase 4: Compile & Handoff to Design Environment
1. Compile (or re-compile) the locked Design Environment:
   ```sh
   design-workbench compile --project <dir>
   ```
2. Verify zero drift and clean invariants:
   ```sh
   design-workbench sync-check --project <dir>
   design-workbench lint --project <dir>
   ```
3. Hand off to downstream implementation using `references/environment-handoff.md`. All subsequent coding work in the repository MUST use the compiled `.agents/skills/<slug>-design/SKILL.md`, `.design-env/generated/` tokens, and deterministic linter.
