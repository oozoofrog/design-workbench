# design-workbench

**비디자이너 빌더와 코딩 에이전트가 함께 고유한 Web · Apple Native · 3D 디자인 환경을 공동 설계(Co-Design)하고, 결정론적 토큰과 린터로 컴파일하는 로컬 플러그인 + CLI + 인터랙티브 스튜디오.**

[English](README.md) | 한국어

---

## 핵심 철학 (Core Philosophy)

1. **비디자이너 우선 (Non-designer first)** — "글래스모피즘", "브루탈리즘" 같은 디자인 전문 용어 대신, 일상적 제품 목적과 물리적 비유("브라운 계측기처럼", "답답하지 않게", "3D가 무겁지 않게")를 구체적인 시각·공간 토큰으로 번역합니다.
2. **거대 템플릿 카탈로그 금지 (No 50-template catalog)** — 미리 찍어낸 스타일 카탈로그 대신, 실제 서비스 문구(`realContent`)가 담긴 2–3개 대조 후보를 로컬 스튜디오에서 실시간 다이얼로 조율해 수렴합니다.
3. **살아있는 디자인 환경으로 컴파일 (Compile into a live Design Environment)** — 확정된 선택을 `PRODUCT.md`, `DESIGN.md`, W3C DTCG `tokens.json`, `tokens.3d.json`, 플랫폼별 코드, 결정론적 린터, 그리고 프로젝트 전용 스킬(`.agents/skills/<slug>-design/SKILL.md`)로 컴파일합니다.
4. **멀티플랫폼 일관성 (Web + Apple Native + 3D)** — 하나의 `decisions.json`에서 CSS/Tailwind v4, SwiftUI/`Assets.xcassets`, Three.js/R3F, RealityKit/SceneKit 토큰을 동시에 생성합니다.

---

## 빠른 시작 (Quickstart)

```sh
# 1. devDependencies 설치 및 빌드 (Node.js 20+)
npm install
npm run build

# (선택) 전역 CLI 및 스킬 연결
ln -sf "$PWD/dist/cli.js" ~/.local/bin/design-workbench

# 2. 멀티플랫폼 (Web + Apple + 3D) 예제 프로젝트 초기화
mkdir -p /tmp/my-synth-app
node dist/cli.js init --project /tmp/my-synth-app --example

# 3. 로컬 인터랙티브 Co-Design Studio 실행 (127.0.0.1)
node dist/cli.js studio --project /tmp/my-synth-app
```

스튜디오에서 후보를 비교하고 다이얼을 조정한 뒤 **"이 방향으로 디자인 환경 확정 & 컴파일"**을 누르면 `.design-env/decisions.json` 저장과 동시에 전체 디자인 환경이 컴파일됩니다.

---

## 비디자이너 공동 설계 워크플로 (4-Phase Co-Design Flow)

자세한 진행 규칙은 [SKILL.md](skills/design-workbench/SKILL.md)를 참고하세요.

1. **Phase 1 — 일상 언어 인터뷰 (Plain-Language Intake)**  
   에이전트가 기존 코드베이스를 먼저 확인한 뒤, 디자인 전문 용어 없이 4–5가지 질문(30초 목표, 대상 플랫폼, 닮고 싶은 사물/공간, 실제 문구·긴 문자열·빈 상태·오류 상태)으로 요구사항을 정리합니다. 일상 표현과 토큰 축의 매핑은 [plain-language-interview.md](skills/design-workbench/references/plain-language-interview.md)를 따릅니다.
2. **Phase 2 — 실제 문구 기반 2–3개 대조 후보 생성**  
   Lorem Ipsum 없이 실제 서비스 문구로 `.design-env/session.json`을 작성합니다. 1세대 보라 SaaS 그라데이션(`#6366F1`/`#8B5CF6`)이나 2세대 베이지(`#F4F1EA`)+테라코타(`#D97757`) 클리셰를 기본값으로 쓰지 않으며, `3d` 플랫폼이 포함되면 [3d-design-contract.md](skills/design-workbench/references/3d-design-contract.md) 계약을 준수합니다.
3. **Phase 3 — 로컬 또는 원격 스튜디오에서 실시간 비교·조율**  
   `design-workbench studio --project <dir>`로 로컬 UI를 열거나, iPad/iPhone 등에서 원격 검토가 필요할 때 `design-workbench review --project <dir> --draft <path> --remotedebug`를 실행합니다. 마운트된 인터랙티브 시안 탭과 Web 프리뷰, Apple macOS 스키매틱, 3D 뷰포트를 동시에 보며 2D/3D 다이얼을 조율합니다.
   - 추가 라운드가 필요하면 **"수정 요청 저장 (다음 라운드)"** (또는 RemoteDebug `revise`) → `.design-env/feedback.json`
   - 확정할 준비가 되면 **"이 방향으로 디자인 환경 확정 & 컴파일"** (또는 RemoteDebug `approve`) → `.design-env/decisions.json` + 전체 컴파일
4. **Phase 4 — 검증 및 후속 에이전트 핸드오프**  
   `design-workbench sync-check`와 `design-workbench lint`로 드리프트와 하드 불변 조건을 검증합니다. 이후 기능 구현 에이전트는 [environment-handoff.md](skills/design-workbench/references/environment-handoff.md)에 따라 생성된 `.agents/skills/<slug>-design/SKILL.md`와 `.design-env/generated/` 토큰만 소비합니다.

---

## CLI 레퍼런스 (CLI Reference)

