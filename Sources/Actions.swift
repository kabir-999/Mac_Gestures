import AppKit
import CoreAudio
import AudioToolbox

// MARK: - Action strings
//
//  playPause, next, previous, mute, volumeUp, volumeDown, brightnessUp, brightnessDown
//  missionControl, appWindows, showDesktop, screenshot, screenRecord, lockScreen, none
//  aiAnalyze, aiReply, aiCode, nightMode, dayMode, tab:<1-9>, app:<1-9> (1 = current app, 2 = previous…)
//  open:<App name | /path | URL>      e.g. open:Notes, open:https://youtube.com
//  openId:<bundle id>                 e.g. openId:com.google.Chrome (works wherever the app lives)
//  keys:<combo>                       e.g. keys:cmd+shift+4, keys:left, keys:ctrl+right
//  shell:<command>                    runs in zsh

enum Actions {
    static let missionControlPath = "/System/Applications/Mission Control.app/Contents/MacOS/Mission Control"

    static func perform(_ spec: String) {
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let arg = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        Log.info("Action: \(spec)")

        switch kind {
        case "", "none": break
        case "playPause": MediaKey.post(MediaKey.play)
        case "next": MediaKey.post(MediaKey.next)
        case "previous": MediaKey.post(MediaKey.previous)
        case "mute": MediaKey.post(MediaKey.mute)
        case "volumeUp": MediaKey.post(MediaKey.soundUp)
        case "volumeDown": MediaKey.post(MediaKey.soundDown)
        case "brightnessUp": MediaKey.post(MediaKey.brightnessUp)
        case "brightnessDown": MediaKey.post(MediaKey.brightnessDown)
        case "missionControl": run(missionControlPath, [])
        case "appWindows": run(missionControlPath, ["2"])
        case "showDesktop": run(missionControlPath, ["1"])
        case "screenshot": Keys.post("cmd+shift+4")
        case "screenRecord": open("/System/Applications/Utilities/Screenshot.app")   // recording toolbar
        case "aiAnalyze": AIAnalyzer.shared.run(.analyze)
        case "aiReply": AIAnalyzer.shared.run(.reply)
        case "aiCode": AIAnalyzer.shared.run(.code)
        case "nightMode": Appearance.nightMode()
        case "dayMode": Appearance.dayMode()
        case "tab": if let n = Int(arg), (1...9).contains(n) { Tabs.jump(n) }
        case "app": if let n = Int(arg), (1...9).contains(n) { AppSwitcher.shared.switchTo(n) }
        case "lockScreen": Keys.post("ctrl+cmd+q")
        case "open": open(arg)
        case "openId": run("/usr/bin/open", ["-b", arg])
        case "keys": Keys.post(arg)
        case "shell": run("/bin/zsh", ["-lc", arg])
        default: Log.info("Unknown action: \(spec)")
        }
    }

    static func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        do { try p.run() } catch { Log.info("Failed to run \(path): \(error)") }
    }

    static func open(_ target: String) {
        if target.contains("://") {
            run("/usr/bin/open", [target])
        } else if target.hasPrefix("/") || target.hasPrefix("~") {
            run("/usr/bin/open", [(target as NSString).expandingTildeInPath])
        } else {
            run("/usr/bin/open", ["-a", target])
        }
    }
}

// MARK: - Media keys (volume, brightness, play/pause…) — same as pressing the F-keys

enum MediaKey {
    static let soundUp: Int32 = 0, soundDown: Int32 = 1
    static let brightnessUp: Int32 = 2, brightnessDown: Int32 = 3
    static let mute: Int32 = 7, play: Int32 = 16, next: Int32 = 17, previous: Int32 = 18

    static func post(_ key: Int32) {
        func send(down: Bool) {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | ((down ? 0xa : 0xb) << 8))
            let ev = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags,
                                        timestamp: 0, windowNumber: 0, context: nil,
                                        subtype: 8, data1: data1, data2: -1)
            ev?.cgEvent?.post(tap: .cghidEventTap)
        }
        send(down: true)
        send(down: false)
    }
}

