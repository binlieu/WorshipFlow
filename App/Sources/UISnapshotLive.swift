// MEDIA-004b item 8 (debug builds only): `UI_SNAPSHOT_LIVE=1` with the ui-snapshots hook, a temporary --library and --silent-audio. It looks for the NDI
// source whose name contains `UI_SNAPSHOT_LIVE_SOURCE` (the finder runs only for this lookup), adds it to the bin as a live source, makes it the background
// layer, shows the Media mode and writes a picture of the operator window while it is receiving, when it is lost (if the sender is stopped from
// outside during `UI_SNAPSHOT_LIVE_SECONDS`, default 20) and when it is back. One line per second says what the registry reports. Nothing makes sound.
#if DEBUG || WF_MEASURE
import AppKit
import Domain
import OperatorCore

extension AppModel {
    func runLiveSourceScenario(note: @MainActor (String) -> Void, capture: @MainActor (String) async -> Void, window: NSWindow?) async {
        guard let workspace, let media else { note("live: no models"); return }
        let env = ProcessInfo.processInfo.environment
        let wanted = env["UI_SNAPSHOT_LIVE_SOURCE"] ?? ""
        let seconds = Int(env["UI_SNAPSHOT_LIVE_SECONDS"] ?? "") ?? 20
        window?.setContentSize(NSSize(width: 1440, height: 900))
        window?.center()
        workspace.setMode(.media)
        note("live: availability \(AppLiveSources.boundary.availability)")
        livePicker.open()
        var found: LiveSourceInfo?
        for _ in 0..<150 {
            found = livePicker.sources.first { wanted.isEmpty || $0.name.localizedCaseInsensitiveContains(wanted) }
            if found != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        note("live: finder offered \(livePicker.sources.count) source(s); chose \(found == nil ? "none" : "one")")
        livePicker.close()
        guard let found, let asset = await media.addLiveSource(named: found.name) else { note("live: nothing to add"); return }
        media.kindFilter = nil
        media.setBackground(asset.id)
        selectBinItem(asset.id)
        var captured: Set<String> = []
        var last = ""
        for second in 0..<seconds {
            try? await Task.sleep(for: .seconds(1))
            let status = media.liveStatuses[asset.id]
            let state = status.map { "\($0.state)" } ?? "none"
            let size = (status?.width).flatMap { w in (status?.height).map { "\(w)x\($0)" } } ?? "-"
            note("live t=\(second + 1)s state \(state) size \(size) received \(status?.hasReceived ?? false) rate \(status?.frameRate.map { String(format: "%.2f", $0) } ?? "-") picture \(mediaRegistry.livePixelBuffer(for: asset.id) != nil) badge \(status?.badge(at: AppLiveSources.now()) ?? "-") text \(status?.operatorText(at: AppLiveSources.now()) ?? "-")")
            let kind: String
            switch status?.state {
            case .receiving: kind = captured.contains("lost") ? "back" : "receiving"
            case .lost: kind = "lost"
            default: kind = "connecting"
            }
            if kind != last, !captured.contains(kind), kind != "connecting" {
                try? await Task.sleep(for: .milliseconds(1200))      // let the views follow the state
                await capture("live-media-\(kind)")
                captured.insert(kind)
            }
            last = kind
        }
    }
}
#endif
