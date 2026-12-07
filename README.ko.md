# design-workbench

**비디자이너 빌더와 코딩 에이전트가 함께 고유한 Web · Apple Native · 3D 디자인 환경을 공동 설계(Co-Design)하고, 결정론적 토큰과 린터로 컴파일하는 순수 Swift 6 네이티브 플러그인 + `design-workbench` CLI + Mac/iPad/iPhone Design Studio 앱.**

[English](README.md) | 한국어

---

## 핵심 철학 (Core Philosophy)

1. **비디자이너 우선 (Non-designer first)** — "글래스모피즘", "브루탈리즘" 같은 디자인 전문 용어 대신, 일상적 제품 목적과 물리적 비유("브라운 계측기처럼", "답답하지 않게", "3D가 무겁지 않게")를 구체적인 시각·공간 토큰으로 번역합니다.
2. **거대 템플릿 카탈로그 금지 (No 50-template catalog)** — 미리 찍어낸 스타일 카탈로그 대신, 실제 서비스 문구(`realContent`)가 담긴 2–3개 대조 후보를 로컬 스튜디오에서 실시간 다이얼로 조율해 수렴합니다.
3. **살아있는 디자인 환경으로 컴파일 (Compile into a live Design Environment)** — 확정된 선택을 `PRODUCT.md`, `DESIGN.md`, W3C DTCG `tokens.json`, `tokens.3d.json`, 플랫폼별 코드, 결정론적 린터, 그리고 프로젝트 전용 스킬(`.agents/skills/<slug>-design/SKILL.md`)로 컴파일합니다.
4. **멀티플랫폼 일관성 (Web + Apple Native + 3D)** — 하나의 `decisions.json`에서 CSS/Tailwind v4, SwiftUI/`Assets.xcassets`, Three.js/R3F, RealityKit/SceneKit 토큰을 동시에 생성합니다.

---

## 빠른 시작 (Quickstart)

순수 Swift 6 구성입니다. **Node.js/npm 의존성, Web UI, 터널이 없습니다.** macOS 15+ 및 Xcode 27(Swift 6)이 필요합니다.

```sh
# 1. 네이티브 CLI 빌드 후 PATH에 연결 (Packages/DesignWorkbench)
swift build -c release --package-path Packages/DesignWorkbench
ln -sf "$PWD/Packages/DesignWorkbench/.build/release/design-workbench" ~/.local/bin/design-workbench

# 2. Mac Design Studio 앱 빌드 (Swiftail Hub 내장)
xcodebuild -project Apps/DesignWorkbenchStudio/DesignWorkbenchStudio.xcodeproj \
  -scheme DesignWorkbenchStudio -destination "platform=macOS,arch=arm64" build

# 3. 멀티플랫폼 (Web + Apple + 3D) 예제 프로젝트 초기화
mkdir -p /tmp/my-synth-app
design-workbench init --project /tmp/my-synth-app --example

# 4. 프로젝트를 Mac Design Studio Hub에 등록하고 검토 시작
design-workbench review --project /tmp/my-synth-app
```

Mac 메뉴 막대의 **Design Studio**(또는 1회 페어링한 iPhone/iPad)에서 프로젝트를 골라 후보를 비교하고 다이얼을 조정한 뒤 **승인 · 확정**을 누르면 `.design-env/decisions.json` 저장과 동시에 전체 디자인 환경이 컴파일됩니다.

---

## 비디자이너 공동 설계 워크플로 (4-Phase Co-Design Flow)

자세한 진행 규칙은 [SKILL.md](skills/design-workbench/SKILL.md)를 참고하세요.

1. **Phase 1 — 일상 언어 인터뷰 (Plain-Language Intake)**  
   에이전트가 기존 코드베이스를 먼저 확인한 뒤, 디자인 전문 용어 없이 4–5가지 질문(30초 목표, 대상 플랫폼, 닮고 싶은 사물/공간, 실제 문구·긴 문자열·빈 상태·오류 상태)으로 요구사항을 정리합니다. 일상 표현과 토큰 축의 매핑은 [plain-language-interview.md](skills/design-workbench/references/plain-language-interview.md)를 따릅니다.
