import AppKit
import Foundation
import HTMLStudioCore

@MainActor
final class EditorDocument: ObservableObject, Identifiable {
    static let starterHTML = """
    <!doctype html>
    <html lang="zh-CN">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width, initial-scale=1">
      <title>未命名页面</title>
      <style>
        body {
          max-width: 780px;
          margin: 64px auto;
          padding: 0 28px;
          color: #172033;
          background: #ffffff;
          font: 17px/1.7 -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif;
        }
      </style>
    </head>
    <body>
    </body>
    </html>
    """

    let id: UUID
    let designController = DesignEditorController()

    @Published var html: String
    @Published private(set) var fileURL: URL?
    @Published private(set) var importedSourceURL: URL?
    @Published private(set) var isDirty = false
    @Published private(set) var lastSavedAt: Date?
    @Published private(set) var previewRevision = 0
    @Published private(set) var changeLogEntries: [ChangeLogEntry] = []
    @Published private(set) var outlineItems: [OutlineItem] = []
    @Published private(set) var lineCount = 1
    @Published private(set) var characterCount = 0

    private let conversionService: ConversionService
    private let draftStore: DraftStore
    private let historyStore: ChangeLogStore
    private var draftWorkItem: DispatchWorkItem?
    private var analysisWorkItem: DispatchWorkItem?
    private var previewWorkItem: DispatchWorkItem?
    private var historyTask: Task<Void, Never>?
    private var savedHTML: String
    private var draftIdentifier: UUID
    private var historyKey = ""

    init(
        conversionService: ConversionService = .shared,
        draftStore: DraftStore = .shared,
        historyStore: ChangeLogStore = .shared,
        restoreDraft: Bool = false,
        openingFile: Bool = false
    ) {
        let identifier = UUID()
        id = identifier
        draftIdentifier = identifier
        self.conversionService = conversionService
        self.draftStore = draftStore
        self.historyStore = historyStore

        if restoreDraft,
           let draft = draftStore.restoreLatest(),
           !draft.html.isEmpty {
            html = draft.html
            fileURL = draft.filePath.map(URL.init(fileURLWithPath:))
            importedSourceURL = draft.importedSourcePath.map(URL.init(fileURLWithPath:))
            isDirty = draft.isDirty
            savedHTML = draft.isDirty ? "" : draft.html
            draftIdentifier = draft.identifier ?? identifier
        } else {
            html = Self.starterHTML
            savedHTML = Self.starterHTML
        }

        // open(_:) loads the file's own history. Never create an untitled log for it.
        if openingFile { return }
        historyKey = historyStore.key(for: fileURL, fallback: draftIdentifier)
        updateDocumentAnalysisImmediately()
        changeLogEntries = historyStore.entries(for: historyKey)
        if changeLogEntries.isEmpty {
            recordHistoryImmediately(
                action: restoreDraft && isDirty ? "恢复自动草稿" : "创建文档",
                source: "文件",
                summary: "\(html.count) 个字符"
            )
        }
    }

    deinit {
        historyTask?.cancel()
        draftWorkItem?.cancel()
        analysisWorkItem?.cancel()
        previewWorkItem?.cancel()
    }

    var displayName: String {
        fileURL?.lastPathComponent ?? importedSourceURL?
            .deletingPathExtension().appendingPathExtension("html").lastPathComponent ?? "未命名.html"
    }

    var baseURL: URL? {
        (fileURL ?? importedSourceURL)?.deletingLastPathComponent()
    }

    func updateHTML(_ newValue: String) {
        applyHTMLUpdate(
            newValue,
            action: "编辑 HTML 源码",
            source: "源码"
        )
        schedulePreviewReload()
    }

    func updateHTMLFromDesign(
        _ newValue: String,
        action: String = "编辑可视化页面"
    ) {
        applyHTMLUpdate(
            newValue,
            action: action,
            source: "页面"
        )
    }

    func synchronizeDesign(completion: @escaping () -> Void) {
        guard designController.isReady, designController.hasUnsynchronizedChanges else {
            completion()
            return
        }
        designController.flushHTML { html, action in
            if let html { self.updateHTMLFromDesign(html, action: action) }
            completion()
        }
    }

