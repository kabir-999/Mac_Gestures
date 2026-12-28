import AppKit

// MARK: - Groq API (OpenAI-compatible)

enum GroqError: LocalizedError {
    case noKeys, http(Int, String), badResponse
    var errorDescription: String? {
        switch self {
        case .noKeys: return "No Groq API key found. Put GROQ_FREE_API_KEY=… in the project's .env and run ./install.sh again."
        case .http(let code, let msg): return "Groq error \(code): \(msg)"
        case .badResponse: return "Unexpected response from Groq."
        }
    }
}

enum Secrets {
    /// Reads every GROQ… key from ~/Library/Application Support/GestureZones/.env (copied by install.sh).
    static func groqKeys() -> [String] {
        let url = ConfigStore.directory.appendingPathComponent(".env")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var keys: [String] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || !line.contains("=") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)) }
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2, parts[0].uppercased().contains("GROQ") else { continue }
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !value.isEmpty { keys.append(value) }
        }
        return keys
    }
}

enum Groq {
    static func chat(model: String, messages: [[String: Any]], extra: [String: Any] = [:],
                     preferKey: Int = 0) async throws -> String {
        let keys = Secrets.groqKeys()
        guard !keys.isEmpty else { throw GroqError.noKeys }
        var body: [String: Any] = ["model": model, "messages": messages, "temperature": 0.3]
        extra.forEach { body[$0.key] = $0.value }
        let payload = try JSONSerialization.data(withJSONObject: body)

        var lastError: Error = GroqError.badResponse
        // Try the preferred key first, then the others (spreads free-tier rate limits).
        for i in 0..<keys.count {
            let key = keys[(preferKey + i) % keys.count]
            var req = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/chat/completions")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 90
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.httpBody = payload
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            if code == 200,
               let choices = json?["choices"] as? [[String: Any]],
               let msg = choices.first?["message"] as? [String: Any],
               let content = msg["content"] as? String {
                return stripThinking(content)
            }
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? ""
            lastError = GroqError.http(code, message)
            if code == 401 || code == 429 || code >= 500 { continue }   // try the next key
            throw lastError
        }
        throw lastError
    }

