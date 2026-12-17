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

Studio는 Swiftail 네트워크 라이브러리도 사용합니다. 현재 빌드 스크립트는 Apple Silicon, `eyebuild`와 쓰기 가능한 `/Volumes/InternalFast`를 사용합니다. 처음 빌드할 때 `Apps/DesignWorkbenchStudio/Tools/build-swiftail-kit.sh`를 먼저 실행하세요. CLI만 사용할 때는 이 단계가 필요 없습니다.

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

# 4. 프로젝트를 Mac Design Studio 카탈로그에 등록하고 바로 열기
design-workbench open --project /tmp/my-synth-app
```

Mac 메뉴 막대의 **Design Studio**(또는 1회 페어링한 iPhone/iPad)에서 프로젝트를 골라 **Canvas** 탭에서 직접 디자인을 편집하거나 후보를 비교하고 다이얼을 조정한 뒤 **승인 · 확정**을 누르면 `.design-env/decisions.json` 저장과 동시에 전체 디자인 환경이 컴파일됩니다. 프로젝트 세션 없이 독립 `.dwcanvas` 문서를 열거나 새로 그릴 수도 있습니다.

### Mac에서 코드 온 디맨드와 실시간 뷰 사용하기

Design Studio 0.3.0은 Mac과 iPhone에서 [Swiftal 0.16.0](https://github.com/oozoofrog/Swiftal/releases/tag/v0.16.0)의 SwiftalPreview를 사용합니다. Xcode가 이 버전을 자동으로 가져옵니다. 아래 절차는 Mac 앱에 컴파일용 모듈과 XPC 서비스를 넣고 동작을 확인합니다. 마지막 등록 명령에는 신뢰하는 프로젝트와 시연 코드만 지정하세요.

```sh
tools=Apps/DesignWorkbenchStudio/Tools
project=/absolute/path/to/Cydeck
work="$(mktemp -d)"
xcodebuild -project Apps/DesignWorkbenchStudio/DesignWorkbenchStudio.xcodeproj \
  -scheme DesignWorkbenchStudio -derivedDataPath "$work/dd" \
  -destination 'platform=macOS,arch=arm64' -configuration Release CODE_SIGN_IDENTITY=- build
swiftal="$work/dd/SourcePackages/checkouts/Swiftal"
products="$work/dd/Build/Products/Release"
"$tools/package-preview.sh" "$products"
"$tools/check-preview-exchange.sh" "$products" examples/previews/LocalView.swift
"$tools/register-preview.sh" "$products/DesignWorkbenchStudio.app" "$products" \
  "$project" "$PWD/examples/previews/Cydeck"
