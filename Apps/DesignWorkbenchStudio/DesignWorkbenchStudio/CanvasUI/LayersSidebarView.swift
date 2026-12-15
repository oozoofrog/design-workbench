#if os(iOS)
import SwiftUI

struct LayersSidebarView: View {
    @Bindable var editor: CanvasEditorStore
    @State private var renamingNodeId: UUID?
    @State private var renameDraft: String = ""
    @State private var collapsedIds: Set<UUID> = []

    var body: some View {
        VStack(spacing: 0) {
            // Pages section
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Pages")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        editor.addPage()
                    } label: {
                        Image(systemName: "plus")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .help("새 페이지 추가")
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)

                ForEach(editor.document.pages) { page in
                    let isActive = page.id == editor.document.activePageId
                    HStack {
                        Image(systemName: "doc.plaintext")
                            .font(.caption)
                            .foregroundStyle(isActive ? Color.accentColor : .secondary)
                        Text(page.name)
                            .font(.subheadline.weight(isActive ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer()
                        if let cid = page.candidateId, !cid.isEmpty {
                            Text(cid)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(isActive ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editor.selectPage(page.id)
                    }
                    .contextMenu {
                        if editor.document.pages.count > 1 {
                            Button("페이지 삭제", role: .destructive) {
                                editor.deletePage(page.id)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 8)

            Divider()

            // Component Masters library quick insert strip
            if !editor.componentMasters.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Components")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(editor.componentMasters) { master in
                                Button {
                                    editor.instantiateComponent(master.id)
                                } label: {
                                    Label(master.name, systemImage: "diamond.fill")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(Color(red: 0.59, green: 0.28, blue: 1.0))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .help("클릭해 인스턴스 배치")
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

                Divider()
            }

            // Layers Header
            HStack {
                Text("Layers")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(editor.activePage.nodes.count)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // Hierarchical Layer Tree (top-to-bottom visual stack)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(editor.activePage.rootNodeIds.reversed(), id: \.self) { rootId in
                        layerSubtree(nodeId: rootId, depth: 0)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
            }
        }
        .frame(minWidth: 210, idealWidth: 236, maxWidth: 270)
        .background(.background.opacity(0.95))
    }

    private func layerSubtree(nodeId: UUID, depth: Int) -> AnyView {
        guard let node = editor.activePage.nodes[nodeId] else {
            return AnyView(EmptyView())
        }
        let hasChildren = !node.childIds.isEmpty
        let isCollapsed = collapsedIds.contains(nodeId)
        let isSelected = editor.selectedNodeIds.contains(nodeId)
        let isComp = node.kind.isComponent
        let hasTokenBinding = !node.fills.compactMap(\.tokenRef).isEmpty
            || node.radiusTokenRef != nil
            || node.spacingTokenRef != nil

        return AnyView(
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Spacer().frame(width: CGFloat(depth) * 14)

                    if hasChildren {
                        Button {
                            if isCollapsed { collapsedIds.remove(nodeId) } else { collapsedIds.insert(nodeId) }
                        } label: {
                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, height: 14)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Spacer().frame(width: 14)
                    }

                    Image(systemName: node.kind.systemImage)
                        .font(.system(size: 11))
                        .foregroundStyle(isComp ? Color(red: 0.59, green: 0.28, blue: 1.0) : (isSelected ? Color.accentColor : .secondary))
                        .frame(width: 14)

                    if renamingNodeId == nodeId {
                        TextField("이름", text: $renameDraft)
                            .font(.caption)
                            .textFieldStyle(.plain)
                            .onSubmit {
                                editor.renameNode(nodeId, name: renameDraft)
                                renamingNodeId = nil
                            }
                    } else {
                        Text(node.name)
                            .font(.caption.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(node.visible ? .primary : .tertiary)
                            .lineLimit(1)
                            .onTapGesture(count: 2) {
                                renamingNodeId = nodeId
                                renameDraft = node.name
                            }
                    }

                    Spacer()

                    if hasTokenBinding {
                        Circle()
                            .fill(Color.accentColor.opacity(0.75))
                            .frame(width: 5, height: 5)
                            .help("Design Workbench 토큰 바인딩됨")
                    }

                    Button {
                        editor.toggleLock(nodeId)
                    } label: {
                        Image(systemName: node.locked ? "lock.fill" : "lock.open")
                            .font(.system(size: 10))
                            .foregroundStyle(node.locked ? Color.orange : Color.secondary.opacity(0.5))
                    }
                    .buttonStyle(.plain)

                    Button {
                        editor.toggleVisibility(nodeId)
                    } label: {
                        Image(systemName: node.visible ? "eye" : "eye.slash")
                            .font(.system(size: 10))
                            .foregroundStyle(node.visible ? Color.secondary.opacity(0.7) : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    isSelected ? Color.accentColor.opacity(0.16) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6)
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    editor.selectedNodeIds = [nodeId]
                }
                .contextMenu {
                    Button("앞으로 이동") { editor.reorderLayer(nodeId: nodeId, delta: 1) }
                    Button("뒤로 이동") { editor.reorderLayer(nodeId: nodeId, delta: -1) }
                    Button("이름 바꾸기") {
                        renamingNodeId = nodeId
                        renameDraft = node.name
                    }
                    Divider()
                    if node.parentId != nil {
                        Button("최상위로 꺼내기") { editor.reparentLayer(nodeId: nodeId, newParentId: nil) }
                    }
                    Button("삭제", role: .destructive) {
                        editor.selectedNodeIds = [nodeId]
                        editor.deleteSelection()
                    }
                }

                if hasChildren && !isCollapsed {
                    ForEach(node.childIds.reversed(), id: \.self) { cid in
                        layerSubtree(nodeId: cid, depth: depth + 1)
                    }
                }
            }
        )
    }
}
#endif