```sh
design-workbench init [--project <dir>] [--example]
design-workbench studio [--project <dir>] [--port <n>] [--no-open] [--draft <paths...>] [--remote] [--transport swiftail|cloudflared|lan|local|auto] [--swiftail-hostname <name>] [--swiftail-timeout <sec>] [--ttl <minutes>] [--token <token>] [--remotedebug] [--rd-project <name|path>] [--push-app-link] [--app-review-url] [--wait] [--json]
design-workbench review [--project <dir>] [--draft <paths...>] [--transport swiftail|cloudflared|lan|local|auto] [--swiftail-hostname <name>] [--swiftail-timeout <sec>] [--port <n>] [--ttl <minutes>] [--token <token>] [--remotedebug] [--rd-project <name|path>] [--push-app-link] [--app-review-url] [--wait] [--json] [--open]
design-workbench compile [--project <dir>]
design-workbench sync-check [--project <dir>]
design-workbench lint [--project <dir>] [--target <paths...>] [--json] [--strict-advisory]
design-workbench host-gate [--list] [--action xcode-mcp-approve|xcode-mcp-allow-folder] [--path <dir>] [--reason <text>] [--remote] [--timeout <sec>] [--json]
```

### 원격 디자인 시안 검토 서비스 (`review`) 및 실시간 네이티브 앱

- **시안 마운트 (`--draft` / `session.drafts`)**: 프로젝트 내부의 HTML 시안 또는 정적 번들 폴더를 `/drafts/<id>`에 마운트해 스튜디오 상단 시안 탭(iPad/모바일 폭 프리셋 및 전체 화면 열기 포함)에서 즉시 탐색할 수 있습니다. 프로젝트 외부 경로·심볼릭 링크 탈출은 차단됩니다.
- **토큰 인증**: 원격 전송(`swiftail`, `cloudflared`, `lan`, `review`)은 32바이트 랜덤 토큰을 요구하며, 초기 `?t=<token>` 접속 시 `HttpOnly; SameSite=Lax` 쿠키를 설정한 뒤 토큰이 제거된 URL로 리다이렉트합니다.
- **실시간 SSE 양방향 동기화 및 네이티브 앱 (`Apps/DesignWorkbenchStudio`)**: `GET /api/events`(SSE)와 `POST /api/live-state`로 웹 스튜디오와 iPadOS·iOS·macOS 겸용 SwiftUI **Design Studio** 앱 간 후보 선택, 2D/3D 다이얼, 제외 패턴, 메모, `.design-env`·시안 파일 변경이 즉시 동기화됩니다. 앱은 Keychain 토큰 저장, 3D SceneKit 뷰포트, WKWebView 시안 뷰어, iOS QR 스캐너를 제공합니다.
- **딥링크 및 QR 실행기 (`--push-app-link`, `--app-review-url`)**: `design-workbench://connect?url=<encoded-remote-url>` 딥링크를 생성하고 웹 스튜디오 상단 **"Design Studio 앱으로 열기"** 모달에서 스캔 가능한 QR(`/api/review/qr.svg`)과 앱 실행 버튼(`/api/review/connect-info`)을 제공합니다. `--remotedebug` 요약 본문에도 앱 딥링크가 자동 포함(`--app-review-url` 사용 시 `review_url`로 설정)되며, `--push-app-link` 실패/타임아웃 시 review 서버 시작을 중단하지 않고 경고와 `pushedLink.ok=false` 결과만 남깁니다.
- **Swiftail macOS 도우미 패키지 (`Packages/DesignWorkbenchSwiftail`)**: `--transport swiftail` 실행 시 `SWIFTAIL_BRIDGE_BIN` 또는 `~/.local/bin/design-workbench-swiftail --upstream http://127.0.0.1:<port> --hostname <name>` 도우미를 실행해 JSONL 이벤트(`needs_login`, `needs_approval`, `waiting_certificate`, `ready`, `error`)를 소비하며 소유자 `whoIs` 검증과 무버퍼 SSE 스트리밍을 갖춘 tailnet 전용 HTTPS 접속을 제공합니다. `--transport auto`에서 미인증 `needs_login`이 발생하면 `cloudflared` HTTPS로 자동 폴백하며, 명시적 `--transport swiftail`에서는 `needs_login`(`300s`)이나 `waiting_certificate`(`180s`) 수신 시 대기 제한을 자동 연장합니다(`--swiftail-timeout <sec>`).
- **RemoteDebug 검토함 연동 (`--remotedebug`)**: 원격 `review_url`, 시안 미디어, 후보 선택 그룹을 RemoteDebug 검토함에 전달하고 로컬 전용 `POST /api/remotedebug-callback`으로 `approve` / `revise` / `hold` 결정을 받아 자동 반영합니다.
- **호스트 권한 게이트 (`host-gate`)**: 닫힌 타입 액션(`xcode-mcp-approve`, `xcode-mcp-allow-folder`)과 OS 보호 경로 검증을 거쳐 `kc-secret gate list|request --json`을 호출합니다. 대화형 `sudo` 비밀번호 입력 없이 원격 아웃오브밴드 소유자 승인을 요청할 수 있습니다(최신 `kc-secret` 배포 및 `KC_SECRET_HOST_ADMIN_PASSWORD` 1회 금고 등록 필요).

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

참고 파일: [.claude-plugin/plugin.json](.claude-plugin/plugin.json) · [audio-synth-session.json](examples/audio-synth-session.json)

## 테스트 (Testing)

```sh
npm run typecheck
npm test
```