2. **Phase 2 — 실제 문구 기반 2–3개 대조 후보 생성**  
   Lorem Ipsum 없이 실제 서비스 문구로 `.design-env/session.json`을 작성합니다. 1세대 보라 SaaS 그라데이션(`#6366F1`/`#8B5CF6`)이나 2세대 베이지(`#F4F1EA`)+테라코타(`#D97757`) 클리셰를 기본값으로 쓰지 않으며, `3d` 플랫폼이 포함되면 [3d-design-contract.md](skills/design-workbench/references/3d-design-contract.md) 계약을 준수합니다.
3. **Phase 3 — 네이티브 Design Studio에서 실시간 비교·조율**  
   `design-workbench review --project <dir> [--draft <path>]`를 실행하면 URL이나 토큰 없이 Mac **Design Studio** Hub 목록(및 1회 페어링된 iPhone/iPad)에 프로젝트가 나타납니다. 마운트된 시안 탭, 네이티브 스페시멘, Apple macOS 스키매틱, SceneKit 3D 뷰포트를 동시에 보며 2D/3D 다이얼을 조율합니다. 결정 막대는 네 가지 결과를 제공합니다.
   - **수정 요청** → `.design-env/feedback.json` (다음 라운드)
   - **승인 · 확정** → `.design-env/decisions.json` + 전체 컴파일
   - **반려** → `decision: "reject"` 기록, **보류** → 검토를 열어 둔 채 유지
4. **Phase 4 — 검증 및 후속 에이전트 핸드오프**  
   `design-workbench sync-check`와 `design-workbench lint`로 드리프트와 하드 불변 조건을 검증합니다. 이후 기능 구현 에이전트는 [environment-handoff.md](skills/design-workbench/references/environment-handoff.md)에 따라 생성된 `.agents/skills/<slug>-design/SKILL.md`와 `.design-env/generated/` 토큰만 소비합니다.

---

## CLI 레퍼런스 (CLI Reference)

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

> CLI 표면은 `Packages/DesignWorkbench`가 소유합니다. 정확한 플래그는 `design-workbench --help`를 기준으로 합니다.

### 네이티브 아키텍처: Mac Hub + 1회 Swiftail 페어링

