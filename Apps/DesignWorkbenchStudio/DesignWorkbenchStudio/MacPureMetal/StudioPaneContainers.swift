#if os(macOS)
import AppKit
import Metal
import Swiftal

/// Split-view pane that shows exactly one child view controller at a time, pinned to all four edges.
///
/// Swapping detaches the previous child (view and parent link) before attaching the next, so a controller is never
/// attached to two parents. Children are owned by the caller and can be shown again later with their state intact.
@MainActor
final class StudioPaneContainerViewController: NSViewController {
    private let paneIdentifier: String
    private(set) var current: NSViewController?

    init(identifier: String) {
        paneIdentifier = identifier
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
        root.setAccessibilityIdentifier(paneIdentifier)
        view = root
    }

    /// Shows `child` (no-op when it is already shown).
    func show(_ child: NSViewController) {
        _ = view
        guard current !== child else { return }
        if let previous = current {
            previous.view.removeFromSuperview()
            previous.removeFromParent()
        }
        // A controller shown elsewhere (for example inside the Canvas inspector's Tokens tab) is moved here.
        if child.parent != nil {
            child.view.removeFromSuperview()
            child.removeFromParent()
        }
        addChild(child)
        let content = child.view
        content.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        current = child
    }
}

/// Plain AppKit placeholder for panes with nothing to show.
@MainActor
final class StudioPlaceholderViewController: NSViewController {
    private let message: String

    init(message: String) {
        self.message = message
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        let label = NSTextField(wrappingLabelWithString: message)
        label.alignment = .center
        label.textColor = .secondaryLabelColor
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            label.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -32),
        ])
        view = root
    }
}

/// Center-stage `.scene3D`: hosts `Scene3DMetalView` on the shared Swiftal Metal device.
@MainActor
final class Scene3DMetalViewController: NSViewController {
    static let emptyMessage = "3D 다이얼이 설정되지 않았습니다."

    private(set) var sceneView: Scene3DMetalView?
    private let emptyLabel = NSTextField(wrappingLabelWithString: Scene3DMetalViewController.emptyMessage)
    private(set) var lastConfiguration: (theme: ResolvedStudioTheme, dials: Scene3DDials, grayscale: Bool)?

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        // Share the Swiftal device so 3D and 2D panes use one GPU. The Swiftal context keeps its command queue
        // internal, so the renderer creates its own queue on that device.
        let device: MTLDevice? = try? SwiftalMetalContext.shared().device
        let scene = Scene3DMetalView(frame: root.bounds, device: device)
        scene.translatesAutoresizingMaskIntoConstraints = false
        sceneView = scene

        emptyLabel.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.isSelectable = false
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(scene)
        root.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            scene.topAnchor.constraint(equalTo: root.topAnchor),
            scene.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            scene.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scene.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            emptyLabel.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -48),
        ])
        view = root
        syncVisibility()
    }

    /// Applies the live theme, 3D dials and grayscale silhouette. `nil` theme or dials show the empty state.
    func update(theme: ResolvedStudioTheme?, dials: Scene3DDials?, grayscale: Bool) {
        _ = view
        if let theme, let dials {
            let unchanged = lastConfiguration.map { $0.theme == theme && $0.dials == dials && $0.grayscale == grayscale } ?? false
            if !unchanged {
                lastConfiguration = (theme, dials, grayscale)
                sceneView?.update(theme: theme, dials: dials, grayscale: grayscale)
            }
        } else {
            lastConfiguration = nil
        }
        syncVisibility()
    }

    private func syncVisibility() {
        let configured = lastConfiguration != nil
        sceneView?.isHidden = !configured
        emptyLabel.isHidden = configured
    }
}
#endif
