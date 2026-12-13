import CoreGraphics
import Foundation
import SwiftUI

/// Resolves Design Workbench semantic tokens (`ResolvedStudioTheme?`) against canvas nodes,
/// gracefully falling back to each node's literal colors/radii/spacing/typography when no session is attached.
enum CanvasTokenBinding {
    static func resolveColor(token: SemanticColorTokenKey?, fallback: CanvasRGBA, theme: ResolvedStudioTheme?) -> CanvasRGBA {
        guard let token, let theme else { return fallback }
        let hex: String = switch token {
        case .canvas: theme.scheme.canvas
        case .surface: theme.scheme.surface
        case .surfaceElevated: theme.scheme.surfaceElevated
        case .textPrimary: theme.scheme.textPrimary
        case .textSecondary: theme.scheme.textSecondary
        case .border: theme.scheme.border
        case .borderStrong: theme.scheme.borderStrong
        case .accent: theme.scheme.accent
        case .accentForeground: theme.scheme.accentForeground
        case .danger: theme.scheme.danger
        case .success: theme.scheme.success
        case .warning: theme.scheme.warning
        }
        return CanvasRGBA(hex: hex, alpha: fallback.a) ?? fallback
    }

    static func resolvePaint(_ paint: PaintLayer, theme: ResolvedStudioTheme?) -> PaintLayer {
        var resolved = paint
        switch paint.kind {
        case let .solid(rgba):
            let color = resolveColor(token: paint.tokenRef, fallback: rgba, theme: theme)
            resolved.kind = .solid(color)
        case var .linearGradient(grad):
            grad.stops = grad.stops.map { stop in
                var s = stop
                s.color = resolveColor(token: stop.tokenRef ?? paint.tokenRef, fallback: stop.color, theme: theme)
                return s
            }
            resolved.kind = .linearGradient(grad)
        case var .radialGradient(grad):
            grad.stops = grad.stops.map { stop in
                var s = stop
                s.color = resolveColor(token: stop.tokenRef ?? paint.tokenRef, fallback: stop.color, theme: theme)
                return s
            }
            resolved.kind = .radialGradient(grad)
        }
        return resolved
    }

    static func resolvedFills(for node: CanvasNode, theme: ResolvedStudioTheme?) -> [PaintLayer] {
        node.fills.filter(\.enabled).map { resolvePaint($0, theme: theme) }
    }

    static func resolvedStrokes(for node: CanvasNode, theme: ResolvedStudioTheme?) -> [StrokeLayer] {
        node.strokes.filter(\.enabled).map { stroke in
            var copy = stroke
            copy.paint = resolvePaint(stroke.paint, theme: theme)
            if let theme {
                switch stroke.paint.tokenRef {
                case .border: copy.width = Double(theme.borderWidth)
                case .borderStrong: copy.width = Double(theme.strongBorderWidth)
                default: break
                }
            }
            return copy
        }
    }

    static func resolvedCornerRadii(for node: CanvasNode, theme: ResolvedStudioTheme?) -> CornerRadii {
        guard let ref = node.radiusTokenRef, let theme else {
            return node.cornerRadius
        }
        let value: Double = switch ref {
        case .sm: Double(theme.radiusSM)
        case .md: Double(theme.radiusMD)
        case .lg: Double(theme.radiusLG)
        }
        return .all(value)
    }

    static func resolveSpacing(_ token: SpacingTokenKey?, fallback: Double, theme: ResolvedStudioTheme?) -> Double {
        guard let token, let theme else { return fallback }
        return switch token {
        case .xs: Double(theme.spacingXS)
        case .sm: Double(theme.spacingSM)
        case .md: Double(theme.spacingMD)
        case .lg: Double(theme.spacingLG)
        case .panelPadding: Double(theme.panelPadding)
        case .rowGap: Double(theme.rowGap)
        }
    }

    static func resolvedAutoLayout(for node: CanvasNode, theme: ResolvedStudioTheme?) -> AutoLayoutConfig? {
        guard var config = node.autoLayout else { return nil }
        let spacingRef = config.spacingTokenRef ?? node.spacingTokenRef
        if let spacingRef {
            config.gap = resolveSpacing(spacingRef, fallback: config.gap, theme: theme)
        }
        if let theme {
            let scale = Double(theme.densityScale)
            func scaled(_ v: Double) -> Double { max(0, (v * scale * 2).rounded() / 2) }
            config.padding = EdgeInsetsData(
                top: scaled(config.padding.top), right: scaled(config.padding.right),
                bottom: scaled(config.padding.bottom), left: scaled(config.padding.left))
            if spacingRef == nil || theme == nil { config.gap = scaled(config.gap) }
        }
        return config
    }

    static func resolvedTypography(for data: TextNodeData, theme: ResolvedStudioTheme?) -> TextNodeData {
        guard let ref = data.textStyleTokenRef, let theme else { return data }
        var copy = data
        copy.fontSize = switch ref {
        case .caption: Double(theme.captionSize)
        case .body: Double(theme.bodySize)
        case .callout: Double(theme.calloutSize)
        case .headline: Double(theme.headlineSize)
        case .title: Double(theme.titleSize)
        case .display: Double(theme.displaySize)
        }
        switch theme.fontDesign {
        case .serif:
            copy.fontFamily = "New York"
        case .monospaced:
            copy.fontFamily = "SF Mono"
        case .rounded:
            copy.fontFamily = "SF Pro Rounded"
        case .default:
            copy.fontFamily = "SF Pro Text"
        @unknown default:
            break
        }
        return copy
    }
}