// MARK: - Keyboard shortcuts

enum Keys {
    static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21,
        "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31,
        "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "forwarddelete": 117,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100,
        "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    static func post(_ combo: String) {
        var flags: CGEventFlags = []
        var key: CGKeyCode?
        for raw in combo.lowercased().split(separator: "+") {
            let t = raw.trimmingCharacters(in: .whitespaces)
            switch t {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: key = codes[t]
            }
        }
        guard let code = key else { Log.info("Unknown key combo: \(combo)"); return }
        if (123...126).contains(code) { flags.formUnion([.maskSecondaryFn, .maskNumericPad]) }
        // Private state source: the posted event carries exactly these flags, not the
        // modifier you're physically holding to trigger the gesture.
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let ev = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            ev?.flags = flags
            ev?.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - Smooth volume (CoreAudio) with media-key fallback

enum Volume {
    private static var volumeAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static var muteAddr = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    private static var fallbackAccum = 0.0

    private static func device() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return id
    }

    static func get() -> Double? {
        guard let dev = device(), AudioObjectHasProperty(dev, &volumeAddr) else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(dev, &volumeAddr, 0, nil, &size, &v) == noErr else { return nil }
        return Double(v)
    }

    /// Change volume by delta (-1...1). Returns the new level if known.
    @discardableResult
    static func adjust(by delta: Double) -> Double? {
        if let dev = device(), let cur = get() {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(dev, &volumeAddr, &settable) == noErr, settable.boolValue {
                var nv = Float32(min(1, max(0, cur + delta)))
                let size = UInt32(MemoryLayout<Float32>.size)
                if AudioObjectSetPropertyData(dev, &volumeAddr, 0, nil, size, &nv) == noErr {
                    if delta > 0, AudioObjectHasProperty(dev, &muteAddr) {
                        var off = UInt32(0)
                        AudioObjectSetPropertyData(dev, &muteAddr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &off)
                    }
                    return Double(nv)
                }
            }
        }
        // Device without software volume (e.g. some HDMI/USB): step with media keys.
        fallbackAccum += delta
        let step = 1.0 / 16.0
        while fallbackAccum >= step { MediaKey.post(MediaKey.soundUp); fallbackAccum -= step }
        while fallbackAccum <= -step { MediaKey.post(MediaKey.soundDown); fallbackAccum += step }
        return nil
    }
}

// MARK: - Smooth brightness (DisplayServices, built-in display) with media-key fallback

enum Brightness {
    private typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let getFn: GetFn? = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetFn.self) }
    private static let setFn: SetFn? = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetFn.self) }
    private static var fallbackAccum = 0.0

    private static func builtinDisplay() -> CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &n) == .success else { return nil }
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 && CGDisplayIsAsleep($0) == 0 }
    }

    private static func current() -> Double? {
        guard let get = getFn, let d = builtinDisplay() else { return nil }
        var cur: Float = 0
        return get(d, &cur) == 0 ? Double(cur) : nil
    }

    static func set(atMost v: Double) {
        if let cur = current(), cur > v { adjust(by: v - cur) }
    }

    static func set(atLeast v: Double) {
        if let cur = current(), cur < v { adjust(by: v - cur) }
    }

    @discardableResult
    static func adjust(by delta: Double) -> Double? {
        if let get = getFn, let set = setFn, let d = builtinDisplay() {
            var cur: Float = 0
            if get(d, &cur) == 0 {
                let nv = Float(min(1, max(0, Double(cur) + delta)))
                if set(d, nv) == 0 { return Double(nv) }
            }
        }
        fallbackAccum += delta
        let step = 1.0 / 16.0
        while fallbackAccum >= step { MediaKey.post(MediaKey.brightnessUp); fallbackAccum -= step }
        while fallbackAccum <= -step { MediaKey.post(MediaKey.brightnessDown); fallbackAccum += step }
        return nil
    }
}
