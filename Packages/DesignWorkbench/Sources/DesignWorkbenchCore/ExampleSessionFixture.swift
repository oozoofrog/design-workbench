import Foundation

/// Bundled copy of `examples/audio-synth-session.json` (byte-identical; verified by tests).
public enum ExampleSessionFixture {
    /// Exact file contents, including the trailing newline.
    public static let audioSynthSessionJSON: String = #"""
{
  "version": 1,
  "round": 1,
  "project": {
    "name": "Harmonic Field Studio",
    "slug": "harmonic-field",
    "oneLiner": "30초 안에 공간 오디오 신시사이저 패치를 조합하고 3D 음장 반사 경로를 즉시 들어보는 멀티플랫폼 사운드 도구",
    "audience": "인디 음악 프로듀서, 사운드 디자이너, 공간 오디오 엔지니어",
    "platforms": ["web", "apple", "3d"],
    "references": [
      "브라운(Braun) 계측기나 Teenage Engineering 하드웨어처럼 눈금이 정확하고 불필요한 장식이 없는 감각",
      "Logic Pro / macOS 네이티브 도구처럼 장시간 작업해도 눈이 피로하지 않은 밀도",
      "3D 음장 뷰포트가 게임처럼 번쩍이지 않고 물리 계측 모델처럼 신뢰감 있게 보일 것"
    ],
    "constraints": [
      "긴 패치 이름과 한국어/영어 혼용 파라미터가 잘리지 않고 읽기 쉬울 것",
      "macOS Dynamic Type 및 Reduce Motion 설정을 100% 존중할 것",
      "3D 씬은 유휴 상태에서 GPU를 점유하지 않고 조작 시에만 60fps로 반응할 것"
    ]
  },
  "realContent": {
    "appTitle": "Harmonic Field",
    "primaryAction": "오디오 엔진 바운스",
    "secondaryAction": "스냅샷 비교",
    "navItems": ["패치 랙", "3D 음장 스테이지", "모듈레이션 매트릭스", "프리셋 라이브러리"],
    "metrics": [
      { "label": "DSP 지연 시간", "value": "2.4 ms", "delta": "48 kHz / 128 smp" },
      { "label": "활성 음원 노드", "value": "6 / 16", "delta": "CPU 14%" },
      { "label": "공간 잔향 RT60", "value": "1.38 s", "delta": "Wood Hall" }
    ],
    "workspaceTitle": "활성 오실레이터 및 공간 리플렉션",
    "workspaceItems": [
      {
        "title": "OSC-A · 아날로그 톱니파 리드",
        "subtitle": "Detune +7¢ · Low-Pass 2.8 kHz · Azimuth -34°",
        "status": "활성",
        "meta": "-6.2 dBFS"
      },
      {
        "title": "FIELD-02 · 천장 초기 반사체 (Cedar Panel)",
        "subtitle": "Absorption 0.34 · Distance 3.2m · Diffusion 62%",
        "status": "실시간 추적",
        "meta": "12.4 ms"
      },
      {
        "title": "MOD-LFO · 필터 컷오프 드리프트",
        "subtitle": "Rate 0.18 Hz · Depth 14% · Sync Free",
        "status": "바이패스",
        "meta": "대기"
      }
    ],
    "longStringSample": "[LIVE_2026_FINAL] 서울_아현동_목재홀_공간음장_아날로그신스_멀티채널_바운스_v14_revised_final.hfpatch",
    "emptyState": {
      "title": "아직 배치된 3D 음원이 없습니다",
      "body": "오실레이터 모듈을 추가하거나 기본 스테레오 캘리브레이션 패치를 불러와 공간 반사를 측정하세요.",
      "action": "기본 캘리브레이션 패치 불러오기"
    },
    "errorState": {
      "title": "CoreAudio 인터페이스 연결이 끊어졌습니다",
      "body": "외장 DAC(MOTU M4) 응답이 3초간 없습니다. 내장 출력으로 안전하게 전환하거나 장치를 다시 스캔하세요.",
      "retryLabel": "오디오 장치 다시 스캔"
    },
    "sceneSubject": {
      "name": "HF-01 4-Voice Spatial Hardware Synth",
      "caption": "실물 알루미늄/세라믹 섀시 위에 로터리 노브와 음장 웨이브가이드가 올라간 계측 프리뷰",
      "presetKind": "hardware-synth"
    }
  },
  "candidates": [
    {
      "id": "braun-acoustic-lab",
      "name": "브라운 계측 스튜디오",
      "tagline": "무광 알루미늄과 정밀 눈금선 중심의 산업 계측 미학",
      "rationale": "장시간 음향 파라미터를 조정할 때 눈의 피로를 줄이고, 신호 오렌지 한 가지 색만 활성 노브와 피크 경고에 집중시켜 시각적 우선순위를 명확하게 만듭니다.",
      "referenceMetaphor": "1960년대 브라운 오디오 기기 + 실험실 오실로스코프 패널",
      "palette": {
        "light": {
          "canvas": "#ECEEEB",
          "surface": "#F6F7F5",
          "surfaceElevated": "#FFFFFF",
          "textPrimary": "#17191A",
          "textSecondary": "#545B61",
          "border": "#CFD4CE",
          "borderStrong": "#8E968F",
          "accent": "#C84B11",
          "accentForeground": "#FFFFFF",
          "danger": "#B91C1C",
          "success": "#1F7A4C",
          "warning": "#A16207"
        },
        "dark": {
          "canvas": "#151718",
          "surface": "#1D2022",
          "surfaceElevated": "#262A2D",
          "textPrimary": "#F1F3F2",
          "textSecondary": "#9BA3A9",
          "border": "#31363A",
          "borderStrong": "#5A6269",
          "accent": "#E8652B",
          "accentForeground": "#111213",
          "danger": "#F87171",
          "success": "#4ADE80",
          "warning": "#FBBF24"
        }
      },
      "typography": {
        "displayFont": "'Space Grotesk', 'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
        "bodyFont": "'Pretendard Variable', -apple-system, BlinkMacSystemFont, 'Segoe UI', sans-serif",
        "monoFont": "'JetBrains Mono', ui-monospace, 'SF Mono', Menlo, monospace",
        "appleFontDesign": "default",
        "baseSizePx": 14,
        "scaleRatio": 1.2
      },
      "defaultDials": {
        "density": 62,
        "warmth": 42,
        "borderClarity": 78,
        "roundness": 24,
        "motion": 25
      },
      "default3D": {
        "lightingMood": "studio-softbox",
        "materialFeel": "brushed-metal",
        "cameraPerspective": "product-hero",
        "motionBudget": "interactive-60fps-fallback",
        "baseMaterialColor": "#D5D9D6",
        "accentMaterialColor": "#C84B11",
        "backdropLight": "#E5E8E4",
        "backdropDark": "#141618"
      },
      "appleNotes": "macOS 3단 SplitView + 고정폭 모노스페이스 dB/Hz 미터. 윈도우 툴바는 네이티브 통합 스타일 사용.",
      "sceneNotes": "브러시드 알루미늄 섀시와 무광 다크 노브 대비. 유휴 시 0 FPS 정지, 드래그 시에만 60 FPS 오비트."
    },
    {
      "id": "cobalt-cad-console",
      "name": "코발트 CAD 어쿠스틱",
      "tagline": "설계 도면처럼 명료한 청회색 그리드와 아이소메트릭 3D 뷰",
      "rationale": "3D 공간 음장 좌표를 설계 도면처럼 다루는 엔지니어를 위해 직각 윤곽선과 아이소메트릭 원근을 결합해 거리·각도 왜곡을 없앱니다.",
      "referenceMetaphor": "건축 음향 CAD 워크스테이션 + 스위스 철도 시간표",
      "palette": {
        "light": {
          "canvas": "#F2F5F8",
          "surface": "#FAFCFE",
          "surfaceElevated": "#FFFFFF",
          "textPrimary": "#0F172A",
          "textSecondary": "#475569",
          "border": "#CBD5E1",
          "borderStrong": "#64748B",
          "accent": "#1D4ED8",
          "accentForeground": "#FFFFFF",
          "danger": "#DC2626",
          "success": "#047857",
          "warning": "#B45309"
        },
        "dark": {
          "canvas": "#0B111B",
          "surface": "#121A27",
          "surfaceElevated": "#1A2537",
          "textPrimary": "#F1F5F9",
          "textSecondary": "#94A3B8",
          "border": "#243247",
          "borderStrong": "#475C7A",
          "accent": "#60A5FA",
          "accentForeground": "#09111E",
          "danger": "#F87171",
          "success": "#34D399",
          "warning": "#FBBF24"
        }
      },
      "typography": {
        "displayFont": "'IBM Plex Sans', 'Pretendard Variable', -apple-system, sans-serif",
        "bodyFont": "'IBM Plex Sans', 'Pretendard Variable', -apple-system, sans-serif",
        "monoFont": "'IBM Plex Mono', ui-monospace, 'SF Mono', monospace",
        "appleFontDesign": "monospaced",
        "baseSizePx": 14,
        "scaleRatio": 1.18
      },
      "defaultDials": {
        "density": 74,
        "warmth": 18,
        "borderClarity": 90,
        "roundness": 8,
        "motion": 12
      },
      "default3D": {
        "lightingMood": "high-key-minimal",
        "materialFeel": "cad-clay-wire",
        "cameraPerspective": "isometric-precision",
        "motionBudget": "static-low-power",
        "baseMaterialColor": "#DCE4EE",
        "accentMaterialColor": "#1D4ED8",
        "backdropLight": "#EEF2F7",
        "backdropDark": "#0B111B"
      },
      "appleNotes": "명확한 1pt 구분선과 인스펙터 패널. 모노스페이스 수치 정렬(tabular-nums) 강제.",
      "sceneNotes": "직교(Orthographic) 아이소메트릭 투영 + 바닥 측정 그리드 + CAD 와이어 오버레이."
    },
    {
      "id": "ceramic-chamber-warm",
      "name": "세라믹 체임버 룸",
      "tagline": "차분한 스톤·에버그린 톤과 무광 세라믹 촉감의 악기 작업실",
      "rationale": "차가운 계측기 대신 실제 어쿠스틱 목재/세라믹 악기를 다루는 느낌을 원하는 뮤지션을 위해 넉넉한 여백과 부드러운 표면 대비를 제공합니다.",
      "referenceMetaphor": "무광 도자기 악기 표면 + 북유럽 녹음실 어쿠스틱 배플",
      "palette": {
        "light": {
          "canvas": "#EFEFE9",
          "surface": "#F8F8F4",
          "surfaceElevated": "#FFFFFF",
          "textPrimary": "#1C211E",
          "textSecondary": "#555E58",
          "border": "#D5D9D1",
          "borderStrong": "#8E9990",
          "accent": "#1E6B52",
          "accentForeground": "#FFFFFF",
          "danger": "#B42318",
          "success": "#157347",
          "warning": "#9A6700"
        },
        "dark": {
          "canvas": "#141816",
          "surface": "#1C221F",
          "surfaceElevated": "#252D29",
          "textPrimary": "#EEF2EE",
          "textSecondary": "#9BA8A0",
          "border": "#2E3833",
          "borderStrong": "#55665D",
          "accent": "#43B58F",
          "accentForeground": "#0B1612",
          "danger": "#F97066",
          "success": "#4ADE80",
          "warning": "#FACC15"
        }
      },
      "typography": {
        "displayFont": "'Instrument Serif', 'Noto Serif KR', Georgia, serif",
        "bodyFont": "'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
        "monoFont": "'SF Mono', ui-monospace, Menlo, monospace",
        "appleFontDesign": "rounded",
        "baseSizePx": 15,
        "scaleRatio": 1.24
      },
      "defaultDials": {
        "density": 36,
        "warmth": 68,
        "borderClarity": 48,
        "roundness": 58,
        "motion": 62
      },
      "default3D": {
        "lightingMood": "natural-daylight",
        "materialFeel": "matte-ceramic",
        "cameraPerspective": "spatial-perspective",
        "motionBudget": "interactive-60fps-fallback",
        "baseMaterialColor": "#E3E5DC",
        "accentMaterialColor": "#1E6B52",
        "backdropLight": "#E8EAE2",
        "backdropDark": "#131715"
      },
      "appleNotes": "부드러운 코너와 넉넉한 섹션 여백, Rounded Font.Design과 자연스러운 스프링 트랜지션.",
      "sceneNotes": "자연광 기반 매트 세라믹 셰이딩과 공간 원근 카메라, 저부하 안개 깊이로 음장 거리감 표현."
    }
  ]
}

"""#

    public static var audioSynthSession: SessionSpec {
        get throws {
            switch SchemaValidator.validateSessionSpec(try DWJSON.parse(audioSynthSessionJSON)) {
            case .success(let s): return s
            case .failure(let f): throw DesignWorkbenchError("Bundled example session is invalid:\n\(f.description)")
            }
        }
    }

    /// `toSlug` parity with `src/cli.ts`.
    public static func toSlug(_ name: String) -> String {
        var out = ""
        var pendingDash = false
        for scalar in name.lowercased().unicodeScalars {
            let isAlnum = ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar)
            if isAlnum {
                if pendingDash && !out.isEmpty { out.append("-") }
                pendingDash = false
                out.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        return out.isEmpty ? "my-product" : out
    }

    /// Starter session written by `design-workbench init` (Korean copy identical to `src/cli.ts`).
    public static func buildStarterSession(projectDir: String) -> SessionSpec {
        let base = DWPath.basename(DWPath.resolve(projectDir))
        let folderName = base.isEmpty ? "My Service" : base
        let slug = toSlug(folderName)

        let crisp = CandidateDirection(
            id: "crisp-workbench",
            name: "정밀 작업대",
            tagline: "명확한 구분선과 차분한 슬레이트 기반의 실무 중심 톤",
            rationale: "정보를 빠르게 훑고 실행해야 하는 도구형 서비스에 높은 판독성을 제공합니다.",
            referenceMetaphor: "정돈된 계측기 패널과 인쇄 매뉴얼",
            palette: CandidatePalette(
                light: SemanticColorScheme(
                    canvas: "#F3F5F7", surface: "#FFFFFF", surfaceElevated: "#FFFFFF", textPrimary: "#11161C",
                    textSecondary: "#4B5563", border: "#D4DAE2", borderStrong: "#8A95A5", accent: "#1B4FD8",
                    accentForeground: "#FFFFFF", danger: "#B91C1C", success: "#15803D", warning: "#A16207"),
                dark: SemanticColorScheme(
                    canvas: "#0F1318", surface: "#171D25", surfaceElevated: "#1F2833", textPrimary: "#F1F5F9",
                    textSecondary: "#94A3B8", border: "#293444", borderStrong: "#4E6078", accent: "#60A5FA",
                    accentForeground: "#0A1220", danger: "#F87171", success: "#4ADE80", warning: "#FBBF24")),
            typography: TypographySpec(
                displayFont: "'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
                bodyFont: "'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
                monoFont: "'JetBrains Mono', ui-monospace, 'SF Mono', monospace",
                appleFontDesign: .default, baseSizePx: 14, scaleRatio: 1.2),
            defaultDials: DialSettings(density: 64, warmth: 25, borderClarity: 80, roundness: 20, motion: 20),
            layoutProfile: LayoutProfile(
                navigation: .sidebarRail,
                surfaceTreatment: .hairlineGrid,
                contentLayout: .denseTable,
                viewportFocus: .immediateWorkspace
            ))

        let calm = CandidateDirection(
            id: "calm-editorial-stone",
            name: "차분한 스톤 페이퍼",
            tagline: "넉넉한 여백과 딥 그린 포인트의 읽기 중심 톤",
            rationale: "장시간 읽고 판단하는 서비스에서 시각적 피로를 낮추고 차분한 집중감을 유지합니다.",
            referenceMetaphor: "두꺼운 도록 종이와 단정한 북디자인",
            palette: CandidatePalette(
                light: SemanticColorScheme(
                    canvas: "#EFEFE9", surface: "#F8F8F4", surfaceElevated: "#FFFFFF", textPrimary: "#1B201D",
                    textSecondary: "#525B56", border: "#D5D9D1", borderStrong: "#8D9790", accent: "#1E6B52",
                    accentForeground: "#FFFFFF", danger: "#B42318", success: "#157347", warning: "#9A6700"),
                dark: SemanticColorScheme(
                    canvas: "#141816", surface: "#1C221F", surfaceElevated: "#262E2A", textPrimary: "#EEF2EE",
                    textSecondary: "#9BA8A0", border: "#2E3833", borderStrong: "#54655C", accent: "#43B58F",
                    accentForeground: "#0B1612", danger: "#F97066", success: "#4ADE80", warning: "#FACC15")),
            typography: TypographySpec(
                displayFont: "'Noto Serif KR', Georgia, serif",
                bodyFont: "'Pretendard Variable', -apple-system, BlinkMacSystemFont, sans-serif",
                monoFont: "'SF Mono', ui-monospace, Menlo, monospace",
                appleFontDesign: .serif, baseSizePx: 15, scaleRatio: 1.24),
            defaultDials: DialSettings(density: 36, warmth: 62, borderClarity: 48, roundness: 46, motion: 45),
            layoutProfile: LayoutProfile(
                navigation: .topTabs,
                surfaceTreatment: .tonalFlat,
                contentLayout: .singleColumn,
                viewportFocus: .editorialIndex
            ))

        return SessionSpec(
            version: 1,
            round: 1,
            project: SessionProjectInfo(
                name: folderName,
                slug: slug,
                oneLiner: "30초 안에 핵심 작업을 끝낼 수 있도록 돕는 맞춤형 제품 워크스페이스",
                audience: "실무 사용자",
                platforms: [.web],
                references: ["불필요한 장식 없이 도구 본연의 기능에 집중하는 단정한 작업대"],
                constraints: [
                    "긴 제목과 데이터 문자열이 깨지지 않고 읽기 쉬울 것",
                    "라이트/다크 모드 및 Reduce Motion 설정을 모두 지원할 것",
                ]),
            realContent: RealServiceContent(
                appTitle: folderName,
                primaryAction: "새 항목 저장",
                secondaryAction: "변경 비교",
                navItems: ["작업 보드", "최근 기록", "설정"],
                metrics: [
                    ServiceMetric(label: "처리 대기", value: "4건", delta: "오늘 기준"),
                    ServiceMetric(label: "평균 완료 시간", value: "18초", delta: "-12%"),
                    ServiceMetric(label: "동기화 상태", value: "정상", delta: "방금 전"),
                ],
                workspaceTitle: "현재 진행 중인 항목",
                workspaceItems: [
                    WorkspaceItem(
                        title: "핵심 워크플로 항목 A", subtitle: "실제 서비스 문구로 교체해 주세요", status: "진행 중",
                        meta: "2분 전"),
                    WorkspaceItem(
                        title: "핵심 워크플로 항목 B", subtitle: "상태와 메타데이터가 어떻게 배치되는지 확인합니다",
                        status: "완료", meta: "14분 전"),
                ],
                longStringSample: "아주_긴_실제_문서_제목_또는_파일명_2026_최종_검토본_v12_updated_by_team_member.json",
                emptyState: EmptyStateCopy(
                    title: "아직 등록된 항목이 없습니다", body: "첫 항목을 만들어 작업 흐름을 시작하세요.", action: "첫 항목 만들기"),
                errorState: ErrorStateCopy(
                    title: "데이터를 불러오지 못했습니다", body: "네트워크 연결을 확인한 뒤 다시 시도해 주세요.",
                    retryLabel: "다시 시도")),
            candidates: [crisp, calm])
    }
}