- **Mac `Design Studio.app` = 상시 Hub** (`Apps/DesignWorkbenchStudio`, `MacStudioHub`): 메뉴 막대에 상주하며 loopback(`127.0.0.1:4389`, `0600` `~/Library/Application Support/design-workbench/hub.json`으로 탐색)에서 대기하고, 원자적 `0600` 프로젝트 카탈로그(`projects.json`)와 온디맨드 깨우기 코디네이터를 가집니다. 유휴 프로젝트는 네이티브 `design-workbench review` 바이너리(`~/.local/bin/design-workbench`, `/opt/homebrew/bin`, `/usr/local/bin`)를 실행해 깨웁니다. 카탈로그 로더는 `projects.json`만 읽고 프로젝트 폴더를 조사하지 않습니다(macOS 외장 볼륨 TCC 프롬프트 방지).
- **1회 Swiftail Tailnet 페어링**: Hub는 [Swiftail](https://github.com/oozoofrog/Swiftail) `TailnetNode`(`Packages/DesignWorkbenchSwiftail` → `DesignWorkbenchSwiftailKit`)를 내장합니다. iPhone/iPad가 Mac의 `design-workbench://pair#...` QR을 한 번 스캔하면(포트 `4747`), 이후 모든 프로젝트 트래픽(HTTP + SSE)이 Tailnet 포트 `4748`로 다중화됩니다. iOS VPN 확장, 세션별 터널, URL, 토큰이 필요 없습니다.
- **허용 딥링크**: `design-workbench://pair#...`(페어링 오퍼)와 `design-workbench://session?project=<id>`(Hub 프로젝트 열기)만 허용합니다. 수동 URL, `design-workbench://connect?...`, `http(s)://` 링크는 거부합니다.
- **시안 마운트 (`--draft` / `session.drafts`)**: 프로젝트 내부 HTML 시안 또는 정적 번들을 네이티브 시안 탭(iOS는 `dw-draft://` 스킴의 WKWebView)에서 렌더링합니다. 프로젝트 외부 경로·심볼릭 링크 탈출은 차단됩니다.
- **실시간 동기화**: SSE와 live-state 패치로 후보 선택, 2D/3D 다이얼, 제외 패턴, 메모, `.design-env`·시안 파일 변경이 CLI 검토 서버와 SwiftUI **Design Studio** 앱(macOS·iPadOS·iOS) 사이에서 즉시 동기화됩니다.

### 컴파일 산출물 (Compiled Design Environment)

| 경로 | 설명 |
| --- | --- |
| `PRODUCT.md` | 30초 가치 제안, 대상 플랫폼, 참고 감각, 실제 문구·스트레스 케이스 |
| `DESIGN.md` | 선택 방향 설명 + `<!-- design-workbench:tokens:start/end -->` 동기화 토큰 테이블 |
| `.design-env/tokens.json` | W3C DTCG 2D 토큰 (Light / Dark / High-Contrast Light / High-Contrast Dark) |
| `.design-env/tokens.3d.json` | 3D 조명 리그, PBR 재질, 카메라, 성능·Reduce-Motion 예산 (`3d` 플랫폼 활성 시) |
| `.design-env/generated/web/tokens.css` | CSS Custom Properties (라이트/다크/고대비/Reduce-Motion) |
| `.design-env/generated/web/tailwind-theme.css` | Tailwind CSS v4 `@theme` 매핑 |
| `.design-env/generated/apple/DesignTokens.swift` | SwiftUI 시맨틱 `Color`, Dynamic Type `Font`, 간격/반경, `ReduceMotion` 헬퍼 |
| `.design-env/generated/apple/Assets.xcassets/` | Light / Dark / High-Contrast Color Sets (`Contents.json`) |
| `.design-env/generated/3d/scene-tokens.ts` | Three.js / React Three Fiber 타입 안전 씬 토큰 및 `prefersReducedMotion3D()` |
| `.design-env/generated/3d/RealitySceneTokens.swift` | RealityKit / SceneKit `PhysicallyBasedMaterial` 스펙, 조명, 카메라, 프레임 예산 |
| `.design-env/allowlist.json` | 예외 허용 규칙(`ruleId`, `path`, `reason`) — 미사용 항목 자동 감지 |
| `.agents/skills/<slug>-design/SKILL.md` | 후속 코딩 에이전트용 프로젝트 맞춤형 디자인 스킬 |

### 결정론적 린터 규칙 (Deterministic Linter)

- **Hard Blocking Invariants (`exit 1`)**
  - `design-md-sync`: `DESIGN.md` 토큰 블록과 `.design-env/tokens*.json` 간 드리프트
  - `web-raw-hex`, `web-transition-all`: Web 코드의 하드코딩 hex 색상 및 `transition: all`
  - `apple-raw-color`, `apple-fixed-font-size`, `apple-magic-frame`: SwiftUI 원시 색상 리터럴, 고정 `.font(.system(size:))`, 매직 `.frame(width:height:)`
  - `3d-raw-hex`, `3d-missing-reduced-motion`, `3d-excessive-shadow-lights`: 3D 하드코딩 색상, Reduce-Motion 가드 없는 연속 루프, 그림자 조명 2개 초과
- **Soft Advisory Slop Warnings (`exit 0`, `--strict-advisory` 시 `exit 1`)**
  - `slop-purple-hero-gradient`, `slop-warm-cream-terracotta`, `slop-decorative-step-markers`, `slop-3d-neon-bloom`
  - `.design-env/allowlist.json` 예외를 존중하며 사용되지 않는 stale allowlist 항목을 함께 보고합니다.

---

## 아키텍처 (Repository Layout)

```text
.claude-plugin/plugin.json                # Claude/Agent plugin manifest
skills/design-workbench/
  SKILL.md                                # Co-design facilitator protocol
  references/                             # 인터뷰 매핑, 3D 계약, 핸드오프 가이드
examples/audio-synth-session.json         # Multi-platform Web + Apple + 3D example
Packages/
  DesignWorkbench/                        # Swift 6 코어 라이브러리 + 네이티브 `design-workbench` CLI
  DesignWorkbenchSwiftail/                # DesignWorkbenchSwiftailKit (Tailnet 페어링/HTTP 브리지)
Apps/DesignWorkbenchStudio/               # Design Studio (macOS Hub + iPadOS/iOS 클라이언트)
```

참고 파일: [.claude-plugin/plugin.json](.claude-plugin/plugin.json) · [audio-synth-session.json](examples/audio-synth-session.json)

## 테스트 (Testing)

```sh
swift test --package-path Packages/DesignWorkbench
xcodebuild -project Apps/DesignWorkbenchStudio/DesignWorkbenchStudio.xcodeproj \
  -scheme DesignWorkbenchStudio -destination "platform=macOS,arch=arm64" \
  CODE_SIGNING_ALLOWED=NO -only-testing:DesignWorkbenchStudioTests test
```
