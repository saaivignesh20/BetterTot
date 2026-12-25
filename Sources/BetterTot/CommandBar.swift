import SwiftUI

/// A one-line glass box over the note. It grows only for matches or an answer.
struct CommandBar: View {
    @ObservedObject var model: CommandBarModel
    /// The quick bar in the middle of the screen, with the question on top.
    var isLarge = false

    var body: some View {
        VStack(spacing: 0) {
            if isLarge {
                queryRow
                if model.answer != nil || !model.items.isEmpty { Hairline() }
            }
            results
            if !isLarge { queryRow }
        }
        .modifier(GlassSurface(cornerRadius: isLarge ? 20 : 14))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(isLarge ? "Quick bar" : "Ask AI")
    }

    @ViewBuilder
    private var results: some View {
        let items = model.items
        if let answer = model.answer {
            answerView(answer)
            if !isLarge { Hairline() }
        } else if !items.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    CommandRow(item: item, isSelected: index == model.selection)
                }
            }
            .padding(5)
            if !isLarge { Hairline() }
        }
    }

    private var queryRow: some View {
        HStack(spacing: 8) {
            Image(systemName: model.canAsk ? "sparkles" : "magnifyingglass")
                .foregroundStyle(.primary.opacity(0.6))
                .accessibilityHidden(true)
            QueryField(
                placeholder: model.placeholder,
                fontSize: isLarge ? 18 : 13,
                text: $model.query
            )
            if model.answer?.isRunning == true {
                ProgressView().controlSize(.small)
            }
            if let target = model.captureTitle {
                HintButton(title: target, keys: ["⇥"], action: model.nextTarget)
                    .help("Choose the note to save to")
                    .accessibilityLabel("Save to \(target)")
                if model.answer == nil {
                    HintButton(title: "Save", keys: ["⌘↩"], action: model.save)
                }
            } else if model.canAsk {
                HintButton(title: model.scopeTitle, keys: ["⇥"], action: model.toggleScope)
                    .help("Switch between this note and all notes")
                    .accessibilityLabel("Ask about \(model.scopeTitle)")
            }
        }
        .font(.system(size: isLarge ? 16 : 13))
        .padding(.leading, isLarge ? 18 : 12)
        .padding(.trailing, isLarge ? 10 : 5)
        .frame(height: isLarge ? 56 : 36)
    }

    @ViewBuilder
    private func answerView(_ answer: CommandBarModel.Answer) -> some View {
        if answer.text.isEmpty {
            Text(answer.status)
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.6))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
        } else {
            VStack(spacing: 2) {
                AnswerText(text: model.render(answer.text), maximumHeight: isLarge ? 300 : 180)
                if answer.isReady {
                    HStack(spacing: 2) {
                        Spacer(minLength: 0)
                        HintButton(title: "Copy", keys: ["⌘C"], action: model.copyAnswer)
                        HintButton(
                            title: model.captureTitle.map { "Add to \($0)" } ?? "Add to Note",
                            keys: ["↩"],
                            action: model.insertAnswer
                        )
                    }
                    .padding(.trailing, 5)
                }
            }
            .padding(.bottom, 4)
            .help("Written on this Mac by Apple Intelligence. Check important facts.")
        }
    }
}

/// A text field that takes the cursor when it appears. SwiftUI's `@FocusState` does not
/// work in a hosting view inside this panel: the cursor stays in the note.
private struct QueryField: NSViewRepresentable {
    let placeholder: String
    let fontSize: CGFloat
    @Binding var text: String

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: fontSize)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel(placeholder)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }
}

private struct CommandRow: View {
    let item: CommandBarModel.Item
    let isSelected: Bool

    var body: some View {
        Button(action: item.run) {
            HStack(spacing: 10) {
                icon.frame(width: 18)
                Text(item.title).lineLimit(1).layoutPriority(1)
                Text(item.subtitle)
                    .foregroundStyle(.primary.opacity(0.6))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Keycaps(keys: item.keys)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                .primary.opacity(isSelected ? 0.1 : 0),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var icon: some View {
        switch item.icon {
        case .symbol(let name):
            Image(systemName: name)
        case .dot(let color):
            Circle().fill(Color(nsColor: color)).frame(width: 11, height: 11)
        }
    }
}

struct Keycaps: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.8))
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 18)
                    .background(
                        .primary.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
            }
        }
        .accessibilityHidden(true)
    }
}

/// A text button that shows its shortcut.
struct HintButton: View {
    let title: String
    let keys: [String]
    let action: () -> Void
    // `@State` is a macro in the macOS 27 SDK, and only Xcode ships its plug-in. The
    // stored property works with the Command Line Tools too.
    private let isHovering = State(initialValue: false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 11, weight: .semibold))
                Keycaps(keys: keys)
            }
            .padding(.leading, 8)
            .padding(.trailing, 5)
            .frame(height: 26)
            .background(.primary.opacity(isHovering.wrappedValue ? 0.1 : 0), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovering.wrappedValue = $0 }
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
    }
}

/// The lighter strip behind a footer.
struct FooterFill: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Color.white.opacity(colorScheme == .dark ? 0.05 : 0.2)
    }
}

/// Liquid Glass on macOS 26 and later, a blurred material before that.
private struct GlassSurface: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                // The fill keeps the box readable over the note's own text.
                content
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.55))
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(.primary.opacity(0.12)))
                    .glassEffect(.regular, in: shape)
            } else {
                content.background(.regularMaterial, in: shape).clipShape(shape)
            }
        #else
            content.background(.regularMaterial, in: shape).clipShape(shape)
        #endif
    }
}

/// Shows Markdown with the editor's own styling, which SwiftUI `Text` cannot draw.
private struct AnswerText: NSViewRepresentable {
    let text: NSAttributedString
    let maximumHeight: CGFloat

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: 7, height: 9)
            textView.setAccessibilityLabel("Answer")
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView,
              textView.attributedString() != text else { return }
        textView.textStorage?.setAttributedString(text)
    }

    /// As tall as the answer, up to the limit.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView scrollView: NSScrollView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite,
              let textView = scrollView.documentView as? NSTextView else { return nil }
        let inset = textView.textContainerInset
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let bounds = text.boundingRect(
            with: NSSize(width: width - 2 * (inset.width + padding), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return CGSize(
            width: width,
            height: min(maximumHeight, ceil(bounds.height) + 2 * inset.height)
        )
    }
}
