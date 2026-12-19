import AppKit
import McCommanderCore

/// Colours `storage` with `tokens`. Earlier colours are removed first.
func applySyntax(_ tokens: [SyntaxToken], to storage: NSTextStorage, font: NSFont) {
    let length = storage.length
    let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
    let all = NSRange(location: 0, length: length)
    storage.beginEditing()
    storage.addAttribute(.foregroundColor, value: Theme.text, range: all)
    storage.addAttribute(.font, value: font, range: all)
    for token in tokens where token.range.location + token.range.length <= length {
        storage.addAttribute(.foregroundColor, value: Theme.color(for: token.kind), range: token.range)
        if token.kind == .heading { storage.addAttribute(.font, value: bold, range: token.range) }
    }
    storage.endEditing()
}

/// The built-in text editor (F4), with the same syntax colours as the viewer.
final class EditorWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate {
    /// Larger files, and files that are not text, open in the default external editor instead.
    static let sizeLimit: Int64 = 8 * 1024 * 1024

    static func canEdit(_ url: URL) -> Bool {
        guard let item = DirectoryLister.item(atPath: url.path), !item.isDirectory, item.size <= sizeLimit,
              let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 8192)) ?? Data()
        return !head.contains(0)
    }

    private let url: URL
    /// Called after the file was written. Used to send a file that came from a server back to it.
    var onSaved: (() -> Void)?
    private let textView: NSTextView
    private let statusLabel = NSTextField(labelWithString: "")
    private let colorBox = NSButton(checkboxWithTitle: "Syntax colours", target: nil, action: nil)
    private let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private var language: SyntaxLanguage?
    private var encoding = String.Encoding.utf8
    private var loadedDate: Date?
    private var highlightPass = 0
    private var pendingHighlight: DispatchWorkItem?
    private var dirty = false {
        didSet {
            window?.isDocumentEdited = dirty
            updateStatus()
        }
    }

    init(url: URL) {
        self.url = url
        let (scroll, text) = makeTextView()
        textView = text
        let window = makeAuxWindow(title: url.lastPathComponent + " — Editor", size: NSSize(width: 900, height: 660))
        super.init(window: window)
        window.delegate = self
        window.representedURL = url

        text.isEditable = true
        text.allowsUndo = true
        text.font = font
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.smartInsertDeleteEnabled = false
        text.delegate = self

        let save = NSButton(title: "Save", target: self, action: #selector(saveDocument(_:)))
        save.bezelStyle = .rounded
        save.toolTip = "Save (⌘S)"
        colorBox.target = self
        colorBox.action = #selector(colorsToggled)
        colorBox.state = UserDefaults.standard.object(forKey: "viewerColors") as? Bool == false ? .off : .on
        statusLabel.font = Theme.smallFont
        statusLabel.textColor = Theme.dimmed
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let top = NSStackView(views: [save, statusLabel, NSView(), colorBox])
        top.orientation = .horizontal
        top.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)

        let content = NSView()
        for view in [top, scroll] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            top.heightAnchor.constraint(equalToConstant: 36),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.contentView = content
        window.setContentSize(NSSize(width: 900, height: 660))
        window.center()
        window.initialFirstResponder = text
        load()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: - Loading and saving

    private func load() {
        let data = (try? Data(contentsOf: url)) ?? Data()
        var text = String(data: data, encoding: .utf8)
        if text == nil {
            encoding = .isoLatin1
            text = String(data: data, encoding: .isoLatin1)
        }
        loadedDate = DirectoryLister.item(atPath: url.path)?.modified
        let string = text ?? ""
        let firstLine = string.prefix(200).components(separatedBy: .newlines).first ?? ""
        language = SyntaxLanguage.detect(fileName: url.lastPathComponent, firstLine: firstLine)
        colorBox.isHidden = language == nil
        textView.string = string
        textView.textColor = Theme.text
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.undoManager?.removeAllActions()
        dirty = false
        highlight(after: 0)
    }

    /// Returns true when the file was written.
    @discardableResult
    private func save() -> Bool {
        if let loadedDate, let now = DirectoryLister.item(atPath: url.path)?.modified,
           abs(now.timeIntervalSince(loadedDate)) > 0.001,
           !Dialogs.confirm(title: "“\(url.lastPathComponent)” was changed by another program",
                            message: "Saving replaces those changes with the text in this window.",
                            okTitle: "Save Anyway", destructive: true) {
            return false
        }
        guard let data = textView.string.data(using: encoding) ?? textView.string.data(using: .utf8) else { return false }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            Dialogs.error("Cannot save “\(url.lastPathComponent)”", error.localizedDescription)
            return false
        }
        loadedDate = DirectoryLister.item(atPath: url.path)?.modified
        dirty = false
        onSaved?()
        return true
    }

    @objc func saveDocument(_ sender: Any?) {
        save()
    }

    /// Asks about unsaved changes. Returns false when the window has to stay open.
    func confirmClose() -> Bool {
        guard dirty else { return true }
        window?.makeKeyAndOrderFront(nil)
        let alert = NSAlert()
        alert.messageText = "Save the changes to “\(url.lastPathComponent)”?"
        alert.informativeText = "Your changes are lost if you do not save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmClose()
    }

    func windowWillClose(_ notification: Notification) {
        pendingHighlight?.cancel()
        highlightPass += 1
    }

    // MARK: - Colours and status

    @objc private func colorsToggled() {
        UserDefaults.standard.set(colorBox.state == .on, forKey: "viewerColors")
        highlight(after: 0)
    }

    func textDidChange(_ notification: Notification) {
        if !dirty { dirty = true }
        highlight(after: 0.25)
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        updateStatus()
    }

    /// Colours the whole text again, shortly after the last key press.
    private func highlight(after delay: TimeInterval) {
        pendingHighlight?.cancel()
        highlightPass += 1
        let pass = highlightPass
        guard let storage = textView.textStorage else { return }
        guard let language, colorBox.state == .on, storage.length <= ViewerWindowController.highlightLimit else {
            applySyntax([], to: storage, font: font)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let text = self.textView.string
            DispatchQueue.global(qos: .userInitiated).async {
                let tokens = SyntaxHighlighter.tokens(text, language: language)
                DispatchQueue.main.async {
                    guard pass == self.highlightPass, let storage = self.textView.textStorage,
                          storage.length == (text as NSString).length else { return }
                    applySyntax(tokens, to: storage, font: self.font)
                }
            }
        }
        pendingHighlight = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func updateStatus() {
        var parts: [String] = []
        let text = textView.string as NSString
        let location = min(textView.selectedRange().location, text.length)
        if text.length <= 2_000_000 {
            var line = 1, lineStart = 0, index = 0
            while index < location {
                if text.character(at: index) == 10 { line += 1; lineStart = index + 1 }
                index += 1
            }
            parts.append("Ln \(line), Col \(location - lineStart + 1)")
        }
        if let language { parts.append(language.name) }
        parts.append(encoding == .utf8 ? "UTF-8" : "Latin-1")
        if dirty { parts.append("modified") }
        statusLabel.stringValue = parts.joined(separator: " — ")
    }
}
