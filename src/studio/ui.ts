export function renderStudioHtml(): string {
  return `<!doctype html>
<html lang="ko">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>design-workbench · Co-Design Studio</title>
  <style>
    :root {
      --studio-bg: #F5F5F2;
      --studio-surface: #FFFFFF;
      --studio-subtle: #EEEEE9;
      --studio-ink: #141517;
      --studio-muted: #596068;
      --studio-border: #D9DAD3;
      --studio-border-strong: #9DA199;
      --studio-accent: #1B4FD8;
      --studio-accent-ink: #FFFFFF;
      --studio-ok: #166534;
      --studio-ok-bg: #ECFDF3;
      --studio-err: #991B1B;
      --studio-err-bg: #FEF2F2;
      --font-ui: "Pretendard Variable", -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
      --font-mono: ui-monospace, "SF Mono", "JetBrains Mono", Menlo, monospace;
    }

    * { box-sizing: border-box; }

    html, body {
      margin: 0;
      padding: 0;
      background: var(--studio-bg);
      color: var(--studio-ink);
      font-family: var(--font-ui);
      font-size: 13px;
      line-height: 1.45;
      -webkit-font-smoothing: antialiased;
    }

    /* Top utility bar */
    .topbar {
      position: sticky;
      top: 0;
      z-index: 20;
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 16px;
      height: 52px;
      padding: 0 20px;
      background: var(--studio-surface);
      border-bottom: 1px solid var(--studio-border);
    }

    .brand-group {
      display: flex;
      align-items: center;
      gap: 12px;
      min-width: 0;
    }

    .brand-mark {
      font-family: var(--font-mono);
      font-size: 12px;
      font-weight: 700;
      letter-spacing: -0.02em;
      padding: 3px 7px;
      border: 1px solid var(--studio-ink);
      border-radius: 3px;
      white-space: nowrap;
    }

    .project-title {
      font-size: 14px;
      font-weight: 650;
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }

    .meta-pill {
      font-family: var(--font-mono);
      font-size: 11px;
      padding: 2px 7px;
      border: 1px solid var(--studio-border);
      background: var(--studio-subtle);
      color: var(--studio-muted);
      border-radius: 3px;
      white-space: nowrap;
    }

    .topbar-controls {
      display: flex;
      align-items: center;
      gap: 8px;
      flex-shrink: 0;
    }

    .seg-group {
      display: inline-flex;
      border: 1px solid var(--studio-border);
      border-radius: 4px;
      overflow: hidden;
      background: var(--studio-subtle);
    }

    .seg-btn {
      appearance: none;
      border: 0;
      background: transparent;
      color: var(--studio-muted);
      padding: 5px 10px;
      font: inherit;
      font-size: 12px;
      font-weight: 500;
      cursor: pointer;
      transition: background-color 120ms ease, color 120ms ease;
    }

    .seg-btn.active {
      background: var(--studio-surface);
      color: var(--studio-ink);
      font-weight: 650;
    }

    .toggle-btn {
      appearance: none;
      border: 1px solid var(--studio-border);
      background: var(--studio-surface);
      color: var(--studio-ink);
      border-radius: 4px;
      padding: 5px 10px;
      font: inherit;
      font-size: 12px;
      cursor: pointer;
    }

    .toggle-btn.active {
      border-color: var(--studio-accent);
      color: var(--studio-accent);
      background: #EFF4FF;
      font-weight: 600;
    }

    /* Main 2-column workbench */
    .workbench {
      display: grid;
      grid-template-columns: minmax(0, 1fr) 390px;
      min-height: calc(100vh - 52px);
    }

    .stage {
      padding: 18px 20px 28px;
      display: flex;
      flex-direction: column;
      gap: 16px;
      min-width: 0;
    }

    .inspector {
      background: var(--studio-surface);
      border-left: 1px solid var(--studio-border);
      padding: 14px 16px 20px;
      display: flex;
      flex-direction: column;
      gap: 12px;
    }

    .section-head {
      display: flex;
      align-items: baseline;
      justify-content: space-between;
      gap: 8px;
      margin-bottom: 6px;
    }

    .section-label {
      font-family: var(--font-mono);
      font-size: 11px;
      font-weight: 700;
      text-transform: uppercase;
      letter-spacing: 0.04em;
      color: var(--studio-muted);
    }

    .section-sub {
      font-size: 11px;
      color: var(--studio-muted);
    }

    /* Candidate selector row */
    .candidate-grid {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
      gap: 10px;
    }

    .candidate-card {
      text-align: left;
      appearance: none;
      width: 100%;
      padding: 12px 13px;
      background: var(--studio-surface);
      border: 1px solid var(--studio-border);
      border-radius: 5px;
      cursor: pointer;
      display: flex;
      flex-direction: column;
      gap: 6px;
      transition: border-color 120ms ease, background-color 120ms ease;
    }

    .candidate-card:hover {
      border-color: var(--studio-border-strong);
    }

    .candidate-card.selected {
      border-color: var(--studio-accent);
      box-shadow: inset 0 0 0 1px var(--studio-accent);
    }

    .swatch-strip {
      display: flex;
      height: 8px;
      border-radius: 2px;
      overflow: hidden;
      border: 1px solid rgba(0, 0, 0, 0.08);
    }

    .swatch-strip span { flex: 1; }

    .candidate-name {
      font-size: 13.5px;
      font-weight: 700;
      color: var(--studio-ink);
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 6px;
    }

    .candidate-tagline {
      font-size: 12px;
      color: var(--studio-muted);
    }

    .candidate-meta {
      font-size: 11px;
      color: var(--studio-muted);
      border-top: 1px solid var(--studio-subtle);
      padding-top: 6px;
      margin-top: 2px;
    }

    /* Specimen container */
    .specimen-grid {
      display: grid;
      grid-template-columns: minmax(0, 1.15fr) minmax(300px, 0.85fr);
      gap: 14px;
      align-items: start;
    }

    .specimen-grid.single-col {
      grid-template-columns: minmax(0, 1fr);
    }

    .specimen-frame {
      background: var(--studio-surface);
      border: 1px solid var(--studio-border);
      border-radius: 6px;
      overflow: hidden;
    }

    .specimen-bar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      padding: 7px 11px;
      border-bottom: 1px solid var(--studio-border);
      background: var(--studio-subtle);
      font-family: var(--font-mono);
      font-size: 10.5px;
      color: var(--studio-muted);
      white-space: nowrap;
      overflow: hidden;
    }

    .specimen-bar span:first-child {
      overflow: hidden;
      text-overflow: ellipsis;
    }

    /* Live Web Specimen (styled dynamically via inline CSS vars) */
    .live-web {
      background: var(--p-canvas);
      color: var(--p-text-primary);
      font-family: var(--p-font-body);
      padding: var(--p-panel-pad);
      display: flex;
      flex-direction: column;
      gap: var(--p-row-gap);
      transition: background-color var(--p-dur-base) var(--p-easing), color var(--p-dur-base) var(--p-easing);
    }

    .lw-header {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      padding-bottom: var(--p-space-sm);
      border-bottom: var(--p-border-w) solid var(--p-border);
      flex-wrap: wrap;
    }

    .lw-brand {
      font-family: var(--p-font-display);
      font-size: var(--p-text-headline);
      font-weight: 700;
      letter-spacing: -0.02em;
    }

    .lw-nav {
      display: flex;
      gap: var(--p-space-xs);
      flex-wrap: wrap;
    }

    .lw-nav-item {
      font-size: var(--p-text-caption);
      padding: 4px 8px;
      border-radius: var(--p-radius-sm);
      color: var(--p-text-secondary);
      border: var(--p-border-w) solid transparent;
    }

    .lw-nav-item.active {
      background: var(--p-surface-elevated);
      color: var(--p-text-primary);
      border-color: var(--p-border);
      font-weight: 600;
    }

    .lw-actions {
      display: flex;
      gap: 6px;
      flex-wrap: wrap;
    }

    .lw-btn {
      font-family: var(--p-font-body);
      font-size: var(--p-text-caption);
      font-weight: 600;
      padding: 6px 11px;
      border-radius: var(--p-radius-sm);
      border: var(--p-border-w) solid var(--p-border-strong);
      background: var(--p-surface);
      color: var(--p-text-primary);
      cursor: pointer;
      transition: transform var(--p-dur-fast) var(--p-easing), border-color var(--p-dur-fast) var(--p-easing);
    }

    .lw-btn.primary {
      background: var(--p-accent);
      color: var(--p-accent-fg);
      border-color: var(--p-accent);
    }

    .lw-btn:active {
      transform: translateY(1px);
    }

    .lw-metrics {
      display: grid;
      grid-template-columns: repeat(3, minmax(0, 1fr));
      gap: var(--p-space-sm);
    }

    .lw-metric {
      background: var(--p-surface);
      border: var(--p-border-w) solid var(--p-border);
      border-radius: var(--p-radius-md);
      padding: var(--p-space-sm) var(--p-space-md);
    }

    .lw-metric-label {
      font-size: var(--p-text-caption);
      color: var(--p-text-secondary);
    }

    .lw-metric-value {
      font-family: var(--p-font-mono);
      font-size: var(--p-text-title);
      font-weight: 700;
      margin-top: 2px;
      font-variant-numeric: tabular-nums;
    }

    .lw-metric-delta {
      font-family: var(--p-font-mono);
      font-size: 11px;
      color: var(--p-text-secondary);
      margin-top: 2px;
    }

    .lw-workspace {
      background: var(--p-surface);
      border: var(--p-border-w) solid var(--p-border);
      border-radius: var(--p-radius-md);
      overflow: hidden;
    }

    .lw-workspace-head {
      padding: var(--p-space-sm) var(--p-space-md);
      border-bottom: var(--p-border-w) solid var(--p-border);
      font-weight: 650;
      font-size: var(--p-text-callout);
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 8px;
    }

    .lw-row {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
      padding: var(--p-space-sm) var(--p-space-md);
      border-bottom: var(--p-border-w) solid var(--p-border);
    }

    .lw-row:last-child { border-bottom: 0; }

    .lw-row-title {
      font-size: var(--p-text-body);
      font-weight: 600;
    }

    .lw-row-sub {
      font-size: var(--p-text-caption);
      color: var(--p-text-secondary);
    }

    .lw-row-right {
      display: flex;
      align-items: center;
      gap: 8px;
      flex-shrink: 0;
      font-family: var(--p-font-mono);
      font-size: 11px;
    }

    .lw-status-dot {
      display: inline-block;
      width: 7px;
      height: 7px;
      border-radius: 999px;
      background: var(--p-success);
    }

    .lw-stress {
      background: var(--p-surface-elevated);
      border: var(--p-border-w) dashed var(--p-border-strong);
      border-radius: var(--p-radius-sm);
      padding: var(--p-space-sm) var(--p-space-md);
    }

    .lw-stress-label {
      font-family: var(--p-font-mono);
      font-size: 10.5px;
      color: var(--p-text-secondary);
      margin-bottom: 3px;
    }

    .lw-stress-text {
      font-family: var(--p-font-mono);
      font-size: 11.5px;
      overflow-wrap: anywhere;
      word-break: break-word;
    }

    .lw-states {
      display: grid;
      grid-template-columns: repeat(2, minmax(0, 1fr));
      gap: var(--p-space-sm);
    }

    .lw-state-box {
      background: var(--p-surface);
      border: var(--p-border-w) solid var(--p-border);
      border-radius: var(--p-radius-md);
      padding: var(--p-space-sm) var(--p-space-md);
      display: flex;
      flex-direction: column;
      gap: 4px;
    }

    .lw-state-box.error {
      border-color: var(--p-danger);
    }

    .lw-state-title {
      font-size: var(--p-text-caption);
      font-weight: 700;
    }

    .lw-state-box.error .lw-state-title {
      color: var(--p-danger);
    }

    .lw-state-body {
      font-size: 11.5px;
      color: var(--p-text-secondary);
    }

    /* Right column inside stage: 3D viewport + Apple HIG schematic */
    .side-specimens {
      display: flex;
      flex-direction: column;
      gap: 14px;
    }

    .canvas-wrap {
      position: relative;
      width: 100%;
      aspect-ratio: 16 / 11;
      background: #141618;
      cursor: grab;
      user-select: none;
    }

    .canvas-wrap:active { cursor: grabbing; }

    #scene3d {
      display: block;
      width: 100%;
      height: 100%;
    }

    .hud-3d {
      position: absolute;
      left: 10px;
      right: 10px;
      bottom: 8px;
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 8px;
      pointer-events: none;
    }

    .hud-chip {
      font-family: var(--font-mono);
      font-size: 10px;
      padding: 3px 7px;
      border-radius: 3px;
      background: rgba(16, 18, 22, 0.78);
      color: #EEF1F5;
      border: 1px solid rgba(255, 255, 255, 0.14);
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }

    .hud-btn {
      pointer-events: auto;
      appearance: none;
      font-family: var(--font-mono);
      font-size: 10px;
      padding: 3px 8px;
      border-radius: 3px;
      background: rgba(255, 255, 255, 0.92);
      color: #141517;
      border: 1px solid rgba(0, 0, 0, 0.16);
      cursor: pointer;
      white-space: nowrap;
      flex-shrink: 0;
    }

    .apple-window {
      background: var(--p-canvas);
      color: var(--p-text-primary);
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
    }

    .apple-titlebar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding: 8px 12px;
      border-bottom: 1px solid var(--p-border);
      background: var(--p-surface);
    }

    .traffic-lights {
      display: flex;
      gap: 6px;
    }

    .tl-dot {
      width: 10px;
      height: 10px;
      border-radius: 999px;
      border: 1px solid rgba(0, 0, 0, 0.15);
    }

    .apple-body {
      display: grid;
      grid-template-columns: 120px minmax(0, 1fr);
      min-height: 158px;
    }

    .apple-sidebar {
      padding: 10px 8px;
      border-right: 1px solid var(--p-border);
      background: var(--p-surface);
      display: flex;
      flex-direction: column;
      gap: 4px;
    }

    .apple-side-item {
      font-size: 11.5px;
      padding: 4px 7px;
      border-radius: var(--p-radius-sm);
      color: var(--p-text-secondary);
      white-space: nowrap;
      overflow: hidden;
      text-overflow: ellipsis;
    }

    .apple-side-item.active {
      background: var(--p-accent);
      color: var(--p-accent-fg);
      font-weight: 600;
    }

    .apple-detail {
      padding: 11px 12px;
      display: flex;
      flex-direction: column;
      gap: 8px;
    }

    /* Comparison mini strip */
    .compare-strip {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
      gap: 10px;
    }

    .mini-preview {
      border: 1px solid var(--studio-border);
      border-radius: 5px;
      padding: 10px 12px;
      cursor: pointer;
      display: flex;
      flex-direction: column;
      gap: 6px;
    }

    .mini-preview.selected {
      outline: 2px solid var(--studio-accent);
      outline-offset: -1px;
    }

    /* Inspector controls */
    .dial-list {
      display: flex;
      flex-direction: column;
      gap: 7px;
    }

    .dial-row {
      display: flex;
      flex-direction: column;
      gap: 2px;
    }

    .dial-top {
      display: flex;
      justify-content: space-between;
      align-items: baseline;
      gap: 8px;
    }

    .dial-name {
      font-size: 12.5px;
      font-weight: 650;
    }

    .dial-readout {
      font-family: var(--font-mono);
      font-size: 11px;
      color: var(--studio-muted);
    }

    .dial-ends {
      display: flex;
      justify-content: space-between;
      font-size: 10.5px;
      color: var(--studio-muted);
    }

    input[type="range"] {
      width: 100%;
      accent-color: var(--studio-accent);
      cursor: pointer;
    }

    .preset-group {
      display: flex;
      flex-direction: column;
      gap: 4px;
      margin-bottom: 7px;
    }

    .preset-label {
      font-size: 12px;
      font-weight: 650;
    }

    .chip-grid {
      display: flex;
      flex-wrap: wrap;
      gap: 6px;
    }

    .choice-chip {
      appearance: none;
      border: 1px solid var(--studio-border);
      background: var(--studio-bg);
      color: var(--studio-ink);
      border-radius: 4px;
      padding: 5px 8px;
      font: inherit;
      font-size: 11.5px;
      cursor: pointer;
    }

    .choice-chip.active {
      background: var(--studio-ink);
      color: #FFFFFF;
      border-color: var(--studio-ink);
      font-weight: 600;
    }

    .reject-chip {
      appearance: none;
      border: 1px solid var(--studio-border);
      background: var(--studio-surface);
      color: var(--studio-muted);
      border-radius: 4px;
      padding: 4px 8px;
      font: inherit;
      font-size: 11.5px;
      cursor: pointer;
    }

    .reject-chip.active {
      background: var(--studio-err-bg);
      border-color: #DC2626;
      color: var(--studio-err);
      font-weight: 600;
    }

    textarea {
      width: 100%;
      min-height: 56px;
      resize: vertical;
      border: 1px solid var(--studio-border);
      border-radius: 4px;
      padding: 7px 9px;
      font: inherit;
      font-size: 12px;
      color: var(--studio-ink);
      background: var(--studio-bg);
    }

    .action-stack {
      display: flex;
      flex-direction: column;
      gap: 8px;
      padding-top: 8px;
      border-top: 1px solid var(--studio-border);
    }

    .btn-primary {
      appearance: none;
      border: 1px solid var(--studio-accent);
      background: var(--studio-accent);
      color: var(--studio-accent-ink);
      border-radius: 5px;
      padding: 10px 12px;
      font: inherit;
      font-size: 13px;
      font-weight: 650;
      cursor: pointer;
    }

    .btn-secondary {
      appearance: none;
      border: 1px solid var(--studio-border-strong);
      background: var(--studio-surface);
      color: var(--studio-ink);
      border-radius: 5px;
      padding: 9px 12px;
      font: inherit;
      font-size: 12.5px;
      font-weight: 600;
      cursor: pointer;
    }

    .btn-danger {
      appearance: none;
      border: 1px solid #c62828;
      background: var(--studio-surface);
      color: #c62828;
      border-radius: 5px;
      padding: 9px 12px;
      font: inherit;
      font-size: 12.5px;
      font-weight: 600;
      cursor: pointer;
    }

    .btn-row {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 8px;
    }

    .status-box {
      display: none;
      padding: 10px 11px;
      border-radius: 5px;
      font-size: 12px;
      border: 1px solid var(--studio-border);
      white-space: pre-wrap;
      word-break: break-word;
    }

    .status-box.ok {
      display: block;
      background: var(--studio-ok-bg);
      border-color: #86EFAC;
      color: var(--studio-ok);
    }

    .status-box.err {
      display: block;
      background: var(--studio-err-bg);
      border-color: #FCA5A5;
      color: var(--studio-err);
    }

    /* Draft prototype stage */
    .view-bar {
      display: none;
      align-items: center;
      justify-content: space-between;
      flex-wrap: wrap;
      gap: 10px;
      padding: 10px 12px;
      background: var(--studio-surface);
      border: 1px solid var(--studio-border);
      border-radius: 6px;
    }

    .view-bar.visible {
      display: flex;
    }

    .draft-stage {
      display: none;
      flex-direction: column;
      gap: 10px;
    }

    .draft-stage.visible {
      display: flex;
    }

    .draft-toolbar {
      display: flex;
      align-items: center;
      justify-content: space-between;
      flex-wrap: wrap;
      gap: 8px;
      padding: 9px 12px;
      background: var(--studio-subtle);
      border-bottom: 1px solid var(--studio-border);
    }

    .draft-toolbar-group {
      display: flex;
      align-items: center;
      flex-wrap: wrap;
      gap: 6px;
    }

    .draft-open-link {
      display: inline-flex;
      align-items: center;
      gap: 4px;
      font-family: var(--font-mono);
      font-size: 11px;
      font-weight: 600;
      color: var(--studio-accent);
      text-decoration: none;
      padding: 5px 9px;
      border: 1px solid var(--studio-border-strong);
      border-radius: 4px;
      background: var(--studio-surface);
      white-space: nowrap;
    }

    .draft-open-link:hover {
      border-color: var(--studio-accent);
    }

    .draft-viewport-shell {
      background: var(--studio-subtle);
      padding: 12px;
      overflow-x: auto;
      display: flex;
      justify-content: center;
    }

    .draft-viewport-shell.preset-full {
      padding: 0;
    }

    .draft-iframe {
      display: block;
      width: 100%;
      max-width: 100%;
      height: min(76vh, 840px);
      border: 0;
      background: #FFFFFF;
      transition: width 160ms ease;
    }

    .draft-viewport-shell:not(.preset-full) .draft-iframe {
      border: 1px solid var(--studio-border-strong);
      border-radius: 8px;
      box-shadow: 0 8px 28px rgba(15, 23, 42, 0.12);
    }

    .studio-modal-backdrop {
      position: fixed;
      inset: 0;
      z-index: 60;
      background: rgba(15, 23, 42, 0.56);
      display: none;
      align-items: center;
      justify-content: center;
      padding: 16px;
    }

    .studio-modal-backdrop.open {
      display: flex;
    }

    .studio-modal {
      width: min(440px, 100%);
      background: var(--studio-surface);
      color: var(--studio-text);
      border: 1px solid var(--studio-border-strong);
      border-radius: 14px;
      padding: 18px;
      box-shadow: 0 20px 50px rgba(0, 0, 0, 0.25);
      display: flex;
      flex-direction: column;
      gap: 12px;
    }

    .studio-modal-head {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 10px;
    }

    .studio-modal-title {
      font-size: 15px;
      font-weight: 700;
    }

    .studio-qr-box {
      display: flex;
      flex-direction: column;
      align-items: center;
      gap: 8px;
      padding: 12px;
      border-radius: 10px;
      background: #FFFFFF;
      border: 1px solid var(--studio-border);
    }

    .studio-qr-box img {
      display: block;
      width: 200px;
      height: 200px;
    }

    .studio-modal-actions {
      display: flex;
      flex-direction: column;
      gap: 8px;
    }

    .studio-modal-link {
      display: block;
      text-align: center;
      text-decoration: none;
      padding: 10px 14px;
      border-radius: 8px;
      font-size: 13px;
      font-weight: 600;
      background: var(--studio-accent);
      color: #FFFFFF;
    }

    .studio-copy-row {
      display: grid;
      grid-template-columns: 1fr 1fr;
      gap: 8px;
    }

    @media (max-width: 1120px) {
      .workbench { grid-template-columns: 1fr; }
      .inspector { border-left: 0; border-top: 1px solid var(--studio-border); }
      .specimen-grid { grid-template-columns: 1fr; }
    }

    @media (max-width: 960px) {
      html, body {
        overflow-x: clip;
      }
      .topbar {
        height: auto;
        min-height: 52px;
        padding: 10px 14px;
        flex-wrap: wrap;
        gap: 10px;
      }
      .brand-group {
        flex-wrap: wrap;
        gap: 8px;
        flex: 1 1 280px;
      }
      .topbar-controls {
        width: 100%;
        justify-content: space-between;
        flex-wrap: wrap;
      }
      .stage {
        padding: 14px;
      }
      .inspector {
        padding: 16px 14px 28px;
      }
      .seg-btn, .toggle-btn, .choice-chip, .reject-chip, .draft-open-link {
        min-height: 40px;
        display: inline-flex;
        align-items: center;
      }
      .btn-primary, .btn-secondary {
        min-height: 44px;
      }
      input[type="range"] {
        min-height: 36px;
      }
      .draft-viewport-shell {
        padding: 8px;
      }
      .draft-iframe {
        height: min(70vh, 720px);
      }
    }

    @media (max-width: 640px) {
      .candidate-grid,
      .compare-strip,
      .lw-metrics,
      .lw-states,
      .apple-body {
        grid-template-columns: 1fr;
      }
      .apple-sidebar {
        border-right: 0;
        border-bottom: 1px solid var(--p-border);
        flex-direction: row;
        flex-wrap: wrap;
      }
    }
  </style>
</head>
<body>
  <header class="topbar">
    <div class="brand-group">
      <span class="brand-mark">design-workbench</span>
      <span class="project-title" id="projectTitle">Loading session...</span>
      <span class="meta-pill" id="roundPill">Round 1</span>
      <span class="meta-pill" id="platformsPill">WEB</span>
      <span class="meta-pill" id="reviewTransportPill" style="display:none"></span>
    </div>
    <div class="topbar-controls">
      <button class="toggle-btn" id="openStudioAppTrigger" type="button">Design Studio 앱으로 열기</button>
      <div class="seg-group" role="group" aria-label="Color Mode">
        <button class="seg-btn active" id="modeLightBtn" type="button">Light</button>
        <button class="seg-btn" id="modeDarkBtn" type="button">Dark</button>
      </div>
      <button class="toggle-btn" id="reduceMotionBtn" type="button">Reduce Motion: OFF</button>
    </div>
  </header>

  <main class="workbench">
    <section class="stage">
      <div class="view-bar" id="viewBar">
        <div class="seg-group" role="tablist" aria-label="Studio View Mode">
          <button class="seg-btn active" id="viewDraftBtn" type="button" data-view-mode="draft">인터랙티브 시안 (Draft Prototype)</button>
          <button class="seg-btn" id="viewSpecimenBtn" type="button" data-view-mode="specimen">토큰 · 다이얼 프리뷰 (Token Specimen)</button>
          <button class="seg-btn" id="viewBothBtn" type="button" data-view-mode="both">함께 보기 (Both)</button>
        </div>
        <span class="section-sub" id="draftMetaSub"></span>
      </div>

      <div class="draft-stage" id="draftStage">
        <div class="section-head">
          <span class="section-label">인터랙티브 시안 프로토타입 (Live Draft Prototype)</span>
          <span class="section-sub" id="activeDraftPath"></span>
        </div>
        <div class="specimen-frame">
          <div class="draft-toolbar">
            <div class="draft-toolbar-group" id="draftSelectorGroup"></div>
            <div class="draft-toolbar-group">
              <div class="seg-group" role="group" aria-label="Draft Viewport Width" id="draftWidthGroup">
                <button class="seg-btn active" type="button" data-draft-width="100%">100%</button>
                <button class="seg-btn" type="button" data-draft-width="1120px">iPad 가로</button>
                <button class="seg-btn" type="button" data-draft-width="820px">iPad 세로</button>
                <button class="seg-btn" type="button" data-draft-width="390px">모바일 390px</button>
              </div>
              <a class="draft-open-link" id="draftOpenFullLink" href="#" target="_blank" rel="noopener">전체 화면으로 열기 ↗</a>
            </div>
          </div>
          <div class="draft-viewport-shell preset-full" id="draftViewportShell">
            <iframe class="draft-iframe" id="draftFrame" title="Interactive Design Draft" loading="eager"></iframe>
          </div>
        </div>
      </div>

      <div>
        <div class="section-head">
          <span class="section-label">1. 방향 후보 비교 (Contrasting Directions)</span>
          <span class="section-sub" id="projectOneLiner"></span>
        </div>
        <div class="candidate-grid" id="candidateGrid"></div>
      </div>

      <div id="specimenSection">
        <div class="section-head">
          <span class="section-label">2. 실제 서비스 문구 기반 라이브 프리뷰 (Real-Content Specimen)</span>
          <span class="section-sub" id="activeDirectionMeta"></span>
        </div>
        <div class="specimen-grid" id="specimenGrid">
          <div class="specimen-frame">
            <div class="specimen-bar">
              <span>WEB SPECIMEN · REAL COPY &amp; STRESS STATES</span>
              <span id="webTokenSummary"></span>
            </div>
            <div class="live-web" id="liveWebSpecimen"></div>
          </div>

          <div class="side-specimens" id="sideSpecimens">
            <div class="specimen-frame" id="panel3D" style="display:none">
              <div class="specimen-bar">
                <span>3D STAGE · DRAG ORBIT</span>
                <span id="sceneBudgetSummary"></span>
              </div>
              <div class="canvas-wrap" id="canvasWrap">
                <canvas id="scene3d"></canvas>
                <div class="hud-3d">
                  <span class="hud-chip" id="hud3DInfo"></span>
                  <button class="hud-btn" id="resetCamBtn" type="button">Reset</button>
                </div>
              </div>
            </div>

            <div class="specimen-frame" id="panelApple" style="display:none">
              <div class="specimen-bar">
                <span>APPLE NATIVE · MACOS</span>
                <span id="appleFontSummary"></span>
              </div>
              <div class="apple-window" id="liveAppleSpecimen"></div>
            </div>
          </div>
        </div>
      </div>

      <div id="compareSection">
        <div class="section-head">
          <span class="section-label">3. 전체 후보 나란히 비교 (At-a-Glance Comparison)</span>
          <span class="section-sub">클릭하면 해당 후보로 즉시 전환됩니다</span>
        </div>
        <div class="compare-strip" id="compareStrip"></div>
      </div>
    </section>

    <aside class="inspector">
      <div>
        <div class="section-head">
          <span class="section-label">2D 감각 다이얼 (Plain-Language Dials)</span>
          <span class="section-sub">실시간 토큰 반영</span>
        </div>
        <div class="dial-list" id="dialList2D"></div>
      </div>

      <div id="section3DDials" style="display:none">
        <div class="section-head">
          <span class="section-label">3D 공간 다이얼 (3D Environment)</span>
          <span class="section-sub">물리 기반 프리셋</span>
        </div>
        <div id="dialList3D"></div>
      </div>

      <div>
        <div class="section-head">
          <span class="section-label">이런 건 빼주세요 (Reject Patterns)</span>
          <span class="section-sub">하드/가이드 반영</span>
        </div>
        <div class="chip-grid" id="rejectChipGrid"></div>
      </div>

      <div>
        <div class="section-head">
          <span class="section-label">느낌 메모 (Notes for Agent)</span>
        </div>
        <textarea id="notesBox" placeholder="예: 전체적으로 차분한데 주요 액션 버튼만 더 잘 보였으면 좋겠어요. 3D 섀시는 번쩍이지 않는 무광 느낌으로."></textarea>
      </div>

      <div class="action-stack">
        <div class="btn-row">
          <button class="btn-secondary" id="holdFeedbackBtn" type="button">보류</button>
          <button class="btn-danger" id="rejectFeedbackBtn" type="button">시안 반려</button>
        </div>
        <button class="btn-secondary" id="saveFeedbackBtn" type="button">수정 요청 저장 (다음 라운드)</button>
        <button class="btn-primary" id="finalizeBtn" type="button">이 방향으로 승인 · 확정 &amp; 컴파일</button>
        <div class="status-box" id="statusBox" role="status"></div>
      </div>
    </aside>
  </main>

  <div class="studio-modal-backdrop" id="studioAppModal" role="dialog" aria-modal="true" aria-labelledby="studioAppModalTitle">
    <div class="studio-modal">
      <div class="studio-modal-head">
        <span class="studio-modal-title" id="studioAppModalTitle">Design Studio 앱으로 열기</span>
        <button class="toggle-btn" id="closeStudioAppModal" type="button">닫기</button>
      </div>
      <div class="studio-qr-box">
        <img id="studioAppQrImg" alt="Design Studio QR" width="200" height="200" />
        <span class="section-sub">iPhone · iPad Design Studio 앱에서 QR 스캔 또는 아래 버튼 탭</span>
      </div>
      <div class="studio-modal-actions">
        <a class="studio-modal-link" id="openStudioAppDirectLink" href="#">Design Studio 앱 실행 (iPad · iPhone · Mac)</a>
        <div class="studio-copy-row">
          <button class="btn-secondary" id="copyAppUrlBtn" type="button">앱 딥링크 복사</button>
          <button class="btn-secondary" id="copyWebUrlBtn" type="button">웹 링크 복사</button>
        </div>
        <div class="section-sub" id="studioAppModalNote" style="word-break:break-all;"></div>
      </div>
    </div>
  </div>

  <script>
    const REJECT_PATTERNS = [
      { id: "purple-gradients", label: "보라 그라데이션" },
      { id: "nested-cards", label: "카드 안의 카드" },
      { id: "decorative-badges", label: "장식 배지" },
      { id: "excessive-3d-neon-bloom", label: "과한 3D 네온 블룸" },
      { id: "fixed-font-sizes", label: "고정 폰트 크기" },
      { id: "heavy-drop-shadows", label: "과도한 그림자" },
      { id: "decorative-step-numbers", label: "01/02/03 장식 번호" },
      { id: "cream-terracotta-cliche", label: "베이지+테라코타 클리셰" }
    ];

    const DIALS_2D_META = [
      { key: "density", name: "정보 밀도", left: "여유롭게", right: "촘촘하게" },
      { key: "warmth", name: "온도감", left: "정밀·차가움", right: "따뜻·부드러움" },
      { key: "borderClarity", name: "경계 선명도", left: "부드러운 면", right: "뚜렷한 선" },
      { key: "roundness", name: "모서리 촉감", left: "직각", right: "둥글게" },
      { key: "motion", name: "움직임", left: "즉각 반응", right: "물리 탄성" }
    ];

    const DIALS_3D_META = [
      {
        key: "lightingMood",
        label: "조명 분위기",
        options: [
          { value: "studio-softbox", label: "스튜디오 소프트박스" },
          { value: "natural-daylight", label: "자연광" },
          { value: "high-key-minimal", label: "하이키 미니멀" },
          { value: "dramatic-rim", label: "드라마틱 림라이트" }
        ]
      },
      {
        key: "materialFeel",
        label: "재질감",
        options: [
          { value: "matte-ceramic", label: "매트 세라믹" },
          { value: "brushed-metal", label: "브러시드 메탈" },
          { value: "translucent-glass", label: "반투명 글래스" },
          { value: "cad-clay-wire", label: "CAD 클레이·와이어" }
        ]
      },
      {
        key: "cameraPerspective",
        label: "카메라 원근",
        options: [
          { value: "isometric-precision", label: "정밀 아이소메트릭" },
          { value: "product-hero", label: "제품 히어로" },
          { value: "spatial-perspective", label: "공간 원근" }
        ]
      },
      {
        key: "motionBudget",
        label: "모션·성능 예산",
        options: [
          { value: "static-low-power", label: "정적·저전력" },
          { value: "interactive-60fps-fallback", label: "인터랙션 60fps + 정지 폴백" }
        ]
      }
    ];

    let state = {
      session: null,
      drafts: [],
      activeDraftId: null,
      draftReloadNonce: 0,
      viewMode: "specimen",
      draftWidth: "100%",
      reviewToken: null,
      reviewStatus: null,
      clientId: (typeof crypto !== "undefined" && crypto.randomUUID) ? crypto.randomUUID() : ("web-" + Math.random().toString(36).slice(2)),
      syncTimer: null,
      eventSource: null,
      selectedId: null,
      colorMode: "light",
      reduceMotion: false,
      dials: null,
      dials3D: null,
      rejected: new Set(),
      notes: "",
      orbit: { yaw: 0.62, pitch: 0.44, zoom: 1.0, dragging: false, lastX: 0, lastY: 0 }
    };

    function scheduleLiveSync() {
      if (!state.session || !state.dials) return;
      if (state.syncTimer) clearTimeout(state.syncTimer);
      state.syncTimer = setTimeout(async () => {
        state.syncTimer = null;
        const cand = getActiveCandidate();
        if (!cand) return;
        try {
          await apiFetch("/api/live-state", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({
              selectedCandidateId: cand.id,
              dials: state.dials,
              dials3D: state.dials3D || undefined,
              rejectedPatterns: Array.from(state.rejected),
              notes: document.getElementById("notesBox").value || "",
              activeDraftId: state.activeDraftId || undefined,
              clientId: state.clientId
            })
          });
        } catch {
          // Non-fatal sync retry on next interaction
        }
      }, 80);
    }

    function applyRemoteLiveState(ls, force) {
      if (!ls || !state.session) return;
      if (!force && ls.clientId && ls.clientId === state.clientId) return;
      const cand = state.session.candidates.find((c) => c.id === ls.selectedCandidateId);
      if (cand) {
        state.selectedId = cand.id;
      }
      if (ls.dials) {
        state.dials = { ...ls.dials };
      }
      if (ls.dials3D) {
        state.dials3D = { ...ls.dials3D };
      }
      if (Array.isArray(ls.rejectedPatterns)) {
        state.rejected = new Set(ls.rejectedPatterns);
      }
      if (typeof ls.notes === "string") {
        state.notes = ls.notes;
        const box = document.getElementById("notesBox");
        if (box && document.activeElement !== box) {
          box.value = ls.notes;
        }
      }
      if (ls.activeDraftId && state.drafts.some((d) => d.id === ls.activeDraftId)) {
        state.activeDraftId = ls.activeDraftId;
      }
      renderAll();
    }

    function connectLiveEvents() {
      if (typeof EventSource === "undefined") return;
      if (state.eventSource) {
        try { state.eventSource.close(); } catch {}
      }
      const eventsUrl = "/api/events" + (state.reviewToken ? "?t=" + encodeURIComponent(state.reviewToken) : "");
      const es = new EventSource(eventsUrl);
      state.eventSource = es;

      es.addEventListener("live_state", (ev) => {
        try {
          const payload = JSON.parse(ev.data);
          applyRemoteLiveState(payload.liveState, false);
        } catch {}
      });

      es.addEventListener("session_updated", (ev) => {
        try {
          const payload = JSON.parse(ev.data);
          if (payload.session) state.session = payload.session;
          if (Array.isArray(payload.drafts)) state.drafts = payload.drafts;
          if (payload.reviewStatus) state.reviewStatus = payload.reviewStatus;
          if (payload.liveState) {
            applyRemoteLiveState(payload.liveState, true);
          } else {
            renderAll();
          }
        } catch {}
      });

      es.addEventListener("draft_updated", (ev) => {
        try {
          const payload = JSON.parse(ev.data);
          if (!state.activeDraftId || !payload.draftId || payload.draftId === state.activeDraftId) {
            state.draftReloadNonce += 1;
            const frame = document.getElementById("draftFrame");
            if (frame) frame.dataset.loadedDraftUrl = "";
            renderDraftStage();
          }
        } catch {}
      });

      es.addEventListener("decision", (ev) => {
        try {
          const payload = JSON.parse(ev.data);
          if (payload.reviewStatus) state.reviewStatus = payload.reviewStatus;
          if (payload.liveState) applyRemoteLiveState(payload.liveState, true);
          if (payload.outcome && payload.outcome.status) {
            showStatus(true, "검토 상태 업데이트: " + payload.outcome.status + " (" + (payload.outcome.source || "remote") + ")");
          }
        } catch {}
      });
    }

    function apiFetch(url, init) {
      const opts = { ...(init || {}), credentials: "same-origin" };
      const headers = new Headers(opts.headers || {});
      if (state.reviewToken) {
        headers.set("X-Review-Token", state.reviewToken);
      }
      opts.headers = headers;
      return fetch(url, opts);
    }

    function applySelectedCandidate(next) {
      if (!next) return;
      state.selectedId = next.id;
      state.dials = { ...next.defaultDials };
      if (next.default3D) state.dials3D = { ...next.default3D };
      const linkedDraft = state.drafts.find((d) => d.candidateId === next.id);
      if (linkedDraft) {
        state.activeDraftId = linkedDraft.id;
      }
    }

    function renderDraftStage() {
      const hasDrafts = state.drafts.length > 0;
      const viewBar = document.getElementById("viewBar");
      const draftStage = document.getElementById("draftStage");
      const specimenSection = document.getElementById("specimenSection");
      const compareSection = document.getElementById("compareSection");

      viewBar.classList.toggle("visible", hasDrafts);

      if (!hasDrafts) {
        draftStage.classList.remove("visible");
        specimenSection.style.display = "block";
        compareSection.style.display = "block";
        return;
      }

      const showDraft = state.viewMode === "draft" || state.viewMode === "both";
      const showSpecimen = state.viewMode === "specimen" || state.viewMode === "both";

      draftStage.classList.toggle("visible", showDraft);
      specimenSection.style.display = showSpecimen ? "block" : "none";
      compareSection.style.display = showSpecimen ? "block" : "none";

      document.querySelectorAll("[data-view-mode]").forEach((btn) => {
        btn.classList.toggle("active", btn.dataset.viewMode === state.viewMode);
      });

      const activeDraft = state.drafts.find((d) => d.id === state.activeDraftId) || state.drafts[0];
      state.activeDraftId = activeDraft.id;

      document.getElementById("draftMetaSub").textContent =
        state.drafts.length + "개 시안 마운트됨";
      document.getElementById("activeDraftPath").textContent =
        activeDraft.label + " · " + activeDraft.relativePath;

      const selectorGroup = document.getElementById("draftSelectorGroup");
      if (state.drafts.length > 1) {
        selectorGroup.innerHTML = state.drafts.map((d) =>
          '<button type="button" class="choice-chip' + (d.id === activeDraft.id ? " active" : "") + '" data-draft-id="' + esc(d.id) + '">' + esc(d.label) + '</button>'
        ).join("");
        selectorGroup.querySelectorAll("[data-draft-id]").forEach((btn) => {
          btn.addEventListener("click", () => {
            const picked = state.drafts.find((d) => d.id === btn.dataset.draftId);
            if (!picked) return;
            state.activeDraftId = picked.id;
            if (picked.candidateId && state.session) {
              const cand = state.session.candidates.find((c) => c.id === picked.candidateId);
              if (cand) {
                state.selectedId = cand.id;
                state.dials = { ...cand.defaultDials };
                if (cand.default3D) state.dials3D = { ...cand.default3D };
              }
            }
            scheduleLiveSync();
            renderAll();
          });
        });
      } else {
        selectorGroup.innerHTML = '<span class="meta-pill">' + esc(activeDraft.label) + '</span>';
      }

      document.querySelectorAll("[data-draft-width]").forEach((btn) => {
        btn.classList.toggle("active", btn.dataset.draftWidth === state.draftWidth);
      });

      const shell = document.getElementById("draftViewportShell");
      shell.classList.toggle("preset-full", state.draftWidth === "100%");

      const frame = document.getElementById("draftFrame");
      frame.style.width = state.draftWidth;
      const params = [];
      if (state.reviewToken) params.push("t=" + encodeURIComponent(state.reviewToken));
      if (state.draftReloadNonce > 0) params.push("r=" + state.draftReloadNonce);
      const desiredSrc = activeDraft.url + (params.length > 0 ? "?" + params.join("&") : "");
      if (frame.dataset.loadedDraftUrl !== desiredSrc) {
        frame.dataset.loadedDraftUrl = desiredSrc;
        frame.src = desiredSrc;
      }

      const openLink = document.getElementById("draftOpenFullLink");
      openLink.href = desiredSrc;
    }

    function esc(str) {
      return String(str ?? "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;");
    }

    function clamp(n, min, max) {
      return Math.max(min, Math.min(max, n));
    }

    function hexToRgb(hex) {
      const c = hex.replace("#", "");
      return [
        parseInt(c.slice(0, 2), 16),
        parseInt(c.slice(2, 4), 16),
        parseInt(c.slice(4, 6), 16)
      ];
    }

    function rgbToHex(r, g, b) {
      const h = (v) => clamp(Math.round(v), 0, 255).toString(16).padStart(2, "0").toUpperCase();
      return "#" + h(r) + h(g) + h(b);
    }

    function mixHex(a, b, w) {
      const t = clamp(w, 0, 1);
      const [ar, ag, ab] = hexToRgb(a);
      const [br, bg, bb] = hexToRgb(b);
      return rgbToHex(ar + (br - ar) * t, ag + (bg - ag) * t, ab + (bb - ab) * t);
    }

    function getActiveCandidate() {
      if (!state.session) return null;
      return state.session.candidates.find((c) => c.id === state.selectedId) || state.session.candidates[0];
    }

    function computeVisualVars(candidate, dials, isDark, reduceMotion) {
      const base = isDark ? candidate.palette.dark : candidate.palette.light;
      const warmthDelta = (clamp(dials.warmth, 0, 100) - 50) / 50;
      const shiftStrength = Math.abs(warmthDelta) * 0.055;
      const tint = warmthDelta >= 0
        ? (isDark ? "#29231D" : "#F7F3EC")
        : (isDark ? "#111722" : "#EDF2F8");
      const bFactor = clamp(dials.borderClarity, 0, 100) / 100;
      const densityScale = 1.25 - (clamp(dials.density, 0, 100) / 100) * 0.45;
      const rFactor = clamp(dials.roundness, 0, 100) / 100;
      const mFactor = clamp(dials.motion, 0, 100) / 100;
      const px = (v) => Math.max(2, Math.round(v * densityScale)) + "px";

      const baseSize = candidate.typography.baseSizePx;
      const ratio = candidate.typography.scaleRatio;

      return {
        canvas: mixHex(base.canvas, tint, shiftStrength),
        surface: mixHex(base.surface, tint, shiftStrength * 0.8),
        surfaceElevated: mixHex(base.surfaceElevated, tint, shiftStrength * 0.6),
        textPrimary: base.textPrimary,
        textSecondary: base.textSecondary,
        border: mixHex(base.surface, base.borderStrong, 0.22 + bFactor * 0.56),
        borderStrong: mixHex(base.borderStrong, base.textPrimary, bFactor * 0.25),
        accent: base.accent,
        accentFg: base.accentForeground,
        danger: base.danger,
        success: base.success,
        fontDisplay: candidate.typography.displayFont,
        fontBody: candidate.typography.bodyFont,
        fontMono: candidate.typography.monoFont,
        textCaption: Math.max(11, Math.round(baseSize / Math.sqrt(ratio))) + "px",
        textBody: baseSize + "px",
        textCallout: Math.round(baseSize * Math.pow(ratio, 0.5)) + "px",
        textHeadline: Math.round(baseSize * ratio) + "px",
        textTitle: Math.round(baseSize * ratio * ratio) + "px",
        spaceXs: px(4),
        spaceSm: px(8),
        spaceMd: px(14),
        panelPad: px(18),
        rowGap: px(10),
        radiusSm: Math.round(rFactor * 8) + "px",
        radiusMd: Math.round(rFactor * 14) + "px",
        borderW: bFactor >= 0.7 ? "1.5px" : "1px",
        durFast: reduceMotion ? "1ms" : Math.round(70 + mFactor * 90) + "ms",
        durBase: reduceMotion ? "1ms" : Math.round(120 + mFactor * 160) + "ms",
        easing: mFactor < 0.35
          ? "cubic-bezier(0.2, 0, 0, 1)"
          : mFactor < 0.7
            ? "cubic-bezier(0.22, 1, 0.36, 1)"
            : "cubic-bezier(0.34, 1.35, 0.64, 1)"
      };
    }

    function applyVars(el, v) {
      const map = {
        "--p-canvas": v.canvas,
        "--p-surface": v.surface,
        "--p-surface-elevated": v.surfaceElevated,
        "--p-text-primary": v.textPrimary,
        "--p-text-secondary": v.textSecondary,
        "--p-border": v.border,
        "--p-border-strong": v.borderStrong,
        "--p-accent": v.accent,
        "--p-accent-fg": v.accentFg,
        "--p-danger": v.danger,
        "--p-success": v.success,
        "--p-font-display": v.fontDisplay,
        "--p-font-body": v.fontBody,
        "--p-font-mono": v.fontMono,
        "--p-text-caption": v.textCaption,
        "--p-text-body": v.textBody,
        "--p-text-callout": v.textCallout,
        "--p-text-headline": v.textHeadline,
        "--p-text-title": v.textTitle,
        "--p-space-xs": v.spaceXs,
        "--p-space-sm": v.spaceSm,
        "--p-space-md": v.spaceMd,
        "--p-panel-pad": v.panelPad,
        "--p-row-gap": v.rowGap,
        "--p-radius-sm": v.radiusSm,
        "--p-radius-md": v.radiusMd,
        "--p-border-w": v.borderW,
        "--p-dur-fast": v.durFast,
        "--p-dur-base": v.durBase,
        "--p-easing": v.easing
      };
      for (const [k, val] of Object.entries(map)) {
        el.style.setProperty(k, val);
      }
    }

    /* Pure offline 3D PBR-shaded mesh renderer (works reliably with or without GPU/WebGL) */
    function render3DViewport() {
      const canvas = document.getElementById("scene3d");
      const wrap = document.getElementById("canvasWrap");
      if (!canvas || !wrap || !state.dials3D) return;

      const rect = wrap.getBoundingClientRect();
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const width = Math.max(320, Math.round(rect.width || 460));
      const height = Math.max(220, Math.round(rect.height || 300));
      if (canvas.width !== width * dpr || canvas.height !== height * dpr) {
        canvas.width = width * dpr;
        canvas.height = height * dpr;
      }

      const ctx = canvas.getContext("2d");
      if (!ctx) return;
      ctx.save();
      ctx.scale(dpr, dpr);

      const d3 = state.dials3D;
      const isDark = state.colorMode === "dark";
      const bg = isDark ? d3.backdropDark : d3.backdropLight;
      ctx.fillStyle = bg;
      ctx.fillRect(0, 0, width, height);

      // Subtle studio vignette
      const grad = ctx.createRadialGradient(width * 0.5, height * 0.45, width * 0.08, width * 0.5, height * 0.5, width * 0.72);
      grad.addColorStop(0, isDark ? "rgba(255,255,255,0.05)" : "rgba(255,255,255,0.45)");
      grad.addColorStop(1, isDark ? "rgba(0,0,0,0.35)" : "rgba(0,0,0,0.08)");
      ctx.fillStyle = grad;
      ctx.fillRect(0, 0, width, height);

      // Camera parameters
      const ortho = d3.cameraPerspective === "isometric-precision";
      const fovScale = d3.cameraPerspective === "spatial-perspective" ? 0.92 : 1.18;
      const baseScale = Math.min(width, height) * 0.24 * state.orbit.zoom * fovScale;
      const yaw = state.orbit.yaw;
      const pitch = state.orbit.pitch;
      const cy = Math.cos(yaw), sy = Math.sin(yaw);
      const cp = Math.cos(pitch), sp = Math.sin(pitch);

      function toCam(p) {
        const x1 = p[0] * cy - p[2] * sy;
        const z1 = p[0] * sy + p[2] * cy;
        const y2 = p[1] * cp - z1 * sp;
        const z2 = p[1] * sp + z1 * cp;
        return [x1, y2, z2];
      }

      function project(p) {
        const [x, y, z] = toCam(p);
        const camDist = 7.2;
        const persp = ortho ? 1.0 : camDist / (camDist - z);
        return [width * 0.5 + x * baseScale * persp, height * 0.54 - y * baseScale * persp, z];
      }

      // Ground grid (especially clear for CAD / isometric)
      const showGrid = d3.materialFeel === "cad-clay-wire" || ortho;
      if (showGrid) {
        ctx.strokeStyle = isDark ? "rgba(180,200,225,0.14)" : "rgba(30,45,65,0.12)";
        ctx.lineWidth = 1;
        for (let g = -3; g <= 3; g++) {
          const a = project([g * 0.7, -0.42, -2.1]);
          const b = project([g * 0.7, -0.42, 2.1]);
          ctx.beginPath(); ctx.moveTo(a[0], a[1]); ctx.lineTo(b[0], b[1]); ctx.stroke();
          const c = project([-2.1, -0.42, g * 0.7]);
          const d = project([2.1, -0.42, g * 0.7]);
          ctx.beginPath(); ctx.moveTo(c[0], c[1]); ctx.lineTo(d[0], d[1]); ctx.stroke();
        }
      } else {
        // Soft studio contact shadow ellipse
        const sh = project([0, -0.42, 0]);
        ctx.save();
        ctx.fillStyle = isDark ? "rgba(0,0,0,0.45)" : "rgba(18,22,28,0.13)";
        ctx.beginPath();
        ctx.ellipse(sh[0], sh[1] + 8, baseScale * 1.55, baseScale * 0.52, 0, 0, Math.PI * 2);
        ctx.fill();
        ctx.restore();
      }

      // Lighting rig vectors
      const lightMap = {
        "studio-softbox": { amb: 0.42, key: [0.55, 0.72, 0.42], keyInt: 0.95, rim: [-0.4, 0.55, -0.72], rimInt: 0.35 },
        "natural-daylight": { amb: 0.54, key: [0.6, 0.78, 0.2], keyInt: 1.02, rim: [0.0, 0.4, -0.8], rimInt: 0.2 },
        "high-key-minimal": { amb: 0.68, key: [0.35, 0.85, 0.35], keyInt: 0.72, rim: [-0.2, 0.5, -0.6], rimInt: 0.18 },
        "dramatic-rim": { amb: 0.22, key: [0.68, 0.52, 0.5], keyInt: 1.05, rim: [-0.52, 0.62, -0.75], rimInt: 0.68 }
      };
      const lig = lightMap[d3.lightingMood] || lightMap["studio-softbox"];

      const matProps = {
        "matte-ceramic": { spec: 0.14, shininess: 10, wire: false, alpha: 1.0 },
        "brushed-metal": { spec: 0.62, shininess: 36, wire: false, alpha: 1.0 },
        "translucent-glass": { spec: 0.75, shininess: 64, wire: false, alpha: 0.72 },
        "cad-clay-wire": { spec: 0.08, shininess: 6, wire: true, alpha: 0.94 }
      };
      const mp = matProps[d3.materialFeel] || matProps["matte-ceramic"];

      function norm(v) {
        const len = Math.hypot(v[0], v[1], v[2]) || 1;
        return [v[0] / len, v[1] / len, v[2] / len];
      }
      function dot(a, b) { return a[0] * b[0] + a[1] * b[1] + a[2] * b[2]; }
      function sub(a, b) { return [a[0] - b[0], a[1] - b[1], a[2] - b[2]]; }
      function cross(a, b) {
        return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
      }

      const keyDir = norm(lig.key);
      const rimDir = norm(lig.rim);
      const viewDir = norm([Math.sin(yaw) * Math.cos(pitch), Math.sin(pitch), Math.cos(yaw) * Math.cos(pitch)]);
      const halfVec = norm([keyDir[0] + viewDir[0], keyDir[1] + viewDir[1], keyDir[2] + viewDir[2]]);

      const faces = [];

      function addBox(cx, cy0, cz, sx, sy0, sz, hexColor, isAccent) {
        const hx = sx / 2, hy = sy0 / 2, hz = sz / 2;
        const pts = [
          [cx - hx, cy0 - hy, cz - hz], [cx + hx, cy0 - hy, cz - hz],
          [cx + hx, cy0 + hy, cz - hz], [cx - hx, cy0 + hy, cz - hz],
          [cx - hx, cy0 - hy, cz + hz], [cx + hx, cy0 - hy, cz + hz],
          [cx + hx, cy0 + hy, cz + hz], [cx - hx, cy0 + hy, cz + hz]
        ];
        const quads = [
          { idx: [4, 5, 6, 7], n: [0, 0, 1] },  // front +z
          { idx: [1, 0, 3, 2], n: [0, 0, -1] }, // back -z
          { idx: [3, 7, 6, 2], n: [0, 1, 0] },  // top +y
          { idx: [0, 1, 5, 4], n: [0, -1, 0] }, // bottom -y
          { idx: [5, 1, 2, 6], n: [1, 0, 0] },  // right +x
          { idx: [0, 4, 7, 3], n: [-1, 0, 0] }  // left -x
        ];
        for (const q of quads) {
          const v0 = pts[q.idx[0]], v1 = pts[q.idx[1]], v2 = pts[q.idx[2]], v3 = pts[q.idx[3]];
          const n = q.n;
          const center = [
            (v0[0] + v1[0] + v2[0] + v3[0]) / 4,
            (v0[1] + v1[1] + v2[1] + v3[1]) / 4,
            (v0[2] + v1[2] + v2[2] + v3[2]) / 4
          ];
          const camCenter = toCam(center);
          faces.push({ verts: [v0, v1, v2, v3], normal: n, depth: camCenter[2], color: hexColor, isAccent });
        }
      }

      const primary = d3.baseMaterialColor;
      const secondary = mixHex(primary, "#1C2127", 0.48);
      const darkScreen = "#171C22";
      const accent = d3.accentMaterialColor;

      // Build hardware synth / spatial audio deck geometry
      addBox(0, -0.22, 0, 2.75, 0.36, 1.55, primary, false);          // Main chassis
      addBox(0, 0.02, -0.28, 2.45, 0.14, 0.72, secondary, false);    // Upper control deck
      addBox(-0.68, 0.11, -0.28, 0.92, 0.05, 0.44, darkScreen, false); // OLED readout panel
      addBox(-0.68, 0.145, -0.28, 0.56, 0.02, 0.06, accent, true);   // Waveform accent bar

      // 4 tactile rotary encoder knobs
      for (let k = 0; k < 4; k++) {
        const kx = 0.08 + k * 0.33;
        addBox(kx, 0.18, -0.28, 0.18, 0.22, 0.18, k === 0 ? accent : secondary, k === 0);
      }

      // 6 clean mechanical keys along front edge
      for (let m = 0; m < 6; m++) {
        const mx = -1.0 + m * 0.4;
        addBox(mx, 0.01, 0.42, 0.32, 0.11, 0.44, mixHex(primary, "#FFFFFF", 0.35), false);
      }

      // Painter's algorithm sort (back to front)
      faces.sort((a, b) => a.depth - b.depth);

      for (const f of faces) {
        const camN = toCam(f.normal);
        if (!mp.wire && camN[2] <= 0.0) continue;
        const p2d = f.verts.map(project);

        const ndl = Math.max(0, dot(f.normal, keyDir));
        const rim = Math.max(0, dot(f.normal, rimDir));
        const spec = Math.pow(Math.max(0, dot(f.normal, halfVec)), mp.shininess) * mp.spec;
        const [r, g, b] = hexToRgb(f.color);
        const shade = lig.amb + ndl * lig.keyInt + rim * lig.rimInt;
        const emissiveBoost = f.isAccent ? 24 : 0;
        const fr = clamp(r * shade + spec * 255 + emissiveBoost, 0, 255);
        const fg = clamp(g * shade + spec * 255 + emissiveBoost * 0.5, 0, 255);
        const fb = clamp(b * shade + spec * 255 + emissiveBoost * 0.3, 0, 255);

        ctx.beginPath();
        ctx.moveTo(p2d[0][0], p2d[0][1]);
        for (let i = 1; i < p2d.length; i++) ctx.lineTo(p2d[i][0], p2d[i][1]);
        ctx.closePath();

        ctx.fillStyle = "rgba(" + Math.round(fr) + "," + Math.round(fg) + "," + Math.round(fb) + "," + mp.alpha + ")";
        ctx.fill();
        ctx.strokeStyle = mp.wire
          ? (isDark ? "rgba(180,210,255,0.62)" : "rgba(25,55,115,0.52)")
          : (isDark ? "rgba(255,255,255,0.08)" : "rgba(0,0,0,0.12)");
        ctx.lineWidth = mp.wire ? 1.15 : 0.75;
        ctx.stroke();
      }

      // Draw acoustic waveguide ring above the synth
      ctx.save();
      ctx.strokeStyle = accent;
      ctx.globalAlpha = 0.72;
      ctx.lineWidth = 1.4;
      ctx.beginPath();
      const steps = 40;
      for (let i = 0; i <= steps; i++) {
        const a = (i / steps) * Math.PI * 2;
        const pt = project([Math.cos(a) * 1.15, 0.58 + Math.sin(a * 2) * 0.05, Math.sin(a) * 0.75]);
        if (i === 0) ctx.moveTo(pt[0], pt[1]); else ctx.lineTo(pt[0], pt[1]);
      }
      ctx.stroke();
      ctx.restore();

      ctx.restore();

      const fpsText = state.reduceMotion
        ? "REDUCED MOTION: STATIC"
        : (d3.motionBudget === "static-low-power" ? "IDLE 0 / ACTIVE 30 FPS" : "IDLE 0 / ACTIVE 60 FPS");
      document.getElementById("sceneBudgetSummary").textContent = fpsText;
      document.getElementById("hud3DInfo").textContent =
        d3.lightingMood + " · " + d3.materialFeel + " · " + (ortho ? "ORTHO" : "PERSP") + " · SHADOWS 1/2";
    }

    function renderAll() {
      const session = state.session;
      const cand = getActiveCandidate();
      if (!session || !cand) return;

      const isDark = state.colorMode === "dark";
      const v = computeVisualVars(cand, state.dials, isDark, state.reduceMotion);

      document.getElementById("projectTitle").textContent = session.project.name;
      document.getElementById("roundPill").textContent = "Round " + session.round;
      document.getElementById("platformsPill").textContent = session.project.platforms.map((p) => p.toUpperCase()).join(" · ");
      const transportPill = document.getElementById("reviewTransportPill");
      if (state.reviewStatus && state.reviewStatus.transport && state.reviewStatus.transport !== "local") {
        transportPill.style.display = "inline-block";
        transportPill.textContent = state.reviewStatus.transport.toUpperCase();
      } else {
        transportPill.style.display = "none";
      }
      document.getElementById("projectOneLiner").textContent = session.project.oneLiner;
      document.getElementById("activeDirectionMeta").textContent = cand.name + " · " + cand.referenceMetaphor;
      renderDraftStage();

      // 1. Candidate selector cards
      const candGrid = document.getElementById("candidateGrid");
      candGrid.innerHTML = session.candidates.map((c) => {
        const pal = isDark ? c.palette.dark : c.palette.light;
        const selected = c.id === cand.id ? " selected" : "";
        return '<button class="candidate-card' + selected + '" type="button" data-cand-id="' + esc(c.id) + '">' +
          '<div class="swatch-strip">' +
            '<span style="background:' + esc(pal.canvas) + '"></span>' +
            '<span style="background:' + esc(pal.surface) + '"></span>' +
            '<span style="background:' + esc(pal.borderStrong) + '"></span>' +
            '<span style="background:' + esc(pal.textPrimary) + '"></span>' +
            '<span style="background:' + esc(pal.accent) + '"></span>' +
          '</div>' +
          '<div class="candidate-name"><span>' + esc(c.name) + '</span><span class="meta-pill">' + esc(c.id) + '</span></div>' +
          '<div class="candidate-tagline">' + esc(c.tagline) + '</div>' +
          '<div class="candidate-meta">' + esc(c.referenceMetaphor) + '</div>' +
        '</button>';
      }).join("");

      candGrid.querySelectorAll("[data-cand-id]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const next = session.candidates.find((c) => c.id === btn.dataset.candId);
          if (!next) return;
          applySelectedCandidate(next);
          scheduleLiveSync();
          renderAll();
        });
      });

      // 2. Web live specimen
      const webEl = document.getElementById("liveWebSpecimen");
      applyVars(webEl, v);
      const rc = session.realContent;
      document.getElementById("webTokenSummary").textContent =
        "pad " + v.panelPad + " · r " + v.radiusMd + " · " + v.durBase;

      webEl.innerHTML =
        '<div class="lw-header">' +
          '<div class="lw-brand">' + esc(rc.appTitle) + '</div>' +
          '<nav class="lw-nav">' +
            rc.navItems.map((item, idx) => '<span class="lw-nav-item' + (idx === 0 ? " active" : "") + '">' + esc(item) + '</span>').join("") +
          '</nav>' +
          '<div class="lw-actions">' +
            '<button class="lw-btn" type="button">' + esc(rc.secondaryAction) + '</button>' +
            '<button class="lw-btn primary" type="button">' + esc(rc.primaryAction) + '</button>' +
          '</div>' +
        '</div>' +
        '<div class="lw-metrics">' +
          rc.metrics.map((m) =>
            '<div class="lw-metric">' +
              '<div class="lw-metric-label">' + esc(m.label) + '</div>' +
              '<div class="lw-metric-value">' + esc(m.value) + '</div>' +
              (m.delta ? '<div class="lw-metric-delta">' + esc(m.delta) + '</div>' : '') +
            '</div>'
          ).join("") +
        '</div>' +
        '<div class="lw-workspace">' +
          '<div class="lw-workspace-head"><span>' + esc(rc.workspaceTitle) + '</span><span class="lw-row-sub">' + rc.workspaceItems.length + ' items</span></div>' +
          rc.workspaceItems.map((it) =>
            '<div class="lw-row">' +
              '<div><div class="lw-row-title">' + esc(it.title) + '</div><div class="lw-row-sub">' + esc(it.subtitle) + '</div></div>' +
              '<div class="lw-row-right"><span class="lw-status-dot"></span><span>' + esc(it.status) + '</span><span>' + esc(it.meta) + '</span></div>' +
            '</div>'
          ).join("") +
        '</div>' +
        '<div class="lw-stress">' +
          '<div class="lw-stress-label">LONG STRING STRESS TEST</div>' +
          '<div class="lw-stress-text">' + esc(rc.longStringSample) + '</div>' +
        '</div>' +
        '<div class="lw-states">' +
          '<div class="lw-state-box">' +
            '<div class="lw-state-title">Empty: ' + esc(rc.emptyState.title) + '</div>' +
            '<div class="lw-state-body">' + esc(rc.emptyState.body) + '</div>' +
          '</div>' +
          '<div class="lw-state-box error">' +
            '<div class="lw-state-title">Error: ' + esc(rc.errorState.title) + '</div>' +
            '<div class="lw-state-body">' + esc(rc.errorState.body) + '</div>' +
          '</div>' +
        '</div>';

      // 3. Side panels (3D & Apple)
      const has3D = session.project.platforms.includes("3d");
      const hasApple = session.project.platforms.includes("apple");
      document.getElementById("panel3D").style.display = has3D ? "block" : "none";
      document.getElementById("panelApple").style.display = hasApple ? "block" : "none";
      document.getElementById("section3DDials").style.display = has3D ? "block" : "none";
      document.getElementById("specimenGrid").classList.toggle("single-col", !has3D && !hasApple);

      if (hasApple) {
        const appleEl = document.getElementById("liveAppleSpecimen");
        applyVars(appleEl, v);
        document.getElementById("appleFontSummary").textContent =
          "Font.Design." + cand.typography.appleFontDesign + " · Dynamic Type";
        appleEl.innerHTML =
          '<div class="apple-titlebar">' +
            '<div class="traffic-lights">' +
              '<span class="tl-dot" style="background:#FF5F57"></span>' +
              '<span class="tl-dot" style="background:#FEBC2E"></span>' +
              '<span class="tl-dot" style="background:#28C840"></span>' +
            '</div>' +
            '<strong style="font-size:12px">' + esc(rc.appTitle) + '</strong>' +
            '<span style="font-size:11px;color:var(--p-accent);font-weight:600">' + esc(rc.primaryAction) + '</span>' +
          '</div>' +
          '<div class="apple-body">' +
            '<div class="apple-sidebar">' +
              rc.navItems.map((n, i) => '<div class="apple-side-item' + (i === 0 ? " active" : "") + '">' + esc(n) + '</div>').join("") +
            '</div>' +
            '<div class="apple-detail">' +
              '<div style="font-size:13px;font-weight:700">' + esc(rc.workspaceTitle) + '</div>' +
              '<div style="font-size:11.5px;color:var(--p-text-secondary)">' + esc(cand.appleNotes || "Native macOS SplitView + Dynamic Type + ReduceMotion support") + '</div>' +
              '<div style="display:flex;gap:8px;flex-wrap:wrap">' +
                rc.metrics.slice(0, 2).map((m) =>
                  '<div style="border:1px solid var(--p-border);border-radius:var(--p-radius-sm);padding:5px 8px;background:var(--p-surface)">' +
                    '<div style="font-size:10px;color:var(--p-text-secondary)">' + esc(m.label) + '</div>' +
                    '<div style="font-family:var(--p-font-mono);font-size:12px;font-weight:700">' + esc(m.value) + '</div>' +
                  '</div>'
                ).join("") +
              '</div>' +
            '</div>' +
          '</div>';
      }

      if (has3D) {
        render3DViewport();
      }

      // 4. Side-by-side comparison strip
      const strip = document.getElementById("compareStrip");
      strip.innerHTML = session.candidates.map((c) => {
        const cv = computeVisualVars(c, c.id === cand.id ? state.dials : c.defaultDials, isDark, state.reduceMotion);
        return '<div class="mini-preview' + (c.id === cand.id ? " selected" : "") + '" data-mini-id="' + esc(c.id) + '" ' +
          'style="background:' + esc(cv.canvas) + ';color:' + esc(cv.textPrimary) + ';border-color:' + esc(cv.borderStrong) + ';font-family:' + esc(cv.fontBody) + '">' +
          '<div style="display:flex;justify-content:space-between;align-items:center">' +
            '<strong style="font-family:' + esc(cv.fontDisplay) + ';font-size:13px">' + esc(rc.appTitle) + '</strong>' +
            '<span style="background:' + esc(cv.accent) + ';color:' + esc(cv.accentFg) + ';padding:2px 7px;border-radius:' + esc(cv.radiusSm) + ';font-size:11px;font-weight:600">' + esc(rc.primaryAction) + '</span>' +
          '</div>' +
          '<div style="font-size:11px;color:' + esc(cv.textSecondary) + '">' + esc(c.name) + ' · ' + esc(c.tagline) + '</div>' +
        '</div>';
      }).join("");

      strip.querySelectorAll("[data-mini-id]").forEach((el) => {
        el.addEventListener("click", () => {
          const next = session.candidates.find((c) => c.id === el.dataset.miniId);
          if (!next) return;
          applySelectedCandidate(next);
          scheduleLiveSync();
          renderAll();
        });
      });

      // 5. Render 2D dials
      const dialList2D = document.getElementById("dialList2D");
      dialList2D.innerHTML = DIALS_2D_META.map((d) => {
        const val = state.dials[d.key];
        return '<div class="dial-row">' +
          '<div class="dial-top"><span class="dial-name">' + d.name + '</span><span class="dial-readout">' + val + '/100</span></div>' +
          '<input type="range" min="0" max="100" value="' + val + '" data-dial-key="' + d.key + '" />' +
          '<div class="dial-ends"><span>' + d.left + '</span><span>' + d.right + '</span></div>' +
        '</div>';
      }).join("");

      dialList2D.querySelectorAll("[data-dial-key]").forEach((input) => {
        input.addEventListener("input", () => {
          state.dials[input.dataset.dialKey] = Number(input.value);
          scheduleLiveSync();
          renderAll();
        });
      });

      // 6. Render 3D dials
      if (has3D && state.dials3D) {
        const dialList3D = document.getElementById("dialList3D");
        dialList3D.innerHTML = DIALS_3D_META.map((group) => {
          const current = state.dials3D[group.key];
          return '<div class="preset-group">' +
            '<div class="preset-label">' + group.label + '</div>' +
            '<div class="chip-grid">' +
              group.options.map((opt) =>
                '<button type="button" class="choice-chip' + (opt.value === current ? " active" : "") + '" data-d3-key="' + group.key + '" data-d3-val="' + opt.value + '">' + opt.label + '</button>'
              ).join("") +
            '</div>' +
          '</div>';
        }).join("");

        dialList3D.querySelectorAll("[data-d3-key]").forEach((btn) => {
          btn.addEventListener("click", () => {
            state.dials3D[btn.dataset.d3Key] = btn.dataset.d3Val;
            scheduleLiveSync();
            renderAll();
          });
        });
      }

      // 7. Reject chips
      const rejectGrid = document.getElementById("rejectChipGrid");
      rejectGrid.innerHTML = REJECT_PATTERNS.map((p) => {
        const on = state.rejected.has(p.id);
        return '<button type="button" class="reject-chip' + (on ? " active" : "") + '" data-reject-id="' + p.id + '">' + (on ? "✕ " : "") + p.label + '</button>';
      }).join("");

      rejectGrid.querySelectorAll("[data-reject-id]").forEach((btn) => {
        btn.addEventListener("click", () => {
          const id = btn.dataset.rejectId;
          if (state.rejected.has(id)) state.rejected.delete(id); else state.rejected.add(id);
          scheduleLiveSync();
          renderAll();
        });
      });
    }

    function showStatus(ok, message) {
      const box = document.getElementById("statusBox");
      box.className = "status-box " + (ok ? "ok" : "err");
      box.textContent = message;
    }

    async function postAction(endpoint, decisionIntent) {
      const cand = getActiveCandidate();
      if (!cand) return;
      const payload = {
        selectedCandidateId: cand.id,
        dials: state.dials,
        dials3D: state.dials3D || undefined,
        rejectedPatterns: Array.from(state.rejected),
        notes: document.getElementById("notesBox").value || "",
        ...(decisionIntent ? { decision: decisionIntent } : {})
      };
      try {
        const res = await apiFetch(endpoint, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(payload)
        });
        if (res.status === 401) {
          showStatus(false, "인증 오류 (401): 유효한 원격 검토 링크(?t=...)로 다시 열어 주세요.");
          return;
        }
        const data = await res.json();
        if (!res.ok) {
          showStatus(false, "오류: " + (data.error || res.statusText));
          return;
        }
        if (endpoint === "/api/hold" || data.decision === "hold") {
          showStatus(true, "검토 보류 저장 완료: " + data.savedPath);
        } else if (endpoint === "/api/reject" || data.decision === "reject") {
          showStatus(true, "시안 반려 저장 완료: " + data.savedPath + "\\n메모와 제외 패턴 기준으로 재설계가 진행됩니다.");
        } else if (endpoint === "/api/feedback") {
          showStatus(true, "수정 요청 저장 완료: " + data.savedPath + "\\n에이전트가 다음 라운드 후보를 생성할 수 있습니다.");
        } else {
          showStatus(true, "디자인 환경 확정 & 컴파일 완료 (" + data.writtenFiles.length + "개 파일):\\n- " + data.writtenFiles.slice(0, 6).join("\\n- ") + (data.writtenFiles.length > 6 ? "\\n... 외 " + (data.writtenFiles.length - 6) + "개" : ""));
        }
      } catch (err) {
        showStatus(false, "요청 실패: " + String(err));
      }
    }

    function wireInteractions() {
      document.querySelectorAll("[data-view-mode]").forEach((btn) => {
        btn.addEventListener("click", () => {
          state.viewMode = btn.dataset.viewMode;
          renderAll();
        });
      });
      document.querySelectorAll("[data-draft-width]").forEach((btn) => {
        btn.addEventListener("click", () => {
          state.draftWidth = btn.dataset.draftWidth;
          renderDraftStage();
        });
      });
      document.getElementById("modeLightBtn").addEventListener("click", () => {
        state.colorMode = "light";
        document.getElementById("modeLightBtn").classList.add("active");
        document.getElementById("modeDarkBtn").classList.remove("active");
        renderAll();
      });
      document.getElementById("modeDarkBtn").addEventListener("click", () => {
        state.colorMode = "dark";
        document.getElementById("modeDarkBtn").classList.add("active");
        document.getElementById("modeLightBtn").classList.remove("active");
        renderAll();
      });
      document.getElementById("reduceMotionBtn").addEventListener("click", (e) => {
        state.reduceMotion = !state.reduceMotion;
        e.target.classList.toggle("active", state.reduceMotion);
        e.target.textContent = "Reduce Motion: " + (state.reduceMotion ? "ON" : "OFF");
        renderAll();
      });
      document.getElementById("holdFeedbackBtn").addEventListener("click", () => postAction("/api/hold", "hold"));
      document.getElementById("rejectFeedbackBtn").addEventListener("click", () => {
        if (window.confirm("현재 시안을 반려하고 재설계 피드백을 기록할까요?")) {
          void postAction("/api/reject", "reject");
        }
      });
      document.getElementById("saveFeedbackBtn").addEventListener("click", () => postAction("/api/feedback", "revise"));
      document.getElementById("finalizeBtn").addEventListener("click", () => postAction("/api/finalize"));
      document.getElementById("notesBox").addEventListener("input", () => scheduleLiveSync());

      const wrap = document.getElementById("canvasWrap");
      wrap.addEventListener("pointerdown", (e) => {
        state.orbit.dragging = true;
        state.orbit.lastX = e.clientX;
        state.orbit.lastY = e.clientY;
        wrap.setPointerCapture(e.pointerId);
      });
      wrap.addEventListener("pointermove", (e) => {
        if (!state.orbit.dragging) return;
        const dx = e.clientX - state.orbit.lastX;
        const dy = e.clientY - state.orbit.lastY;
        state.orbit.lastX = e.clientX;
        state.orbit.lastY = e.clientY;
        state.orbit.yaw += dx * 0.01;
        state.orbit.pitch = clamp(state.orbit.pitch + dy * 0.01, -0.35, 1.25);
        render3DViewport();
      });
      wrap.addEventListener("pointerup", () => { state.orbit.dragging = false; });
      wrap.addEventListener("wheel", (e) => {
        e.preventDefault();
        state.orbit.zoom = clamp(state.orbit.zoom - e.deltaY * 0.001, 0.6, 1.8);
        render3DViewport();
      }, { passive: false });
      document.getElementById("resetCamBtn").addEventListener("click", () => {
        state.orbit.yaw = 0.62;
        state.orbit.pitch = 0.44;
        state.orbit.zoom = 1.0;
        render3DViewport();
      });
      window.addEventListener("resize", () => { if (state.dials3D) render3DViewport(); });

      const modal = document.getElementById("studioAppModal");
      const openBtn = document.getElementById("openStudioAppTrigger");
      const closeBtn = document.getElementById("closeStudioAppModal");
      const directLink = document.getElementById("openStudioAppDirectLink");
      const qrImg = document.getElementById("studioAppQrImg");
      const modalNote = document.getElementById("studioAppModalNote");
      const copyAppBtn = document.getElementById("copyAppUrlBtn");
      const copyWebBtn = document.getElementById("copyWebUrlBtn");
      let activeConnectInfo = null;
      let activeQrBlobUrl = null;

      openBtn.addEventListener("click", async () => {
        modal.classList.add("open");
        modalNote.textContent = "연결 정보를 불러오는 중...";
        try {
          const infoRes = await apiFetch("/api/review/connect-info");
          if (infoRes.ok) {
            activeConnectInfo = await infoRes.json();
            directLink.href = activeConnectInfo.appUrl;
            modalNote.textContent = activeConnectInfo.remoteUrl;
          }
          const qrRes = await apiFetch("/api/review/qr.svg");
          if (qrRes.ok) {
            const svgText = await qrRes.text();
            if (activeQrBlobUrl) URL.revokeObjectURL(activeQrBlobUrl);
            activeQrBlobUrl = URL.createObjectURL(new Blob([svgText], { type: "image/svg+xml" }));
            qrImg.src = activeQrBlobUrl;
          }
        } catch (err) {
          modalNote.textContent = "연결 정보 로드 실패: " + String(err);
        }
      });

      const closeModal = () => { modal.classList.remove("open"); };
      closeBtn.addEventListener("click", closeModal);
      modal.addEventListener("click", (e) => { if (e.target === modal) closeModal(); });

      const copyText = async (btn, text, fallbackLabel) => {
        if (!text) return;
        try {
          await navigator.clipboard.writeText(text);
          const orig = btn.textContent;
          btn.textContent = "복사됨!";
          setTimeout(() => { btn.textContent = orig; }, 1400);
        } catch {
          modalNote.textContent = text;
          btn.textContent = fallbackLabel;
        }
      };

      copyAppBtn.addEventListener("click", () => {
        copyText(copyAppBtn, activeConnectInfo && activeConnectInfo.appUrl, "아래 주소 선택");
      });
      copyWebBtn.addEventListener("click", () => {
        copyText(copyWebBtn, activeConnectInfo && activeConnectInfo.remoteUrl, "아래 주소 선택");
      });
    }

    async function boot() {
      const urlParams = new URLSearchParams(window.location.search);
      const tokenParam = urlParams.get("t");
      if (tokenParam) {
        state.reviewToken = tokenParam;
        urlParams.delete("t");
        const remaining = urlParams.toString();
        const cleanUrl = window.location.pathname + (remaining ? "?" + remaining : "") + window.location.hash;
        window.history.replaceState({}, "", cleanUrl);
      }

      wireInteractions();
      const res = await apiFetch("/api/session");
      if (res.status === 401) {
        showStatus(false, "인증 오류 (401): 유효한 원격 검토 링크(?t=...)로 다시 열어 주세요.");
        return;
      }
      const data = await res.json();
      if (!res.ok) {
        showStatus(false, "세션 로드 실패: " + (data.error || res.statusText));
        return;
      }
      state.session = data.session;
      state.drafts = Array.isArray(data.drafts) ? data.drafts : [];
      state.reviewStatus = data.reviewStatus || null;
      if (state.drafts.length > 0) {
        state.viewMode = "draft";
        state.activeDraftId = state.drafts[0].id;
      }
      const initial = data.feedback?.selectedCandidateId || data.session.candidates[0].id;
      const cand = data.session.candidates.find((c) => c.id === initial) || data.session.candidates[0];
      state.selectedId = cand.id;
      state.dials = data.feedback?.dials ? { ...data.feedback.dials } : { ...cand.defaultDials };
      state.dials3D = data.feedback?.dials3D
        ? { ...data.feedback.dials3D }
        : (cand.default3D ? { ...cand.default3D } : null);
      if (Array.isArray(data.feedback?.rejectedPatterns)) {
        state.rejected = new Set(data.feedback.rejectedPatterns);
      }
      if (typeof data.feedback?.notes === "string") {
        document.getElementById("notesBox").value = data.feedback.notes;
      }
      renderAll();
      connectLiveEvents();
    }

    boot();
  </script>
</body>
</html>
`;
}
