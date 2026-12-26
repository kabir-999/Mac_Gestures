import Foundation
import CoreGraphics

enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/GestureZones.log")
    private static let handle: FileHandle? = {
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let h = try? FileHandle(forWritingTo: url)
        h?.seekToEndOfFile()
        return h
    }()

    static func info(_ s: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        if let data = "[\(ts)] \(s)\n".data(using: .utf8) { handle?.write(data) }
    }
}

struct ButtonSpec: Codable {
    var label: String
    var icon: String?
    var action: String
}

struct Config {
    /// "none" (gestures work directly), or hold "command", "option", "control", "shift", "fn"
    var modifier = "none"
    /// Freeze the cursor / swallow clicks while the modifier is held and you're gesturing.
    var suppressCursor = true

    /// Zone sizes as a fraction of the trackpad (0...1).
    var edgeWidth = 0.08
    var topBand = 0.13
    var bottomBand = 0.12

    /// Palm rejection (direct mode): ignore touches starting this many seconds after a key press.
    var typingGuard = 0.8
    /// Edge slides must start moving within this many seconds of touching (rejects resting thumbs).
    var edgeStartWindow = 0.5
    /// Distance (fraction of trackpad) a finger must slide before an edge gesture starts.
    var edgeActivateDistance = 0.07
    /// Ignore contacts with an ellipse longer than this (palms). 0 = off. See log "axis" values.
    var palmMaxAxis = 0.0

    /// How much level changes per full trackpad height of sliding (1.0 = full range).
    var volumeSensitivity = 1.4
    var brightnessSensitivity = 1.4

    /// Fraction of trackpad width per scrub step on the bottom edge.
    var scrubStep = 0.06
    var scrubBackAction = "keys:left"
    var scrubForwardAction = "keys:right"

    var topTapAction = "playPause"
    var cornerTapAction = "mute"

    var topButtons: [ButtonSpec] = [
        ButtonSpec(label: "Screenshot", icon: "camera.viewfinder", action: "screenshot"),
        ButtonSpec(label: "Record", icon: "record.circle", action: "screenRecord"),
        ButtonSpec(label: "Play/Pause", icon: "playpause.fill", action: "playPause"),
        ButtonSpec(label: "AI Analyze", icon: "sparkles", action: "aiAnalyze"),
    ]

    /// Shape name → action. Shapes: circle, c, s, triangle, w, p, a (small a), envelope, brace,
    /// moon, star, 2…9 (1 = a straight line down: "swipeDown"), square, check, caret, z,
    /// swipeUp, swipeDown, swipeLeft, swipeRight
    var shapes: [String: String] = [
        "c": "openId:com.apple.calculator",
        "s": "openId:com.spotify.client",
        "triangle": "openId:com.google.Chrome",
        "circle": "openId:com.microsoft.VSCode",
        "w": "openId:com.microsoft.Word",
        "p": "openId:com.microsoft.Powerpoint",
        "a": "openId:com.google.antigravity-ide",
        "envelope": "aiReply",
        "brace": "aiCode",
        "moon": "nightMode",
        "star": "dayMode",
        "swipeDown": "tab:1", "2": "tab:2", "3": "tab:3", "4": "tab:4", "5": "tab:5",
        "6": "tab:6", "7": "tab:7", "8": "tab:8", "9": "tab:9",
    ]
    /// 0...1, how closely a drawing must match a shape.
    var shapeMinScore = 0.82
    /// How much better the best shape must be than the runner-up (rejects ambiguous drawings).
    var shapeMinMargin = 0.05

    /// AI Analyzer (Groq): vision model reads the screenshot, answer model summarizes / answers.
    var aiVisionModel = "qwen/qwen3.8-27b"
    var aiAnswerModel = "openai/gpt-oss-120b"
    var aiSpeechModel = "whisper-large-v3-turbo"

    /// Hold a corner (seconds) for: bottom-left = voice question, top-left = clipboard history.
    var cornerHoldTime = 0.6
    var voiceCornerEnabled = true
    var clipboardCornerEnabled = true
    /// Rest 4 fingers to summon the fidget spinner.
    var fidgetEnabled = true

    var modifierFlag: CGEventFlags {
        switch modifier.lowercased() {
        case "option", "alt", "opt": return .maskAlternate
        case "control", "ctrl": return .maskControl
        case "shift": return .maskShift
        case "fn", "function": return .maskSecondaryFn
        default: return .maskCommand
        }
    }
}

extension Config: Codable {
    enum CodingKeys: String, CodingKey {
        case modifier, suppressCursor, edgeWidth, topBand, bottomBand
        case volumeSensitivity, brightnessSensitivity, scrubStep, scrubBackAction, scrubForwardAction
        case topTapAction, cornerTapAction, topButtons, shapes, shapeMinScore, shapeMinMargin
        case aiVisionModel, aiAnswerModel, aiSpeechModel
        case cornerHoldTime, voiceCornerEnabled, clipboardCornerEnabled, fidgetEnabled
        case typingGuard, edgeStartWindow, edgeActivateDistance, palmMaxAxis
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ d: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? d }
        modifier = v(.modifier, modifier)
        suppressCursor = v(.suppressCursor, suppressCursor)
        edgeWidth = v(.edgeWidth, edgeWidth)
        topBand = v(.topBand, topBand)
        bottomBand = v(.bottomBand, bottomBand)
        volumeSensitivity = v(.volumeSensitivity, volumeSensitivity)
        brightnessSensitivity = v(.brightnessSensitivity, brightnessSensitivity)
        scrubStep = v(.scrubStep, scrubStep)
        scrubBackAction = v(.scrubBackAction, scrubBackAction)
        scrubForwardAction = v(.scrubForwardAction, scrubForwardAction)
        topTapAction = v(.topTapAction, topTapAction)
        cornerTapAction = v(.cornerTapAction, cornerTapAction)
        topButtons = v(.topButtons, topButtons)
        shapes = v(.shapes, shapes)
        shapeMinScore = v(.shapeMinScore, shapeMinScore)
        shapeMinMargin = v(.shapeMinMargin, shapeMinMargin)
        aiVisionModel = v(.aiVisionModel, aiVisionModel)
        typingGuard = v(.typingGuard, typingGuard)
        edgeStartWindow = v(.edgeStartWindow, edgeStartWindow)
        edgeActivateDistance = v(.edgeActivateDistance, edgeActivateDistance)
        palmMaxAxis = v(.palmMaxAxis, palmMaxAxis)
        aiAnswerModel = v(.aiAnswerModel, aiAnswerModel)
        aiSpeechModel = v(.aiSpeechModel, aiSpeechModel)
        cornerHoldTime = v(.cornerHoldTime, cornerHoldTime)
        voiceCornerEnabled = v(.voiceCornerEnabled, voiceCornerEnabled)
        clipboardCornerEnabled = v(.clipboardCornerEnabled, clipboardCornerEnabled)
        fidgetEnabled = v(.fidgetEnabled, fidgetEnabled)
    }
}

enum ConfigStore {
    static var current = Config()

    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GestureZones", isDirectory: true)
    }
    static var fileURL: URL { directory.appendingPathComponent("config.json") }

    static func load() {
        let fm = FileManager.default
        if !fm.fileExists(atPath: fileURL.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(Config()) { try? data.write(to: fileURL) }
        }
        do {
            let data = try Data(contentsOf: fileURL)
            current = try JSONDecoder().decode(Config.self, from: data)
            Log.info("Loaded config (modifier: \(current.modifier))")
        } catch {
            Log.info("Config error, using defaults: \(error)")
            current = Config()
        }
    }
}