```

**앱 시연 → 코드 열기**에서 1 MiB 이하의 UTF-8 Swift 파일을 불러옵니다. 파일 열기, 리디렉션 없는 HTTPS, 상대방과 직접 연결, 같은 Mac의 XPC, 암호화한 텍스트를 지원합니다. 텍스트는 줄 순서가 달라지거나 일부가 중복돼도 복원할 수 있습니다. 원문 복원 키는 별도의 신뢰하는 경로로 전달하세요. 앱 전용 XPC 서비스는 암호문 한 건을 메모리에 최대 2분간 보관하며 한 번만 읽을 수 있습니다.

받은 Swift 소스는 원문을 확인하고 실행을 승인해야 컴파일됩니다. 실행된 코드는 Studio와 같은 권한을 가지므로 출처와 내용을 모두 확인하세요. [단일 파일 예시](examples/previews/LocalView.swift)의 진입점은 `@MainActor func makePreview() throws -> NSViewController`입니다. 등록한 로컬 프로젝트는 호스트와 빌드 결과의 해시가 일치할 때 자동으로 열립니다. Studio, Xcode, 프로젝트나 시연 코드가 바뀌면 **프로젝트 갱신**으로 다시 컴파일하세요. 화면을 닫으면 렌더링 자원을 반환하고, 로드된 Swift 코드의 메모리는 Studio를 종료할 때 반환합니다.

**실시간 뷰** 메뉴에서 선택한 Swiftal 뷰 하나를 공유하거나 상대 화면을 연결합니다. 앱을 독립 실행하려면 `"$tools/prepare-live-app.py" "$project" "$swiftal" CydeckMenu "$work/developer-app"`으로 만든 복사본을 앱의 로컬 빌드 절차로 빌드합니다. 이 도구는 main.swift를 쓰는 SwiftPM 앱에 적용합니다. 개발용 복사본에만 추가되는 메뉴 막대의 **Swiftal 뷰 공유**에서 창을 선택하고 조작을 허용하세요. 상대방의 포인터 이동, 클릭, 드래그, 스크롤이 실제로 그 뷰에 반영됩니다. 주소와 포트, 초대 키를 상대방에게 안전하게 전달하세요. 직접 연결은 TCP로 서로 도달할 수 있는 환경에서 작동합니다. 포트를 자동 개방하거나 중계 서버를 설정하지 않습니다. 초대는 2분, 연결은 최대 15분간 유효합니다. 공유 메뉴나 Studio에서 언제든 중지할 수 있습니다.

이미 RemoteSudo에 등록한 iPhone을 사용한다면 [원격 페어링과 실시간 조작 안내](Apps/DesignWorkbenchStudio/REMOTE-PAIRING.md)를 참고하세요. Cydeck 개발용 복사본을 만들 때 위 명령에 `--cydeck-relay`를 추가합니다. 두 기기의 6자리 숫자를 대조하고 조작을 승인한 뒤 Design Studio로 돌아오면 실시간 화면이 열립니다.

### iPhone에서 Mac의 뷰 조작하기

같은 Xcode 프로젝트의 **DesignWorkbenchStudio-iOS** 스킴을 선택하고 개발 팀을 지정해 iPhone에 설치합니다. Swift 소스의 컴파일과 실행은 Mac이 담당합니다. iPhone은 Mac에서 선택한 뷰를 표시하고 터치 입력을 돌려보냅니다.

1. Mac의 **앱 시연 → 실시간 뷰 → 실시간 뷰 공유**에서 조작을 허용합니다. 독립 실행 중인 개발용 앱에서는 **Swiftal 뷰 공유 → 원하는 뷰 → 이 뷰 공유 및 조작 허용**을 누른 뒤 메뉴를 다시 엽니다. iPhone에서 접근할 수 있는 Mac 주소를 선택하고 공유한 뷰를 화면에 유지합니다.
2. iPhone의 Design Studio에서 **실시간 뷰 → 초대 QR 코드 스캔**으로 초대를 읽습니다. 주소를 확인하고 **연결**을 누릅니다. 카메라를 사용할 수 없다면 주소와 포트, 일회용 초대 키를 직접 입력합니다. 기존 프로젝트 페어링은 필요 없습니다.
3. 탭하면 클릭하고 한 손가락으로 쓸면 스크롤합니다. 0.4초 이상 길게 누른 뒤 움직이면 드래그합니다. **연결 해제**를 누르거나 앱을 백그라운드로 보내면 연결이 종료됩니다. 다시 연결하려면 Mac에서 새 초대를 만듭니다.

초대 QR 코드에는 조작 권한을 주는 일회용 키가 들어 있습니다. 신뢰하는 기기에서만 스캔하세요.

---

## 비디자이너 공동 설계 워크플로 (4-Phase Co-Design Flow)

자세한 진행 규칙은 [SKILL.md](skills/design-workbench/SKILL.md)를 참고하세요.

1. **Phase 1 — 일상 언어 인터뷰 (Plain-Language Intake)**  
   에이전트가 기존 코드베이스를 먼저 확인한 뒤, 디자인 전문 용어 없이 4–5가지 질문(30초 목표, 대상 플랫폼, 닮고 싶은 사물/공간, 실제 문구·긴 문자열·빈 상태·오류 상태)으로 요구사항을 정리합니다. 일상 표현과 토큰 축의 매핑은 [plain-language-interview.md](skills/design-workbench/references/plain-language-interview.md)를 따릅니다.
2. **Phase 2 — 실제 문구 기반 2–3개 대조 후보 생성**  
   Lorem Ipsum 없이 실제 서비스 문구로 `.design-env/session.json`을 작성합니다. 1세대 보라 SaaS 그라데이션(`#6366F1`/`#8B5CF6`)이나 2세대 베이지(`#F4F1EA`)+테라코타(`#D97757`) 클리셰를 기본값으로 쓰지 않으며, `3d` 플랫폼이 포함되면 [3d-design-contract.md](skills/design-workbench/references/3d-design-contract.md) 계약을 준수합니다.
