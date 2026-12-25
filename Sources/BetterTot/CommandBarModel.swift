import AppKit

/// State and commands of the ask box. Return asks AI; matching notes and actions show as
/// a short list that the arrow keys reach.
@MainActor
final class CommandBarModel: ObservableObject {
    struct Note {
        let title: String
        let text: String
        let color: NSColor
        /// Opens the note and selects the first match of the search text, if any.
        let open: (String) -> Void
    }

    struct Item: Identifiable {
        enum Icon {
            case symbol(String)
            case dot(NSColor)
        }

        let title: String
        var subtitle = ""
        let icon: Icon
        var keys: [String] = []
        let run: () -> Void

        var id: String { title }
    }

    /// Lets the box save into notes and read links. Only the quick bar has it.
    struct Capture {
        let targets: [String]
        var target: Int
        /// Adds text to the note at the index. Returns false when it cannot be changed now.
        let save: (String, Int) -> Bool
        let readPage: (URL) async throws -> WebPage
    }

    enum Scope {
        /// The open note or its selected text.
        case focus
        case allNotes
    }

    struct Answer {
        var text = ""
        var status = "Thinking…"
        var isRunning = true
        /// The link to the page the answer comes from.
        var source: String?
        var isReady: Bool { !isRunning && !text.isEmpty }
    }