    /// Speech → text with Groq Whisper.
    static func transcribe(_ audio: URL, model: String) async throws -> String {
        let keys = Secrets.groqKeys()
        guard !keys.isEmpty else { throw GroqError.noKeys }
        let fileData = try Data(contentsOf: audio)
        let boundary = "gz-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("model", model)
        field("response_format", "json")
        field("temperature", "0")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"question.m4a\"\r\nContent-Type: audio/m4a\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        var lastError: Error = GroqError.badResponse
        for key in keys {
            var req = URLRequest(url: URL(string: "https://api.groq.com/openai/v1/audio/transcriptions")!)
            req.httpMethod = "POST"
            req.timeoutInterval = 60
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.httpBody = body
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            if code == 200, let text = json?["text"] as? String {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? ""
            lastError = GroqError.http(code, message)
            if code == 401 || code == 429 || code >= 500 { continue }
            throw lastError
        }
        throw lastError
    }

    static func stripThinking(_ s: String) -> String {
        var out = s
        while let a = out.range(of: "<think>"), let b = out.range(of: "</think>", range: a.upperBound..<out.endIndex) {
            out.removeSubrange(a.lowerBound..<b.upperBound)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Analyzer flow: screenshot → Qwen (read page) → answer model (summary / answers)

enum AIMode {
    case analyze  // summarize or answer what's on screen
    case reply    // draft a reply to the email / chat on screen
    case code     // explain + fix the code on screen
    case voice    // answer a spoken question about the screen

    var title: String {
        switch self {
        case .analyze: return "AI Analyzer"
        case .reply: return "AI Reply"
        case .code: return "AI Code Explainer"
        case .voice: return "AI Voice"
        }
    }
}

final class AIAnalyzer: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    static let shared = AIAnalyzer()
    private var mode: AIMode = .analyze
    private let recorder = VoiceRecorder()
    private var voiceShot: Data?
    private var voiceScreen: NSScreen?
    private var extraction: Task<String, Error>?

    private var panel: NSPanel?
    private var textView: NSTextView!
    private var field: NSTextField!
    private var spinner: NSProgressIndicator!
    private var status: NSTextField!
    private var pageContent = ""
    private var transcript = ""
    private var busy = false

    private var cfg: Config { ConfigStore.current }

    private var extractPrompt: String { mode == .reply ? replyExtractPrompt : pageExtractPrompt }

    /// For replies: read ONLY the conversation that is open, never the chat list / inbox sidebar.
    private let replyExtractPrompt = """
    This is a screenshot of a chat or email app (WhatsApp, Telegram, Slack, Gmail, Outlook, Messages…). \
    It usually has a LIST of chats/emails on the left (with names and short previews) and ONE OPEN \
    conversation in the main pane.
    1. Find the OPEN conversation: it is the large pane whose header shows the contact / group / subject \
    (in the list it is the highlighted row). Its name is in that header, NOT in the list.
    2. COMPLETELY IGNORE the chat list / inbox sidebar and its previews — those are other conversations.
    3. Transcribe the open conversation's messages in order, oldest to newest. Messages aligned right or \
    in coloured/green bubbles are from the USER ("Me"); messages aligned left are from the other side.
    Output exactly this format and nothing else:
    OPEN CONVERSATION: <name from the header>
    TYPE: <person | group | business/automated | email>
    MESSAGES:
    <sender>: <text>
    ...
    """

    private let pageExtractPrompt = """
    This is a screenshot of the user's screen. Extract ALL meaningful content of the main page/document \
    exactly as written: headings, paragraphs, questions with every answer option, code, tables, numbers, \
    formulas. Ignore menu bars, docks, browser chrome and ads. Output clean markdown only, no commentary.
    """

    private var answerPrompt: String {
        switch mode {
        case .analyze: return """
            You are a screen assistant. You get the content of the page the user is looking at.
            • If it contains ANY question, riddle, puzzle, crossword / cryptic clue, quiz, MCQ, math problem, \
            exercise or code to fix: SOLVE it — do NOT summarize. Ignore hints, ads and site chrome around it. \
            For each one, give the final answer first in bold (e.g. **Answer: MIRACLE**), then a short \
            explanation of how you got it. For cryptic clues, check the answer fits the letter count and \
            explain definition + wordplay. Never answer "I don't know" — give your best answer.
            • Only if there is nothing to answer or solve: give a concise summary (2–3 sentence overview + \
            key points as bullets).
            Be direct and compact. Use simple markdown (bold, bullets, `code`).
            """
        case .reply: return """
            You get the transcript of the ONE conversation the user has open (its name is after \
            "OPEN CONVERSATION"). Write the reply the user should send IN THAT CONVERSATION, to its most \
            recent message(s) from the other side. Address only that contact/sender — never mention any other \
            person or chat. If it is a business/automated message (order updates, feedback requests, OTPs), \
            write a short fitting reply for that sender (e.g. brief feedback or a thank-you). Match the \
            language, tone and formality of the conversation; be natural, concise and specific. Output ONLY \
            the reply text — no subject line, no quotes, no explanations, no placeholders unless a detail is \
            truly unknown.
            """
        case .code: return """
            You are a senior engineer. The page content contains code.
            1. **What it does** — 2–4 sentences.
            2. **Bugs / problems** — each with the line, why it's wrong, and the fixed code.
            3. **Improvements** — short bullets (only if useful).
            If there's an error message on screen, explain the cause and the fix first. Use markdown and `code`.
            """
        case .voice: return """
            You are a screen assistant. The user asked a question out loud while looking at the page below. \
            Answer the question directly and briefly; use the page content when it's relevant, otherwise \
            answer from general knowledge. Simple markdown only.
            """
        }
    }

    func run(_ newMode: AIMode = .analyze) {
        guard !busy else { return }
        busy = true
        mode = newMode
        let screen = OverlayPanel.activeScreen()
        // Hide our own AI window so an old answer isn't read as part of the page.
        panel?.orderOut(nil)
        // Let the button strip / HUD fade out so they aren't in the shot.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let shot = self.captureScreen(screen)
            self.showWindow(on: screen)
            self.transcript = ""
            self.setText("")
            guard let image = shot else {
                self.finish(error: "Couldn't take a screenshot. Allow GestureZones in System Settings → Privacy & Security → Screen & System Audio Recording, then try again.")
                return
            }
            self.setStatus("Reading the screen with Qwen…")
            Task { await self.analyze(image) }
        }
    }

    private func analyze(_ jpeg: Data) async {
        do {
            let content = try await extract(jpeg)
            pageContent = content
            Log.info("AI: extracted \(content.count) chars")
            await MainActor.run { self.setStatus(self.mode == .reply ? "Writing a reply…" : "Thinking…") }
            let answer = try await answer(question: nil)
            await MainActor.run {
                self.append("\(answer)")
                self.finish(error: nil)
                if self.mode == .reply {
                    // The reply is ready to paste.
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(answer, forType: .string)
                    self.setStatusText("Reply copied — click in the reply box and press ⌘V")
                }
            }
        } catch {
            await MainActor.run { self.finish(error: error.localizedDescription) }
        }
    }

    private func extract(_ jpeg: Data) async throws -> String {
        let dataURL = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        return try await Groq.chat(
            model: cfg.aiVisionModel,
            messages: [["role": "user", "content": [
                ["type": "text", "text": extractPrompt],
                ["type": "image_url", "image_url": ["url": dataURL]],
            ]]],
            extra: ["max_completion_tokens": 4096], preferKey: 0)
    }

    // MARK: voice question (hold a corner, speak, lift)

    /// Finger went down and held: grab the screen now and start listening.
    func beginVoice() {
        guard !busy else { return }
        let screen = OverlayPanel.activeScreen()
        voiceScreen = screen
        voiceShot = captureScreen(screen)
        // Read the page while the user is still talking.
        if let shot = voiceShot {
            extraction = Task { try await self.extract(shot) }
        } else {
            extraction = nil
        }
        recorder.start { ok, message in
            if ok {
                HUD.shared.show(symbol: "mic.fill", text: "Listening… lift to ask", sticky: true)
            } else {
                HUD.shared.show(symbol: "mic.slash.fill", text: message)
                self.extraction?.cancel()
            }
        }
    }

    func cancelVoice() {
        recorder.stop(discard: true)
        extraction?.cancel()
        extraction = nil
        HUD.shared.show(symbol: "mic.slash", text: "Cancelled")
    }

    /// Finger lifted: transcribe the question, then answer it with the screen as context.
    func endVoice() {
        guard let audio = recorder.stop(discard: false) else { HUD.shared.hide(); return }
        guard !busy else { return }
        busy = true
        mode = .voice
        HUD.shared.hide()
        showWindow(on: voiceScreen ?? OverlayPanel.activeScreen())
        transcript = ""
        setText("")
        setStatus("Transcribing…")
        let pending = extraction
        extraction = nil
        Task {
            do {
                let question = try await Groq.transcribe(audio, model: self.cfg.aiSpeechModel)
                try? FileManager.default.removeItem(at: audio)
                guard question.count > 1 else {
                    await MainActor.run { self.finish(error: "Didn't catch that — hold the corner and speak a bit longer.") }
                    return
                }
                Log.info("AI voice: \(question.count) chars")
                await MainActor.run {
                    self.append("**You:** \(question)\n\n")
                    self.setStatus("Thinking…")
                }
                self.pageContent = (try? await pending?.value) ?? ""
                let a = try await self.answer(question: question)
                await MainActor.run { self.append(a); self.finish(error: nil) }
            } catch {
                await MainActor.run { self.finish(error: error.localizedDescription) }
            }
        }
    }

    private func answer(question: String?) async throws -> String {
        var messages: [[String: Any]] = [
            ["role": "system", "content": answerPrompt],
            ["role": "user", "content": "PAGE CONTENT:\n\n\(pageContent)"],
        ]
        if !transcript.isEmpty { messages.append(["role": "assistant", "content": transcript]) }
        if let q = question { messages.append(["role": "user", "content": q]) }
        // Reasoning models think before answering: give them room, or the visible answer comes back empty.
        let reasoning = cfg.aiAnswerModel.contains("gpt-oss")
        for effort in reasoning ? ["high", "medium"] : [""] {
            var extra: [String: Any] = ["max_completion_tokens": 16000]
            if !effort.isEmpty { extra["reasoning_effort"] = effort }
            do {
                let out = try await Groq.chat(model: cfg.aiAnswerModel, messages: messages, extra: extra, preferKey: 1)
                if !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return out }
                Log.info("AI: empty answer from \(cfg.aiAnswerModel) (effort \(effort)); retrying")
            } catch GroqError.http(let code, let msg) where code == 400 || code == 404 {
                Log.info("AI: answer model failed (\(code): \(msg))")
                break
            }
        }
        // Last resort: let Qwen answer too.
        Log.info("AI: falling back to \(cfg.aiVisionModel)")
        let out = try await Groq.chat(model: cfg.aiVisionModel, messages: messages,
                                      extra: ["max_completion_tokens": 8000], preferKey: 1)
        if out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "_The AI returned an empty answer — press **Re-scan** to try again._"
        }
        return out
    }