3. **Phase 3 — 네이티브 Design Studio 실시간 비교 · 벡터 캔버스 편집**  
   `design-workbench open --project <dir> [--draft <path>]` (`review` / `studio` 별칭 지원)를 실행하면 **내부 localhost HTTP 서버 없이** Mac **Design Studio**(`LocalWorkspaceEngine`)가 `.design-env/` 파일을 직접 읽고, 1회 페어링된 iPhone/iPad와 프로젝트를 동기화합니다. Specimen, Draft HTML, SceneKit 3D 뷰와 함께 기본 탑재된 **Canvas** 무대에서 무한 확대·축소, 스마트 스냅 가이드, Frame/Auto Layout(Hug·Fill·Wrap), Bezier 펜·프리핸드, CSG Boolean 연산, 컴포넌트 마스터/인스턴스 오버라이드, 디자인 토큰 라이브 바인딩, SVG/PNG/PDF/SwiftUI/CSS 내보내기를 네이티브로 수행합니다. 결정 막대는 네 가지 결과를 제공합니다.
   - **수정 요청** → `.design-env/feedback.json` (다음 라운드)
   - **승인 · 확정** → `.design-env/decisions.json` + 전체 컴파일
   - **반려** → `decision: "reject"` 기록, **보류** → 검토를 열어 둔 채 유지
4. **Phase 4 — 검증 및 후속 에이전트 핸드오프**  
   `design-workbench sync-check`와 `design-workbench lint`로 드리프트와 하드 불변 조건을 검증합니다. 이후 기능 구현 에이전트는 [environment-handoff.md](skills/design-workbench/references/environment-handoff.md)에 따라 생성된 `.agents/skills/<slug>-design/SKILL.md`와 `.design-env/generated/` 토큰만 소비합니다.

---

## CLI 레퍼런스 (CLI Reference)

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

> CLI 표면은 `Packages/DesignWorkbench`가 소유합니다. 정확한 플래그는 `design-workbench --help`를 기준으로 합니다. 구형 로컬 HTTP 서버/터널 플래그(`--port`, `--token`, `--ttl`, `--wake`, `--transport`, `--remote`)는 제거되었습니다.

### 네이티브 아키텍처: 직접 파일 엔진 + 1회 Swiftail 페어링 + 피그마급 Canvas

- **로컬 HTTP 서버 제로 (`LocalWorkspaceEngine`)**: `Design Studio.app`(`Apps/DesignWorkbenchStudio`)은 `127.0.0.1` 리스닝 소켓 없이 `.design-env/`(`session.json`, `canvas.json`, `feedback.json`, `decisions.json`)와 원자적 `0600` 프로젝트 카탈로그(`projects.json`)를 인프로세스로 직접 읽고 씁니다.
- **1회 Swiftail Tailnet 페어링**: Hub는 [Swiftail](https://github.com/oozoofrog/Swiftail) `TailnetNode`(`Packages/DesignWorkbenchSwiftail` → `DesignWorkbenchSwiftailKit`)를 내장합니다. iPhone/iPad가 Mac의 `design-workbench://pair#...` QR을 한 번 스캔하면(포트 `4747`), 이후 모든 프로젝트와 캔버스 동기화가 Tailnet 포트 `4748`로 `LocalWorkspaceEngine`에 직접 전달됩니다.
- **피그마급 네이티브 Canvas (`CanvasCore` + `CanvasUI` + `.dwcanvas`)**: `.design-env/canvas.json`(디자인 토큰/다이얼 라이브 바인딩 및 Mac↔iPad 실시간 동기화)과 독립 `.dwcanvas` 문서를 모두 지원하며, SwiftUI `Canvas` + CoreGraphics/CoreText 기반 렌더링과 SVG·PNG(`@1x/@2x/@3x`)·벡터 PDF·SwiftUI·CSS/HTML 내보내기를 제공합니다.
- **시안 마운트 (`--draft` / `session.drafts`)**: 프로젝트 내부 HTML 시안 또는 정적 번들을 네이티브 시안 탭(`LocalWorkspaceEngine`과 Tailnet 백엔드의 샌드박스 `dw-draft://` 스킴)에서 렌더링합니다. 프로젝트 외부 경로·심볼릭 링크 탈출은 차단됩니다.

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
| `.design-env/canvas.json` | 선택적 피그마급 벡터 캔버스 문서 (`Canvas` 탭 또는 `canvas init` 생성) |
| `.design-env/generated/canvas/*` | `.design-env/canvas.json`에서 컴파일된 SVG, SwiftUI(`GeneratedCanvasView.swift`), HTML/CSS |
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
