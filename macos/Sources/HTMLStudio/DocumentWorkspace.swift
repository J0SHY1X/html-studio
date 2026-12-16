import Foundation

@MainActor
final class DocumentWorkspace: ObservableObject {
    @Published private(set) var documents: [EditorDocument]
    @Published var selectedDocumentID: UUID
    private var startupDocumentID: UUID?
    enum OpenNotice {
        case importedMarkdown(EditorDocument)
        case failed(Error)
    }
    @Published private(set) var openNotices: [OpenNotice] = []
    private let draftStore: DraftStore
    private let historyStore: ChangeLogStore

    init(opening urls: [URL] = [], draftStore: DraftStore = .shared, historyStore: ChangeLogStore = .shared) {
        self.draftStore = draftStore
        self.historyStore = historyStore
        documents = []
        selectedDocumentID = UUID()
        openFiles(urls)
        if documents.isEmpty { makePlaceholder() }
    }

    private func makePlaceholder() {
        let blank = EditorDocument(draftStore: draftStore, historyStore: historyStore)
        documents = [blank]
        selectedDocumentID = blank.id
        startupDocumentID = blank.id
    }

    private var hasPlaceholder: Bool {
        guard documents.count == 1, let first = documents.first else { return false }
        return first.id == startupDocumentID && first.fileURL == nil && first.importedSourceURL == nil &&
            !first.isDirty && first.html == EditorDocument.starterHTML
    }

    func openFiles(_ urls: [URL]) {
        var seen = Set<URL>()
        for url in urls where seen.insert(url.standardizedFileURL).inserted {
            do {
                let document = try open(url)
                if ["md", "markdown"].contains(url.pathExtension.lowercased()) {
                    openNotices.append(.importedMarkdown(document))
                }
            } catch {
                openNotices.append(.failed(error))
            }
        }
    }

    func takeOpenNotices() -> [OpenNotice] {
        let notices = openNotices
        if !notices.isEmpty { openNotices = [] }
        return notices
    }

    var hasRecoverableDraft: Bool {
        guard let snapshot = draftStore.restoreLatest() else { return false }
        return !documents.contains { $0.isDirty && $0.html == snapshot.html }
    }

    func restoreLatestDraft() {
        guard hasRecoverableDraft else { return }
        let restored = EditorDocument(draftStore: draftStore, historyStore: historyStore, restoreDraft: true)
        if hasPlaceholder {
            documents = [restored]
        } else {
            documents.append(restored)
        }
        startupDocumentID = nil
        selectedDocumentID = restored.id
    }

    var activeDocument: EditorDocument {
        documents.first { $0.id == selectedDocumentID } ?? documents[0]
    }

    @discardableResult
    func newDocument() -> EditorDocument {
        startupDocumentID = nil
        let document = EditorDocument(draftStore: draftStore, historyStore: historyStore)
        documents.append(document)
        selectedDocumentID = document.id
        return document
    }

    @discardableResult
    func open(_ url: URL) throws -> EditorDocument {
        if let existing = documents.first(where: {
            ($0.fileURL ?? $0.importedSourceURL)?.standardizedFileURL == url.standardizedFileURL
        }) {
            selectedDocumentID = existing.id
            return existing
        }

        let document = EditorDocument(draftStore: draftStore, historyStore: historyStore, openingFile: true)
        try document.open(url)
        if hasPlaceholder {
            documents = [document]
        } else {
            documents.append(document)
        }
        startupDocumentID = nil
        selectedDocumentID = document.id
        return document
    }

    func select(_ document: EditorDocument) {
        selectedDocumentID = document.id
    }

    func close(_ document: EditorDocument) {
        document.persistDraftNow()
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else {
            return
        }
        let wasSelected = selectedDocumentID == document.id
        if documents.count == 1 {
            makePlaceholder()
            return
        }
        documents.remove(at: index)
        if wasSelected {
            selectedDocumentID = documents[min(index, documents.count - 1)].id
        }
    }

    func persistAllDrafts() {
        documents.forEach { $0.persistDraftNow() }
    }
}
