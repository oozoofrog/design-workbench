# Plain-Language Interview Mapping

Translate everyday non-designer phrases directly into `SessionSpec` candidate `layoutProfile`, palettes, typography, and `defaultDials` / `default3D` values.

## Spatial & Structural Posture → `layoutProfile` Map

| User says (Everyday Korean / English) | `layoutProfile` Fields | Structural Contrast Principle |
| --- | --- | --- |
| "한 번에 한 작업에 집중", "글 읽듯 차분하게" | `navigation: "inline-switcher"` or `"top-tabs"`, `contentLayout: "single-column"`, `viewportFocus: "editorial-index"`, `surfaceTreatment: "tonal-flat"` | Narrow reading measure, generous whitespace, tonal separation instead of dense grids |
| "목록·작업·속성을 한 화면에 나란히", "작업대처럼" | `navigation: "sidebar-rail"` or `"split-master-detail"`, `contentLayout: "master-detail"`, `viewportFocus: "immediate-workspace"`, `surfaceTreatment: "hairline-grid"` or `"inset-grouped"` | Persistent left rail + simultaneous master/detail pane so switching items never loses context |
| "수치·상태를 첫 화면에서 한눈에" | `navigation: "top-tabs"`, `contentLayout: "bento-metrics"`, `viewportFocus: "metrics-dashboard"`, `surfaceTreatment: "elevated-cards"` | Lead with primary KPI/status tiles above the fold before secondary lists |
| "데이터/목록을 빠르게 훑고 편집" | `navigation: "sidebar-rail"`, `contentLayout: "dense-table"`, `viewportFocus: "immediate-workspace"`, `surfaceTreatment: "hairline-grid"` | Monospaced tabular alignment, crisp 1px dividers, minimal chrome overhead |
| "작업물/뷰포트가 화면 절반 이상을 차지" | `navigation: "floating-toolbar"`, `contentLayout: "canvas-stage"`, `viewportFocus: "canvas-first"`, `surfaceTreatment: "elevated-cards"` | Dominant central stage with floating capsule controls and docked overlays |

## 2D Everyday Phrase → Token Axis Map

| User says (Everyday Korean / English) | Primary Dials (`0..100`) | Palette & Typography Translation |
| --- | --- | --- |
| "답답하지 않게", "숨 쉴 공간이 있었으면" | `density: 25–40`, `borderClarity: 35–55` | Higher `panelPadding` & `rowGap`; tonal surface contrast instead of heavy grid boxes |
| "도구처럼 빠르게", "한눈에 많이 보이게" | `density: 65–80`, `motion: 10–25`, `borderClarity: 75–90` | Compact spacing, tabular monospaced numbers, crisp 1px hairlines, fast 70–130ms transitions |
| "종이책처럼 차분하게", "오래 봐도 눈이 안 아프게" | `warmth: 58–72`, `borderClarity: 40–55`, `roundness: 25–45` | Muted mineral/stone canvas (avoid `#F4F1EA` + `#D97757` cliché), restrained serif or humanist sans, single dark botanical/ink accent |
| "장난감 같지 않게", "전문가 장비처럼" | `roundness: 10–28`, `borderClarity: 70–85`, `motion: 15–30` | Crisp corners (`2–5px`), high-contrast neutral aluminum/slate surfaces, single functional signal accent |
| "친근하지만 가볍지 않게" | `roundness: 45–60`, `warmth: 52–65`, `motion: 45–60` | Balanced radius (`6–9px`), subtle spring physics (`damping 0.78–0.85`), readable body size (`15px`) |
| "긴 파일명/데이터가 많아요" | `density: 55–70` | Put the real longest string into `realContent.longStringSample`; verify `overflow-wrap: anywhere` and monospaced metadata alignment |

## 3D Everyday Phrase → 3D Dial Map

| User says | 3D Dials | Physical Reference |
| --- | --- | --- |
| "3D가 무겁지 않게", "배터리 덜 먹게" | `motionBudget: "static-low-power"` | `idleFps: 0`, render on drag/interaction only, `maxDrawCalls <= 32`, `maxTriangles <= 45000` |
| "실물 하드웨어/제품 사진처럼" | `lightingMood: "studio-softbox"`, `materialFeel: "brushed-metal"` or `"matte-ceramic"`, `cameraPerspective: "product-hero"` | Soft key light (1 shadow caster), cool fill, gentle rim; physically plausible roughness/metalness |
| "설계 도면/계측 모델처럼" | `lightingMood: "high-key-minimal"`, `materialFeel: "cad-clay-wire"`, `cameraPerspective: "isometric-precision"` | Orthographic projection, measurement ground grid, crisp wireframe edges |
| "공간감 있게 보이지만 게임처럼 번쩍이지 않게" | `lightingMood: "natural-daylight"`, `cameraPerspective: "spatial-perspective"`, `materialFeel: "matte-ceramic"` | Real daylight ratios, subtle distance fog, emissive capped `<= 0.35` |

## Good Interview Questions (No Jargon)
1. "처음 들어온 사람이 30초 안에 꼭 끝내야 하는 행동 한 가지는 무엇인가요?"
2. "웹, macOS/iOS 앱, 3D 화면 중 어디서 쓰나요?"
3. "화면 배치는 한 번에 한 작업에 집중하는 쪽이 맞나요, 아니면 목록·작업 영역·속성 패널을 한 화면에 나란히 보는 쪽이 맞나요?"
4. "앱을 열었을 때 첫 화면에서 바로 편집·조작에 들어가야 하나요, 요약 수치·상태부터 봐야 하나요, 아니면 목록·피드를 탐색해야 하나요?"
5. "이 제품이 실제 물건이나 공간이라면 무엇에 가장 가까웠으면 하나요? (예: 브라운 계측기, 독립서점, 항공 관제 콘솔, 녹음실 작업대)"
6. "실제로 화면에 들어갈 버튼 문구, 아주 긴 제목/파일명, 데이터가 비어 있을 때와 오류가 났을 때 문구를 하나씩 알려주세요."
7. "반대로 '이런 느낌만은 피하고 싶다'는 요소가 있나요?"