    static let maximumMatches = 3

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            clearAnswer()
            selection = canAsk ? nil : 0
        }
    }
    /// The highlighted match, or nil when Return asks AI.
    @Published private(set) var selection: Int?
    @Published private(set) var scope = Scope.focus
    @Published private(set) var answer: Answer?
    @Published private(set) var capture: Capture?

    let render: (String) -> NSAttributedString
    private let notes: [Note]
    private let actions: [Item]
    private let assistant: (any NoteAssistant)?
    private let focusTitle: String
    private let focusNote: AssistantNote
    private let insert: (String) -> Void
    private let close: () -> Void
    private var task: Task<Void, Never>?

    /// `focusNote` is what "this note" means: the open note or its selected text.
    init(
        notes: [Note],
        actions: [Item],
        assistant: (any NoteAssistant)?,
        focusTitle: String,
        focusNote: AssistantNote,
        capture: Capture? = nil,
        render: @escaping (String) -> NSAttributedString,
        insert: @escaping (String) -> Void,
        close: @escaping () -> Void
    ) {
        self.notes = notes
        self.actions = actions
        self.assistant = assistant
        self.focusTitle = focusTitle
        self.focusNote = focusNote
        self.render = render
        self.insert = insert
        self.close = close
        self.capture = capture
        scope = capture == nil ? .focus : .allNotes
        selection = assistant == nil ? 0 : nil
    }

    deinit { task?.cancel() }

    var canAsk: Bool { assistant != nil }

    var scopeTitle: String { scope == .focus ? focusTitle : "All Notes" }

    var captureTitle: String? { capture.map { $0.targets[$0.target] } }

    var placeholder: String {
        if capture != nil {
            return canAsk ? "Ask, write a note, or paste a link" : "Write a note or paste a link"
        }
        return canAsk ? "Ask AI" : "Search notes and commands"
    }

    func nextTarget() {
        guard let capture else { return }
        self.capture?.target = (capture.target + 1) % capture.targets.count
    }

    func toggleScope() {
        scope = scope == .focus ? .allNotes : .focus
    }

    private var request: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var items: [Item] {
        let search = request
        guard !search.isEmpty, answer == nil else { return [] }
        let found = notes.compactMap { item(for: $0, matching: search) }
            + actions.filter { $0.title.localizedCaseInsensitiveContains(search) }
        return Array(found.prefix(Self.maximumMatches))
    }

    // MARK: - Keyboard

    /// Returns true when the ask box used the key.
    func handle(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        switch event.keyCode {
        case 125 where answer == nil: move(by: 1)
        case 126 where answer == nil: move(by: -1)
        case 36, 76:
            if command, capture != nil {
                if answer?.isReady == true { insertAnswer() } else { save() }
            } else if command {
                scope = .allNotes
                ask()
            } else if answer?.isReady == true {
                insertAnswer()
            } else if answer == nil {
                submit()
            }
        case 48 where capture != nil && event.modifierFlags.isDisjoint(with: [.command, .control]):
            nextTarget()
        case 48 where canAsk && event.modifierFlags.isDisjoint(with: [.command, .control]):
            toggleScope()
        case 53: goBack()
        case 8 where command && answer?.isReady == true && !hasSelectedText(in: event.window):
            copyAnswer()
        default: return false
        }
        return true
    }

    private func hasSelectedText(in window: NSWindow?) -> Bool {
        ((window?.firstResponder as? NSTextView)?.selectedRange().length ?? 0) > 0
    }

    private func move(by offset: Int) {
        let last = items.count - 1
        guard last >= 0 else { return }
        // One step above the first match is the question itself.
        let next = (selection ?? -1) + offset
        selection = next < 0 ? (canAsk ? nil : 0) : min(next, last)
    }

    /// Runs the highlighted match, or asks AI when there is none.
    func submit() {
        let items = items
        if let selection, items.indices.contains(selection) {
            items[selection].run()
        } else if capture != nil, !canAsk {
            save()
        } else {
            ask()
        }
    }

    /// From an answer back to the question, and from the question back to the note.
    func goBack() {
        if answer == nil { close() } else { clearAnswer() }
    }

    // MARK: - Ask AI

    func ask() {
        let request = request
        guard let assistant, !request.isEmpty else { return }
        let sources = switch scope {
        case .focus:
            [focusNote]
        case .allNotes:
            notes.map { AssistantNote(title: $0.title, text: $0.text) }
        }
        task?.cancel()
        if let reason = assistant.unavailableReason {
            answer = Answer(status: reason, isRunning: false)
            return
        }
        let link = capture == nil ? nil : TypedLink(in: request)
        let readPage = capture?.readPage
        answer = Answer(status: link == nil ? "Thinking…" : "Reading the page…")
        task = Task { [weak self] in
            do {
                var request = request
                var sources = sources
                if let link, let readPage {
                    let page = try await readPage(link.url)
                    guard page.hasReadableText else { throw WebPageError.noReadableText }
                    request = link.otherText.isEmpty ? Self.summaryRequest : link.otherText
                    sources = [AssistantNote(title: page.title, text: page.text)]
                    self?.answer?.source = page.markdownLink
                    self?.answer?.status = "Thinking…"
                }
                let updates = assistant.answer(request, notes: sources.filter { !$0.text.isEmpty })
                for try await update in updates {
                    guard !Task.isCancelled else { return }
                    switch update {
                    case .reading(let part, let count):
                        self?.answer?.status = "Reading part \(part) of \(count)…"
                    case .text(let text):
                        self?.answer?.text = text
                    }
                }
                guard !Task.isCancelled else { return }
                self?.finish(status: "No answer. Try asking another way.")
            } catch {
                guard !Task.isCancelled else { return }
                self?.answer?.text = ""
                self?.finish(status: error.localizedDescription)
            }
        }
    }

    // MARK: - Save

    private static let summaryRequest = "Summarize this page in at most four short points."

    /// Saves what was typed. A link is saved with its title and a short summary, or as it
    /// was typed when the page cannot be read.
    func save() {
        let request = request
        guard let capture, !request.isEmpty, answer?.isRunning != true else { return }
        guard let link = TypedLink(in: request) else {
            store(request)
            return
        }
        answer = Answer(status: "Reading the page…")
        task = Task { [weak self] in
            var text = request
            if let page = try? await capture.readPage(link.url) {
                var lines = [page.markdownLink]
                if !link.otherText.isEmpty { lines.append(link.otherText) }
                if page.hasReadableText, let summary = await self?.summary(of: page) {
                    lines.append(summary)
                }
                text = lines.joined(separator: "\n")
            }
            guard !Task.isCancelled else { return }
            self?.store(text)
        }
    }

    /// Nil without the on-device model or when it fails. The link is still worth saving.
    private func summary(of page: WebPage) async -> String? {
        guard let assistant, assistant.unavailableReason == nil else { return nil }
        answer?.status = "Summarizing…"
        var summary = ""
        do {
            let updates = assistant.answer(
                Self.summaryRequest,
                notes: [AssistantNote(title: page.title, text: page.text)]
            )
            for try await case .text(let text) in updates { summary = text }
        } catch {
            return nil
        }
        return summary.isEmpty ? nil : summary
    }

    private func store(_ text: String) {
        guard let capture else { return }
        if capture.save(text, capture.target) {
            close()
        } else {
            answer = Answer()
            finish(status: "This note cannot be changed right now.")
        }
    }

    private func finish(status: String) {
        answer?.status = status
        answer?.isRunning = false
        guard let answer else { return }
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: answer.text.isEmpty ? status : answer.text,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }

    func clearAnswer() {
        task?.cancel()
        task = nil
        answer = nil
    }

    func insertAnswer() {
        guard let answer, answer.isReady else { return }
        if capture == nil {
            insert(answer.text)
        } else {
            store([answer.source, answer.text].compactMap { $0 }.joined(separator: "\n"))
        }
    }

    func copyAnswer() {
        guard let answer, answer.isReady else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer.text, forType: .string)
    }

    // MARK: - Search

    private func item(for note: Note, matching search: String) -> Item? {
        let lines = note.text.split(whereSeparator: \.isNewline)
        let line = lines.first { $0.localizedCaseInsensitiveContains(search) }
        guard line != nil || note.title.localizedCaseInsensitiveContains(search) else {
            return nil
        }
        return Item(
            title: note.title,
            subtitle: line.map { preview(of: String($0)) } ?? "",
            icon: .dot(note.color)
        ) { note.open(search) }
    }

    /// The line as the editor shows it, without Markdown markers and checkboxes.
    private func preview(of line: String) -> String {
        let text = render(line)
        var visible = ""
        text.enumerateAttribute(
            MarkdownStyling.hiddenSyntaxAttribute,
            in: NSRange(location: 0, length: text.length)
        ) { hidden, range, _ in
            if hidden == nil { visible += (text.string as NSString).substring(with: range) }
        }
        return visible
            .replacingOccurrences(of: "\u{FFFC}", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}
