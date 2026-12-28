import AppKit

/// Play/pause and seek go to the window/tab you're looking at,
/// not to whatever tab or app macOS last thought was "Now Playing".
enum FrontMedia {
    private static let chromium: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi",
        "company.thebrowser.Browser", "com.operasoftware.Opera",
    ]
    private static let safari: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview"]
    /// Native players where Space toggles play/pause in the front window.
    private static let spacePlayers: Set<String> = [
        "com.spotify.client", "com.apple.Music", "com.apple.TV", "com.apple.QuickTimePlayerX",
        "org.videolan.vlc", "com.colliderli.iina", "com.apple.podcasts",
    ]

    private static let queue = DispatchQueue(label: "gz.frontmedia")
    private static var hintShown = false

    // Picks the media on the page: the one playing, else the biggest visible video/audio.
    private static let pickJS =
        "var m=[].slice.call(document.querySelectorAll('video,audio'));" +
        "var on=m.filter(function(e){return !e.paused&&!e.ended;});" +
        "function area(e){var r=e.getBoundingClientRect();return Math.max(0,r.width)*Math.max(0,r.height)+(e.duration>0?1:0);}" +
        "var t=on.length?on[0]:m.sort(function(a,b){return area(b)-area(a);})[0];"

    private static let toggleJS =
        "(function(){" + pickJS +
        "if(!t)return 'none';" +
        "if(on.length){on.forEach(function(e){e.pause();});return 'paused';}" +
        "var p=t.play();if(p&&p.catch)p.catch(function(){});return 'played';})()"

    private static func seekJS(_ s: Double) -> String {
        "(function(){" + pickJS +
        "if(!t||!(t.duration>0))return 'none';" +
        "t.currentTime=Math.max(0,Math.min(t.duration,t.currentTime+(\(s))));return 'seek';})()"
    }

    // MARK: play / pause

    static func playPause() {
        let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        if spacePlayers.contains(bid) { Keys.post("space"); return }
        guard isBrowser(bid) else { MediaKey.post(MediaKey.play); return }
        queue.async {
            let r = runJS(toggleJS, in: bid)
            let url = r == "error" ? tabURL(bid) : ""
            DispatchQueue.main.async {
                switch r {
                case "played": HUD.shared.show(symbol: "play.fill", text: "Play")
                case "paused": HUD.shared.show(symbol: "pause.fill", text: "Pause")
                case "none": MediaKey.post(MediaKey.play)      // no media in this tab
                default:                                         // JavaScript blocked → use the site's own key
                    if let key = siteKey(url) { Keys.post(key) } else {
                        showHintOnce(bid)
                        MediaKey.post(MediaKey.play)
                    }
                }
            }
        }
    }

    // MARK: seek (scrub)

    private static var pendingSeek = 0.0
    private static var seeking = false

    /// Returns false if the front app isn't a browser (caller then uses the arrow keys).
    static func seek(seconds: Double, fallbackKeys: String) -> Bool {
        let bid = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        guard isBrowser(bid) else { return false }
        pendingSeek += seconds
        if seeking { return true }      // coalesce fast scrubbing into one call
        seeking = true
        let amount = pendingSeek; pendingSeek = 0
        queue.async {
            let r = runJS(seekJS(amount), in: bid)
            DispatchQueue.main.async {
                seeking = false
                if r != "seek" { Keys.post(fallbackKeys) }   // arrow keys go to the front tab
                if pendingSeek != 0 { _ = seek(seconds: 0, fallbackKeys: fallbackKeys) }
            }
        }
        return true
    }

    // MARK: helpers

    private static func isBrowser(_ bid: String) -> Bool { chromium.contains(bid) || safari.contains(bid) }

    /// Runs JavaScript in the active tab of the front window. Returns the result or "error".
    private static func runJS(_ js: String, in bid: String) -> String {
        let script = safari.contains(bid)
            ? "tell application id \"\(bid)\" to do JavaScript \"\(js)\" in current tab of front window"
            : "tell application id \"\(bid)\" to execute active tab of front window javascript \"\(js)\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return "error" }
        p.waitUntilExit()
        let result = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if p.terminationStatus != 0 {
            let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            Log.info("FrontMedia: script failed in \(bid): \(e.trimmingCharacters(in: .whitespacesAndNewlines))")
            return "error"
        }
        return result.isEmpty ? "none" : result
    }

    /// The play/pause key of well-known video sites (keys always go to the tab in front).
    private static func siteKey(_ url: String) -> String? {
        let u = url.lowercased()
        if u.contains("youtube.com/") || u.contains("youtu.be/") { return "k" }
        let spaceSites = ["netflix.com", "primevideo.com", "amazon.", "hotstar.com", "jiocinema.com",
                          "twitch.tv", "vimeo.com", "udemy.com", "coursera.org", "disneyplus.com",
                          "zee5.com", "sonyliv.com", "music.youtube.com", "soundcloud.com", "open.spotify.com"]
        return spaceSites.contains { u.contains($0) } ? "space" : nil
    }

    /// URL of the active tab (needs only Automation permission, not JavaScript).
    private static func tabURL(_ bid: String) -> String {
        let script = safari.contains(bid)
            ? "tell application id \"\(bid)\" to get URL of current tab of front window"
            : "tell application id \"\(bid)\" to get URL of active tab of front window"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let out = Pipe()
        p.standardOutput = out; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        p.waitUntilExit()
        return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func showHintOnce(_ bid: String) {
        guard !hintShown else { return }
        hintShown = true
        let where_ = safari.contains(bid) ? "Safari → Develop" : "View → Developer"
        HUD.shared.show(symbol: "exclamationmark.triangle",
                        text: "Turn on \(where_) → Allow JavaScript from Apple Events")
        Log.info("FrontMedia: enable '\(where_) → Allow JavaScript from Apple Events' for front-tab control")
    }
}