    func markDesignDirty() {
        if !isDirty { isDirty = true }
    }

    func cancelPendingPreviewReload() {
        previewWorkItem?.cancel()
        previewWorkItem = nil
    }

    private func applyHTMLUpdate(
        _ newValue: String,
        action: String,
        source: String
    ) {
        guard newValue != html else { return }
        let previousCount = html.count
        html = newValue
        isDirty = newValue != savedHTML
        scheduleDocumentAnalysis()
        scheduleDraftSave()
        scheduleHistory(
            action: action,
            source: source,
            summary: Self.changeSummary(
                previousCount: previousCount,
                newCount: newValue.count
            )
        )
    }

    func open(_ url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let ext = url.pathExtension.lowercased()
        switch ext {
        case "html", "htm":
            html = try Self.readTextFile(url)
        case "md", "markdown":
            let markdown = try Self.readTextFile(url)
            html = try conversionService.markdownToHTML(markdown)
        case "docx":
            html = try conversionService.docxToHTML(url)
        default:
            throw StudioError.unsupportedFormat(ext.isEmpty ? "未知" : ext)
        }

        let isHTMLFile = ext == "html" || ext == "htm"
        fileURL = isHTMLFile ? url : nil
        importedSourceURL = isHTMLFile ? nil : url
        savedHTML = isHTMLFile ? html : ""
        isDirty = !isHTMLFile
        lastSavedAt = nil
        previewRevision &+= 1
        updateDocumentAnalysisImmediately()

        historyTask?.cancel()
        historyKey = historyStore.key(for: url, fallback: draftIdentifier)
        changeLogEntries = historyStore.entries(for: historyKey)
        recordHistoryImmediately(
            action: isHTMLFile ? "打开 HTML 文件" : "导入 \(ext.uppercased()) 文件",
            source: "文件",
            summary: url.lastPathComponent
        )

        addRecentFile(url)
        scheduleDraftSave()
    }

    func save() throws {
        guard let fileURL else {
            throw StudioError.saveLocationRequired
        }
        try writeHTML(to: fileURL)
    }

    func save(as url: URL) throws {
        let previousKey = historyKey
        try writeHTML(to: url)
        fileURL = url
        importedSourceURL = nil
        historyKey = historyStore.key(for: url, fallback: draftIdentifier)
        changeLogEntries = historyStore.migrate(from: previousKey, to: historyKey)
        addRecentFile(url)
        recordHistoryImmediately(
            action: "另存为 HTML",
            source: "文件",
            summary: url.lastPathComponent
        )
    }

    func exportMarkdown(to url: URL) throws {
        let markdown = try conversionService.htmlToMarkdown(html)
        try Self.write(markdown, to: url)
    }

    func exportDOCX(to url: URL) throws {
        try conversionService.htmlToDOCX(html, destination: url)
    }

    func exportHistory(to url: URL) throws {
        try historyStore.export(changeLogEntries, to: url)
    }

    func restoreHistory(_ entry: ChangeLogEntry) {
        guard entry.html != html else { return }
        historyTask?.cancel()
        let previousCount = html.count
        html = entry.html
        isDirty = html != savedHTML
        previewRevision &+= 1
        updateDocumentAnalysisImmediately()
        scheduleDraftSave()
        recordHistoryImmediately(
            action: "恢复历史版本",
            source: "历史",
            summary: "\(Self.changeSummary(previousCount: previousCount, newCount: html.count))；来源 \(Self.historyDateFormatter.string(from: entry.timestamp))"
        )
    }

    private func writeHTML(to url: URL) throws {
        try Self.write(html, to: url)
        savedHTML = html
        isDirty = false
        lastSavedAt = Date()
        draftStore.clear(identifier: draftIdentifier)
    }