    // MARK: screenshot

    private func captureScreen(_ screen: NSScreen) -> Data? {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("gz-shot-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let index = (NSScreen.screens.firstIndex(of: screen) ?? 0) + 1
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-t", "jpg", "-D", "\(index)", tmp.path]
        do { try p.run(); p.waitUntilExit() } catch { return nil }
        // Downscale to keep the upload small and fast.
        let s = Process()
        s.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        s.arguments = ["-Z", "1800", "-s", "formatOptions", "75", tmp.path]
        s.standardOutput = FileHandle.nullDevice
        s.standardError = FileHandle.nullDevice
        try? s.run(); s.waitUntilExit()
        guard let data = try? Data(contentsOf: tmp), data.count > 1000 else { return nil }
        return data
    }

    // MARK: window

    private func showWindow(on screen: NSScreen) {
        if panel == nil { buildWindow() }
        guard let panel = panel else { return }
        let vf = screen.visibleFrame
        panel.setFrame(NSRect(x: vf.maxX - 500, y: vf.maxY - 640, width: 480, height: 620), display: true)
        panel.title = mode.title
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    private func buildWindow() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 620),
                        styleMask: [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.title = "AI Analyzer"
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.delegate = self

        let root = NSVisualEffectView()
        root.material = .sidebar
        root.blendingMode = .behindWindow
        root.state = .active
        p.contentView = root

        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        textView = (scroll.documentView as! NSTextView)
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 14, height: 12)
        textView.font = NSFont.systemFont(ofSize: 14)

        spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        status = NSTextField(labelWithString: "")
        status.textColor = .secondaryLabelColor
        status.font = NSFont.systemFont(ofSize: 12)

        field = NSTextField()
        field.placeholderString = "Ask a follow-up about this page… (Enter)"
        field.delegate = self
        field.bezelStyle = .roundedBezel
        field.target = self
        field.action = #selector(askFollowUp)

        let copy = NSButton(title: "Copy", target: self, action: #selector(copyAll))
        copy.bezelStyle = .rounded
        let again = NSButton(title: "Re-scan", target: self, action: #selector(rescan))
        again.bezelStyle = .rounded

        for v in [scroll, spinner!, status!, field!, copy, again] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: 30),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -6),

            spinner.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            spinner.centerYAnchor.constraint(equalTo: status.centerYAnchor),
            status.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 6),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
            status.bottomAnchor.constraint(equalTo: field.topAnchor, constant: -8),

