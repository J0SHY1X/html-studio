import AppKit
import Combine
import HTMLStudioCore
import SwiftUI
import UniformTypeIdentifiers

private let htmlStudioAutoSaveHeartbeat = Timer.publish(
    every: 5,
    on: .main,
    in: .common
).autoconnect()

enum WorkspaceMode: String, CaseIterable, Identifiable {
    case editor = "源码"
    case split = "分屏"
    case preview = "预览"

    var id: Self { self }
}

private enum ActiveEditorSurface {
    case source
    case design
}

struct ContentView: View {
    @ObservedObject var workspace: DocumentWorkspace

    var body: some View {
        GeometryReader { geometry in
            DocumentEditorView(
                workspace: workspace,
                document: workspace.activeDocument
            )
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

private struct DocumentEditorView: View {
    @ObservedObject var workspace: DocumentWorkspace
    @ObservedObject var document: EditorDocument
    @StateObject private var codeEditorController = CodeEditorController()
    @AppStorage(AutoSavePreferences.intervalKey) private var autoSaveSeconds = 0.0

    @State private var mode: WorkspaceMode = .split
    @State private var showSidebar = true
    @State private var showError = false
    @State private var errorMessage = ""
    @State private var showHistory = false
    @State private var showComments = false
    @State private var designEditing = true
    @State private var activeEditorSurface: ActiveEditorSurface = .design
    @State private var isPreparingPrint = false
    @State private var showFindBar = false
    @State private var showReplaceField = false
    @State private var findQuery = ""
    @State private var replacementText = ""
    @State private var matchCase = false
    @State private var findStatusText = "输入查找内容"
    @State private var insertionKind: HTMLComponentKind?
    @State private var componentSelection = ""
    @State private var componentSurface: ActiveEditorSurface = .design
    @State private var componentDocumentID: UUID?
    @State private var lastAutoSaveAt = Date.distantPast
    @State private var isAutoSaving = false
    @FocusState private var findFieldFocused: Bool

    private let conversionService = ConversionService.shared

    var body: some View {
        editorWithCommands
            .sheet(isPresented: $showHistory) {
                HistoryView(document: document)
            }
            .sheet(item: $insertionKind) { kind in
                ComponentInsertView(kind: kind, selectedText: componentSelection) { html, action in
                    guard componentDocumentID == document.id else { return }
                    if componentSurface == .source {
                        codeEditorController.insertHTML(html)
                    } else {
                        document.designController.insertComponent(html, action: action)
                    }
                }
            }
            .alert("HTML Studio", isPresented: $showError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
    }

    private var editorWithCommands: some View {
        editorWithEditingCommands
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioFind)) { _ in
                openFindBar(replacing: false)
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioFindAndReplace)) { _ in
                openFindBar(replacing: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioFindNext)) { _ in
                if showFindBar, !findQuery.isEmpty {
                    performFind()
                } else {
                    openFindBar(replacing: false)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioFindPrevious)) { _ in
                if showFindBar, !findQuery.isEmpty {
                    performFind(backwards: true)
                } else {
                    openFindBar(replacing: false)
                }
            }
            .onChange(of: findQuery) { _ in
                if showFindBar { performFind(reset: true) }
            }
            .onChange(of: matchCase) { _ in
                if showFindBar { performFind(reset: true) }
            }
    }

    private var editorWithEditingCommands: some View {
        editorWithExportCommands
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioShowHistory)) { _ in
                showHistory = true
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioUndo)) { _ in
                performUndo()
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioRedo)) { _ in
                performRedo()
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioPastePlainText)) { _ in
                performPastePlainText()
            }
    }

    private var editorWithExportCommands: some View {
        editorWithFileCommands
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioExportMarkdown)) { _ in
                synchronizeDesign(document, completion: exportMarkdown)
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioExportDOCX)) { _ in
                synchronizeDesign(document, completion: exportDOCX)
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioExportPDF)) { _ in
                synchronizeDesign(document, completion: exportPDF)
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioPrint)) { _ in
                synchronizeDesign(document, completion: printDocument)
            }
    }

    private var editorWithFileCommands: some View {
        editorLayout
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioNewDocument)) { _ in
                newDocumentAfterDesignSync()
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioOpenDocument)) { _ in
                openFromPanel()
            }
            .onReceive(workspace.$openNotices) { notices in
                guard !notices.isEmpty else { return }
                // Present import prompts and errors only once the editor is mounted.
                DispatchQueue.main.async {
                    for notice in workspace.takeOpenNotices() {
                        switch notice {
                        case .importedMarkdown(let opened): offerHTMLSave(opened)
                        case .failed(let error): present(error)
                        }
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioSaveDocument)) { _ in
                saveAfterDesignSync(document)
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioSaveDocumentAs)) { _ in
                saveAsAfterDesignSync(document)
            }
            .onReceive(htmlStudioAutoSaveHeartbeat) { date in
                performAutoSaveIfDue(at: date)
            }
            .onReceive(NotificationCenter.default.publisher(for: .htmlStudioAutoSaveNow)) { _ in
                performAutoSaveNow()
            }
    }

    private var editorLayout: some View {
        VStack(spacing: 0) {
            header
            Divider()
            tabBar
            Divider()

            if showFindBar {
                findReplaceBar
                Divider()
            }

            HSplitView {
                if showSidebar {
                    sidebar
                        .frame(minWidth: 190, idealWidth: 220, maxWidth: 280)
                }

                VStack(spacing: 0) {
                    if mode != .editor && designEditing {
                        DesignToolbar(
                            controller: document.designController,
                            onInsertComponent: { openComponent($0, surface: .design) }
                        )
                        Divider()
                    }
                    workspaceView
                }
                .frame(minWidth: 488)
                if showComments {
                    CommentPanel(controller: document.designController, isEditable: designEditing)
                        .frame(minWidth: 210, idealWidth: 250, maxWidth: 300)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)

            Divider()
            statusBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .navigationTitle(document.displayName + (document.isDirty ? " — 已修改" : ""))
        .onChange(of: mode) { newMode in
            if newMode != .split { activeEditorSurface = newMode == .editor ? .source : .design }
        }
        .onChange(of: document.id) { _ in
            document.designController.setCommentsVisible(showComments)
        }
        .onAppear {
            // HTMLPreview already loads the document's current HTML when it is
            // created. Cancel a delayed source-preview refresh that may have
            // been queued before this view existed; otherwise it can reload
            // the page just after the user begins editing and discard that edit.
            document.cancelPendingPreviewReload()
            ApplicationCloseCoordinator.shared.reset()
            ApplicationCloseCoordinator.shared.requestHandler = { completion in
                requestApplicationClose(completion: completion)
            }
        }
        .onChange(of: document.previewRevision) { _ in
            document.designController.scheduleHTMLLoad(document.html, baseURL: document.baseURL)
        }
        .onDisappear {
            workspace.persistAllDrafts()
        }
        .background(WindowCloseGuard())
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerActions(compact: false)
            headerActions(compact: true)
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(.bar)
    }

    private func headerActions(compact: Bool) -> some View {
        HStack(spacing: 3) {
            StudioButton("大纲", icon: "sidebar.left", iconOnly: compact, selected: showSidebar,
                         help: showSidebar ? "向左折叠大纲" : "展开大纲") {
                showSidebar.toggle()
            }
            StudioDivider()
            StudioButton("新建", icon: "doc.badge.plus", help: "新建 HTML（⌘N）") {
                newDocumentAfterDesignSync()
            }
            StudioButton("打开", icon: "folder", help: "打开文件（⌘O）", action: openFromPanel)
            StudioButton("保存", icon: "square.and.arrow.down", primary: true, help: "保存（⌘S）") {
                saveAfterDesignSync(document)
            }
            StudioDivider()
            StudioButton("撤销", icon: "arrow.uturn.backward", iconOnly: compact, help: "撤销（⌘Z）", action: performUndo)
            StudioButton("重做", icon: "arrow.uturn.forward", iconOnly: compact, help: "重做（⇧⌘Z）", action: performRedo)
            StudioDivider()
            StudioButton("组件", icon: "plus.square.on.square", help: "插入链接、按钮、图片等组件") {
                openComponent(.link)
            }
            .disabled(!designEditing && mode != .editor && activeEditorSurface == .design)
            StudioButton("查找", icon: "magnifyingglass", iconOnly: compact, help: "查找（⌘F）") {
                openFindBar(replacing: false)
            }
            StudioButton("批注", icon: "text.bubble", selected: showComments, help: "显示或隐藏批注与文字标记") {
                showComments.toggle()
                document.designController.setCommentsVisible(showComments)
            }
            Spacer(minLength: 8)
            Picker("工作区", selection: Binding(get: { mode }, set: { next in
                document.synchronizeDesign { mode = next }
            })) {
                ForEach(WorkspaceMode.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: compact ? 156 : 180)
            Spacer(minLength: 8)
            StudioButton("历史", icon: "clock.arrow.circlepath", iconOnly: compact, help: "修改历史（⌥⌘H）") {
                showHistory = true
            }
            StudioButton("打印", icon: "printer", iconOnly: compact, help: isPreparingPrint ? "准备打印" : "打印（⌘P）", action: { synchronizeDesign(document, completion: printDocument) })
                .disabled(isPreparingPrint)
            StudioDivider()
            Menu {
                Button("Markdown (.md)…", action: { synchronizeDesign(document, completion: exportMarkdown) })
                Button("Word (.docx)…", action: { synchronizeDesign(document, completion: exportDOCX) })
                Button("PDF (.pdf)…", action: { synchronizeDesign(document, completion: exportPDF) })
            } label: {
                Label("转换", systemImage: "arrow.triangle.2.circlepath")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.horizontal, 5)
        }
        .lineLimit(1)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(workspace.documents) { item in
                            DocumentTabItem(
                                document: item,
                                isSelected: item.id == workspace.selectedDocumentID,
                                onSelect: { selectAfterDesignSync(item) },
                                onClose: { requestClose(item) }
                            )
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                }
                .onAppear { reader.scrollTo(workspace.selectedDocumentID) }
                .onChange(of: workspace.selectedDocumentID) { reader.scrollTo($0) }
            }

            Divider()
                .frame(height: 22)

            Button {
                newDocumentAfterDesignSync()
            } label: {
                Image(systemName: "plus")
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(.borderless)
            .help("新建标签页")
            .padding(.horizontal, 6)
        }
        .frame(height: 36)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var findReplaceBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                Label(
                    activeEditorSurface == .source ? "源码" : "页面",
                    systemImage: activeEditorSurface == .source
                        ? "chevron.left.forwardslash.chevron.right"
                        : "doc.text.magnifyingglass"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)

                TextField("查找", text: $findQuery)
                    .textFieldStyle(.roundedBorder)
                    .focused($findFieldFocused)
                    .onSubmit { performFind() }
                    .frame(minWidth: 180, idealWidth: 300, maxWidth: 440)

                Button(action: { performFind(backwards: true) }) {
                    Image(systemName: "chevron.up")
                }
                .help("查找上一个（⇧⌘G）")
                .disabled(findQuery.isEmpty)

                Button(action: { performFind() }) {
                    Image(systemName: "chevron.down")
                }
                .help("查找下一个（⌘G）")
                .disabled(findQuery.isEmpty)

                Toggle("区分大小写", isOn: $matchCase)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                Text(findStatusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(minWidth: 72, alignment: .leading)

                Spacer(minLength: 4)

                Button {
                    showReplaceField.toggle()
                } label: {
                    Image(systemName: showReplaceField ? "chevron.up.square" : "chevron.down.square")
                }
                .help(showReplaceField ? "隐藏替换栏" : "显示替换栏")

                Button(action: closeFindBar) {
                    Image(systemName: "xmark")
                }
                .help("关闭查找栏（Esc）")
            }

            if showReplaceField {
                HStack(spacing: 7) {
                    Text("替换为")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 62, alignment: .leading)

                    TextField("替换内容", text: $replacementText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { replaceCurrentMatch() }
                        .frame(minWidth: 180, idealWidth: 300, maxWidth: 440)

                    Button("替换", action: replaceCurrentMatch)
                        .disabled(findQuery.isEmpty || !canReplaceInActiveSurface)
                    Button("全部替换", action: replaceAllMatches)
                        .disabled(findQuery.isEmpty || !canReplaceInActiveSurface)
                    Spacer()
                }
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
        .onExitCommand(perform: closeFindBar)
    }

    private var canReplaceInActiveSurface: Bool {
        activeEditorSurface == .source || designEditing
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("文档")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)

                Label(document.displayName, systemImage: "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(document.displayName)

                if let url = document.fileURL {
                    Text(url.deletingLastPathComponent().path)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                        .help(url.path)
                } else {
                    Text("尚未保存")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Label(
                    "\(document.changeLogEntries.count) 条修改记录",
                    systemImage: "clock.arrow.circlepath"
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            .padding(14)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("页面大纲").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { withAnimation { showSidebar = false } } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.borderless).help("向左折叠大纲").accessibilityLabel("向左折叠大纲")
                }

                if document.outlineItems.isEmpty {
                    Text("添加 h1–h6 标题后会显示大纲")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(alignment: .leading, spacing: 7) {
                            ForEach(Array(document.outlineItems.enumerated()), id: \.offset) { index, item in
                                Button {
                                    document.designController.scrollToHeading(at: index)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text("H\(item.level)")
                                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .frame(width: 18)
                                        Text(item.title)
                                            .font(.caption)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(item.title)
                                .padding(.leading, CGFloat(max(0, item.level - 1)) * 7)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .layoutPriority(1)

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Label("转换引擎", systemImage: "gearshape.2")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if workspace.hasRecoverableDraft {
                    Button("恢复未保存草稿") { workspace.restoreLatestDraft() }
                        .font(.caption)
                }
                Text(conversionService.conversionStatus)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var workspaceView: some View {
        switch mode {
        case .editor:
            editorPane
        case .preview:
            previewPane
        case .split:
            HSplitView {
                editorPane
                    .frame(minWidth: 180)
                previewPane
                    .frame(minWidth: 260)
            }
        }
    }

    private var editorPane: some View {
        VStack(spacing: 0) {
            paneTitle("HTML 源码", icon: "chevron.left.forwardslash.chevron.right")
            Divider()
            CodeEditor(text: Binding(
                get: { document.html },
                set: { document.updateHTML($0) }
            ), controller: codeEditorController) {
                activeEditorSurface = .source
            }
            .id(document.id)
        }
    }

    private var previewPane: some View {
        VStack(spacing: 0) {
            PreviewHeading(controller: document.designController, isEditable: $designEditing)
            Divider()

            HTMLPreview(
                html: document.html,
                onHTMLChange: { html, action in
                    document.updateHTMLFromDesign(html, action: action)
                },
                onDesignDirty: { _ in
                    document.markDesignDirty()
                },
                baseURL: document.baseURL,
                isEditable: designEditing,
                controller: document.designController,
                onFocus: {
                    activeEditorSurface = .design
                }
            )
            .id(document.id)
        }
    }

    private func paneTitle(_ title: String, icon: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title)
                .font(.caption)
                .fontWeight(.medium)
            Spacer()
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func openComponent(_ kind: HTMLComponentKind, surface: ActiveEditorSurface? = nil) {
        let target = surface ?? (mode == .editor ? .source : (mode == .preview ? .design : activeEditorSurface))
        guard target == .source || (designEditing && document.designController.isReady) else { return }
        componentSurface = target
        componentDocumentID = document.id
        if target == .source {
            componentSelection = codeEditorController.selectedText
            insertionKind = kind
        } else {
            document.designController.selectedText { selection in
                componentSelection = selection
                insertionKind = kind
            }
        }
    }

    private func performUndo() {
        switch activeEditorSurface {
        case .source:
            codeEditorController.undo()
        case .design:
            document.designController.execute("undo")
        }
    }

    private func performRedo() {
        switch activeEditorSurface {
        case .source:
            codeEditorController.redo()
        case .design:
            document.designController.execute("redo")
        }
    }

    private func performPastePlainText() {
        switch activeEditorSurface {
        case .source:
            codeEditorController.pastePlainText()
        case .design:
            document.designController.pastePlainText()
        }
    }

    private func openFindBar(replacing: Bool) {
        showFindBar = true
        if replacing { showReplaceField = true }
        findStatusText = findQuery.isEmpty ? "输入查找内容" : findStatusText
        DispatchQueue.main.async {
            findFieldFocused = true
        }
    }

    private func closeFindBar() {
        showFindBar = false
        findFieldFocused = false
        codeEditorController.clearFind()
        document.designController.clearFind()
        findStatusText = "输入查找内容"
    }

    private func performFind(backwards: Bool = false, reset: Bool = false) {
        guard !findQuery.isEmpty else {
            codeEditorController.clearFind()
            document.designController.clearFind()
            findStatusText = "输入查找内容"
            return
        }
        let query = findQuery
        switch activeEditorSurface {
        case .source:
            let result = codeEditorController.find(
                query,
                matchCase: matchCase,
                backwards: backwards,
                reset: reset
            )
            updateFindStatus(result)
        case .design:
            document.designController.find(
                query,
                matchCase: matchCase,
                backwards: backwards,
                reset: reset
            ) { result in
                guard query == findQuery else { return }
                updateFindStatus(result)
            }
        }
    }

    private func replaceCurrentMatch() {
        guard !findQuery.isEmpty, canReplaceInActiveSurface else { return }
        let query = findQuery
        switch activeEditorSurface {
        case .source:
            updateFindStatus(codeEditorController.replaceCurrent(
                query: query,
                replacement: replacementText,
                matchCase: matchCase
            ))
        case .design:
            document.designController.replaceCurrent(
                query: query,
                replacement: replacementText,
                matchCase: matchCase
            ) { result in
                guard query == findQuery else { return }
                updateFindStatus(result)
            }
        }
    }

    private func replaceAllMatches() {
        guard !findQuery.isEmpty, canReplaceInActiveSurface else { return }
        let query = findQuery
        switch activeEditorSurface {
        case .source:
            updateFindStatus(codeEditorController.replaceAll(
                query: query,
                replacement: replacementText,
                matchCase: matchCase
            ))
        case .design:
            document.designController.replaceAll(
                query: query,
                replacement: replacementText,
                matchCase: matchCase
            ) { result in
                guard query == findQuery else { return }
                updateFindStatus(result)
            }
        }
    }

    private func updateFindStatus(_ result: EditorFindResult) {
        if result.replaced > 0 {
            findStatusText = result.total > 0
                ? "已替换 \(result.replaced) 处 · 尚有 \(result.total) 处"
                : "已替换 \(result.replaced) 处"
        } else if result.total == 0 {
            findStatusText = "未找到"
        } else {
            findStatusText = "\(max(1, result.current)) / \(result.total)"
        }
    }

    private var statusBar: some View {
        HStack(spacing: 14) {
            Circle()
                .fill(document.isDirty ? Color.orange : Color.green)
                .frame(width: 7, height: 7)
            Text(
                document.isDirty
                    ? "有未保存更改"
                    : (document.fileURL == nil ? "新文档" : "已保存")
            )

            Menu {
                ForEach(AutoSaveInterval.allCases) { interval in
                    Button {
                        configureAutoSave(interval)
                    } label: {
                        if interval.rawValue == autoSaveSeconds {
                            Label(interval.title, systemImage: "checkmark")
                        } else {
                            Text(interval.title)
                        }
                    }
                }
            } label: {
                Label(
                    "自动保存：\(AutoSaveInterval.from(seconds: autoSaveSeconds).title)",
                    systemImage: autoSaveSeconds > 0 ? "clock.badge.checkmark" : "clock"
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("定时写回已保存的 HTML；未命名文档会先要求另存")

            Spacer()

            Text("\(workspace.documents.count) 个标签页")
            Text("\(document.changeLogEntries.count) 条记录")
            Text("\(document.lineCount) 行")
            Text("\(document.characterCount) 字符")
            Text("UTF-8")
            Divider().frame(height: 14)
            PageZoomControls(controller: document.designController)
                .disabled(mode == .editor)
        }
        .font(.caption)
        .lineLimit(1)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(.bar)
    }

    private func openFromPanel() {
        synchronizeDesign(document) {
            presentOpenPanel()
        }
    }

    private func presentOpenPanel() {
        let panel = NSOpenPanel()
        panel.title = "在标签页中打开网页或文档"
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            UTType.html,
            UTType(filenameExtension: "htm") ?? .html,
            UTType(filenameExtension: "md") ?? .plainText,
            UTType(filenameExtension: "markdown") ?? .plainText,
            UTType(filenameExtension: "docx") ?? .data
        ]
        guard panel.runModal() == .OK else { return }
        workspace.openFiles(panel.urls)
    }

    private func offerHTMLSave(_ opened: EditorDocument) {
        let alert = NSAlert()
        alert.messageText = "是否将转换后的文档另存为 HTML？"
        alert.informativeText = "表格和页面样式将随 HTML 一起保存，原 Markdown 文件保持不变。"
        alert.addButton(withTitle: "另存为 HTML")
        alert.addButton(withTitle: "稍后保存")
        if alert.runModal() == .alertFirstButtonReturn { _ = saveAs(opened) }
    }

    private func requestClose(_ target: EditorDocument) {
        guard target.isDirty else {
            workspace.close(target)
            return
        }

        if autoSaveSeconds > 0, target.fileURL != nil {
            synchronizeDesign(target) {
                if save(target) { workspace.close(target) }
            }
            return
        }

        let alert = NSAlert()
        alert.messageText = "要保存对“\(target.displayName)”的更改吗？"
        alert.informativeText = "关闭标签页前可以保存；自动草稿和修改日志会继续保留。"
        alert.addButton(withTitle: target.fileURL == nil ? "另存为…" : "保存")
        alert.addButton(withTitle: "不保存并关闭")
        alert.addButton(withTitle: "取消")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            saveAfterDesignSync(target) { success in
                if success { workspace.close(target) }
            }
        case .alertSecondButtonReturn:
            workspace.close(target)
        default:
            break
        }
    }

    private func selectAfterDesignSync(_ target: EditorDocument) {
        guard target.id != document.id else { return }
        synchronizeDesign(document) {
            workspace.select(target)
        }
    }

    private func newDocumentAfterDesignSync() {
        synchronizeDesign(document) {
            workspace.newDocument()
        }
    }

    private func save(_ target: EditorDocument) -> Bool {
        do {
            if target.fileURL == nil {
                return saveAs(target)
            }
            try target.save()
            return true
        } catch {
            present(error)
            return false
        }
    }

    private func saveAfterDesignSync(
        _ target: EditorDocument,
        completion: ((Bool) -> Void)? = nil
    ) {
        synchronizeDesign(target) {
            let success = save(target)
            completion?(success)
        }
    }

    private func saveAsAfterDesignSync(
        _ target: EditorDocument,
        completion: ((Bool) -> Void)? = nil
    ) {
        synchronizeDesign(target) {
            completion?(saveAs(target))
        }
    }

    private func configureAutoSave(_ interval: AutoSaveInterval) {
        guard interval != .off else {
            autoSaveSeconds = 0
            lastAutoSaveAt = .distantPast
            return
        }

        if document.fileURL == nil {
            saveAsAfterDesignSync(document) { success in
                guard success else { return }
                autoSaveSeconds = interval.rawValue
                lastAutoSaveAt = Date()
            }
        } else {
            autoSaveSeconds = interval.rawValue
            lastAutoSaveAt = Date()
        }
    }

    private func performAutoSaveIfDue(at date: Date) {
        guard autoSaveSeconds > 0,
              date.timeIntervalSince(lastAutoSaveAt) >= autoSaveSeconds
        else { return }
        performAutoSaveNow(at: date)
    }

    private func performAutoSaveNow(at date: Date = Date()) {
        guard autoSaveSeconds > 0, !isAutoSaving else { return }
        isAutoSaving = true
        synchronizeDesign(workspace.activeDocument) {
            for item in workspace.documents where item.isDirty && item.fileURL != nil {
                do {
                    try item.save()
                } catch {
                    present(error)
                }
            }
            workspace.persistAllDrafts()
            lastAutoSaveAt = date
            isAutoSaving = false
        }
    }

    private func requestApplicationClose(completion: @escaping (Bool) -> Void) {
        synchronizeDesign(workspace.activeDocument) {
            if autoSaveSeconds > 0 {
                for item in workspace.documents where item.isDirty && item.fileURL != nil {
                    try? item.save()
                }
            }
            promptToResolveDirtyDocuments(
                Array(workspace.documents.filter(\.isDirty)),
                index: 0,
                completion: completion
            )
        }
    }

    private func promptToResolveDirtyDocuments(
        _ dirtyDocuments: [EditorDocument],
        index: Int,
        completion: @escaping (Bool) -> Void
    ) {
        guard index < dirtyDocuments.count else {
            workspace.persistAllDrafts()
            completion(true)
            return
        }

        let target = dirtyDocuments[index]
        guard target.isDirty else {
            promptToResolveDirtyDocuments(dirtyDocuments, index: index + 1, completion: completion)
            return
        }

        let alert = NSAlert()
        alert.messageText = "退出前保存“\(target.displayName)”吗？"
        alert.informativeText = autoSaveSeconds > 0
            ? "该文档尚未命名或自动保存未能写入，请选择如何处理。"
            : "自动保存未开启。可以保存/另存、不保存，或取消退出。"
        alert.addButton(withTitle: target.fileURL == nil ? "另存为…" : "保存")
        alert.addButton(withTitle: "不保存")
        alert.addButton(withTitle: "取消")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard save(target) else {
                completion(false)
                return
            }
            promptToResolveDirtyDocuments(dirtyDocuments, index: index + 1, completion: completion)
        case .alertSecondButtonReturn:
            promptToResolveDirtyDocuments(dirtyDocuments, index: index + 1, completion: completion)
        default:
            completion(false)
        }
    }

    private func synchronizeDesign(_ target: EditorDocument, completion: @escaping () -> Void) {
        target.synchronizeDesign(completion: completion)
    }

    private func saveAs(_ target: EditorDocument) -> Bool {
        let panel = NSSavePanel()
        panel.title = "保存 HTML"
        panel.nameFieldStringValue = target.displayName
        panel.allowedContentTypes = [.html]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        do {
            let destination = url.pathExtension.isEmpty
                ? url.appendingPathExtension("html")
                : url
            try target.save(as: destination)
            return true
        } catch {
            present(error)
            return false
        }
    }

    private func exportMarkdown() {
        let panel = NSSavePanel()
        panel.title = "导出 Markdown"
        panel.nameFieldStringValue = document.fileURL?
            .deletingPathExtension()
            .appendingPathExtension("md")
            .lastPathComponent ?? "未命名.md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let destination = url.pathExtension.isEmpty
                ? url.appendingPathExtension("md")
                : url
            try document.exportMarkdown(to: destination)
        } catch {
            present(error)
        }
    }

    private func exportDOCX() {
        let panel = NSSavePanel()
        panel.title = "导出 Word 文档"
        panel.nameFieldStringValue = document.fileURL?
            .deletingPathExtension()
            .appendingPathExtension("docx")
            .lastPathComponent ?? "未命名.docx"
        panel.allowedContentTypes = [UTType(filenameExtension: "docx") ?? .data]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let destination = url.pathExtension.isEmpty
                ? url.appendingPathExtension("docx")
                : url
            try document.exportDOCX(to: destination)
        } catch {
            present(error)
        }
    }

    private func exportPDF() {
        let panel = NSSavePanel()
        panel.title = "导出 PDF"
        panel.nameFieldStringValue = document.fileURL?
            .deletingPathExtension()
            .appendingPathExtension("pdf")
            .lastPathComponent ?? "未命名.pdf"
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let destination = url.pathExtension.isEmpty
            ? url.appendingPathExtension("pdf")
            : url
        PDFExportService.shared.export(
            html: document.html,
            baseURL: document.baseURL,
            to: destination
        ) { result in
            if case .failure(let error) = result {
                present(error)
            }
        }
    }

    private func printDocument() {
        guard !isPreparingPrint else { return }
        isPreparingPrint = true

        let temporaryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("HTMLStudio-Print-\(UUID().uuidString)")
            .appendingPathExtension("pdf")

        PDFExportService.shared.export(
            html: document.html,
            baseURL: document.baseURL,
            to: temporaryURL
        ) { result in
            isPreparingPrint = false
            defer {
                try? FileManager.default.removeItem(at: temporaryURL)
            }

            switch result {
            case .success:
                do {
                    try PDFPrintService.printPDF(
                        at: temporaryURL,
                        jobName: document.displayName
                    )
                } catch {
                    present(error)
                }
            case .failure(let error):
                present(error)
            }
        }
    }

    private func present(_ error: Error) {
        errorMessage = error.localizedDescription
        showError = true
    }
}

private struct DocumentTabItem: View {
    @ObservedObject var document: EditorDocument
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onSelect) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 10))
                    Text(document.displayName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 230, alignment: .leading)
                    if document.isDirty {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                    }
                }
                .padding(.leading, 9)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 17, height: 17)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("关闭标签页")
            .accessibilityLabel("关闭标签页")
            .padding(.trailing, 5)
        }
        .font(.caption)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(
                    isSelected
                        ? Color(nsColor: .selectedControlColor).opacity(0.24)
                        : Color(nsColor: .windowBackgroundColor)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(
                    isSelected
                        ? Color.accentColor.opacity(0.5)
                        : Color(nsColor: .separatorColor),
                    lineWidth: 1
                )
        )
        .help(document.fileURL?.path ?? "尚未保存")
    }
}