    private func scheduleDraftSave() {
        draftWorkItem?.cancel()
        let snapshot = html
        let path = fileURL?.path
        let importedPath = importedSourceURL?.path
        let dirty = isDirty
        let identifier = draftIdentifier
        let workItem = DispatchWorkItem { [draftStore] in
            draftStore.save(
                identifier: identifier,
                html: snapshot,
                filePath: path,
                isDirty: dirty,
                importedSourcePath: importedPath
            )
        }
        draftWorkItem = workItem
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + 0.7,
            execute: workItem
        )
    }

    private func schedulePreviewReload() {
        previewWorkItem?.cancel()
        let delay: TimeInterval
        switch html.utf8.count {
        case 500_000...: delay = 0.9
        case 150_000...: delay = 0.45
        default: delay = 0.18
        }
        let workItem = DispatchWorkItem { [weak self] in
            self?.previewRevision &+= 1
        }
        previewWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    private func scheduleDocumentAnalysis() {
        analysisWorkItem?.cancel()
        let snapshot = html
        let workItem = DispatchWorkItem { [weak self] in
            let outline = OutlineParser.items(from: snapshot)
            let lines = Self.countLines(in: snapshot)
            let characters = snapshot.count
            DispatchQueue.main.async {
                guard let self, self.html == snapshot else { return }
                self.outlineItems = outline
                self.lineCount = lines
                self.characterCount = characters
            }
        }
        analysisWorkItem = workItem
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + 0.35,
            execute: workItem
        )
    }

    private func updateDocumentAnalysisImmediately() {
        analysisWorkItem?.cancel()
        outlineItems = OutlineParser.items(from: html)
        lineCount = Self.countLines(in: html)
        characterCount = html.count
    }

    private static func countLines(in value: String) -> Int {
        max(1, value.utf8.reduce(into: 1) { count, byte in
            if byte == 10 { count += 1 }
        })
    }

    private func scheduleHistory(
        action: String,
        source: String,
        summary: String
    ) {
        historyTask?.cancel()
        let delay: UInt64 = html.utf8.count > 500_000
            ? 1_800_000_000
            : 650_000_000
        historyTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self else { return }
            self.recordHistoryImmediately(
                action: action,
                source: source,
                summary: summary
            )
        }
    }

    private func recordHistoryImmediately(
        action: String,
        source: String,
        summary: String
    ) {
        let entry = ChangeLogEntry(
            id: UUID(),
            timestamp: Date(),
            source: source,
            action: action,
            summary: summary,
            filePath: fileURL?.path,
            html: html
        )
        changeLogEntries = historyStore.append(
            entry,
            for: historyKey,
            existing: changeLogEntries
        )
    }

    func persistDraftNow() {
        draftWorkItem?.cancel()
        draftStore.save(
            identifier: draftIdentifier,
            html: html,
            filePath: fileURL?.path,
            isDirty: isDirty,
            importedSourcePath: importedSourceURL?.path
        )
    }

    private func addRecentFile(_ url: URL) {
        var paths = UserDefaults.standard.stringArray(forKey: "recentFilePaths") ?? []
        paths.removeAll { $0 == url.path }
        paths.insert(url.path, at: 0)
        UserDefaults.standard.set(Array(paths.prefix(10)), forKey: "recentFilePaths")
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
    }

    static func readTextFile(_ url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let value = String(data: data, encoding: .utf8) {
            return value
        }
        if let value = String(data: data, encoding: .utf16) {
            return value
        }
        if let value = String(data: data, encoding: .isoLatin1) {
            return value
        }
        throw StudioError.textEncoding
    }

    private static func write(_ value: String, to url: URL) throws {
        guard let data = value.data(using: .utf8) else {
            throw StudioError.textEncoding
        }
        try data.write(to: url, options: .atomic)
    }

    private static func changeSummary(
        previousCount: Int,
        newCount: Int
    ) -> String {
        let delta = newCount - previousCount
        if delta > 0 {
            return "增加 \(delta) 个字符；当前 \(newCount) 个字符"
        }
        if delta < 0 {
            return "减少 \(-delta) 个字符；当前 \(newCount) 个字符"
        }
        return "内容或格式发生变化；当前 \(newCount) 个字符"
    }

    private static let historyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()
}