            field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: again.leadingAnchor, constant: -6),
            field.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            again.trailingAnchor.constraint(equalTo: copy.leadingAnchor, constant: -4),
            again.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            copy.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -12),
            copy.centerYAnchor.constraint(equalTo: field.centerYAnchor),
        ])
        panel = p
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { panel?.close(); return true }
        return false
    }

    @objc private func askFollowUp() {
        let q = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy, !pageContent.isEmpty else { return }
        field.stringValue = ""
        busy = true
        append("\n\n**You:** \(q)\n\n")
        setStatus("Thinking…")
        Task {
            do {
                let a = try await self.answer(question: q)
                await MainActor.run { self.append(a); self.finish(error: nil) }
            } catch {
                await MainActor.run { self.finish(error: error.localizedDescription) }
            }
        }
    }

    @objc private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript, forType: .string)
        setStatusText("Copied ✓")
    }

    @objc private func rescan() {
        guard !busy else { return }
        panel?.orderOut(nil)
        run(mode == .voice ? .analyze : mode)
    }

    // MARK: text helpers

    private func setStatus(_ s: String) {
        spinner.startAnimation(nil)
        status.stringValue = s
    }

    private func setStatusText(_ s: String) { status.stringValue = s }

    private func finish(error: String?) {
        busy = false
        spinner.stopAnimation(nil)
        if let e = error {
            Log.info("AI error: \(e)")
            append("\n\n⚠️ \(e)")
            status.stringValue = "Failed"
        } else {
            status.stringValue = "Done · \(cfg.aiVisionModel) → \(cfg.aiAnswerModel)"
        }
    }

    private func setText(_ s: String) {
        transcript = s
        render()
    }

    private func append(_ s: String) {
        transcript += s
        render()
    }

    private func render() {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let parsed: NSAttributedString
        if let md = try? AttributedString(markdown: transcript, options: opts) {
            parsed = NSAttributedString(md)
        } else {
            parsed = NSAttributedString(string: transcript)
        }
        let base = NSMutableAttributedString(attributedString: parsed)
        let full = NSRange(location: 0, length: base.length)
        base.addAttribute(.foregroundColor, value: NSColor.labelColor, range: full)
        // Keep bold/italic/code traits but use a readable size.
        base.enumerateAttribute(.font, in: full) { value, range, _ in
            let f = (value as? NSFont) ?? NSFont.systemFont(ofSize: 14)
            let traits = f.fontDescriptor.symbolicTraits
            var nf = traits.contains(.monoSpace) ? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
                                                 : NSFont.systemFont(ofSize: 14)
            if traits.contains(.bold) { nf = NSFontManager.shared.convert(nf, toHaveTrait: .boldFontMask) }
            if traits.contains(.italic) { nf = NSFontManager.shared.convert(nf, toHaveTrait: .italicFontMask) }
            base.addAttribute(.font, value: nf, range: range)
        }
        textView.textStorage?.setAttributedString(base)
        textView.scrollToEndOfDocument(nil)
    }
}
