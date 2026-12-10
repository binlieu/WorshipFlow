// MEDIA-004a: the app's side of live sources (network video): which boundary this build uses, the picker sheet behind "Add live source", the
// operator's notice bar for a lost or missing source, and the small picture the Media tab's player shows. The decisions are in OperatorCore
// (`LiveSourcePickerModel`, `MediaModel+Live`) and Domain (`LiveSourceStatus`, `LiveSourceEntry`); this file only shows and forwards.
import SwiftUI
import VideoToolbox
import CoreVideo
import Domain
import MediaEngine
import OperatorCore

/// Which boundary this build uses (MEDIA-004b, ADR-0010). The real one, `NDILiveSources`, loads the NDI runtime the user installed; where it is not
/// installed the Add live source entry says so (with where to get it) and nothing else is affected. A launch with `--fake-live-source` uses the fake
/// instead (two named sources on a pretend network, no runtime and no network needed).
enum AppLiveSources {
    static let flag = "--fake-live-source"

    static let fake: FakeLiveSources? = {
        guard CommandLine.arguments.contains(flag) else { return nil }
        let fake = FakeLiveSources(frameRate: 30, width: 320, height: 180)
        fake.setSource("FAKE (Camera 1)")
        fake.setSource("FAKE (Slides)")
        return fake
    }()

    static let boundary: any LiveSourceBoundary = fake ?? NDILiveSources()

    /// Seconds on the clock the receivers use.
    static func now() -> Double { ProcessInfo.processInfo.systemUptime }
}

extension AppModel {
    /// Adds a live source to the bin by name (the registry learns of it when the bin reloads).
    func addLiveSource(named name: String) async -> Bool {
        await media?.addLiveSource(named: name) != nil
    }
}

/// The operator's notice for each live source that is lost or was never found: in every mode (it sits with the other messages), refreshed once a
/// second only while such a notice could change (a source that is fine ticks nothing).
struct LiveSourceBars: View {
    @Bindable var media: MediaModel

    var body: some View {
        if media.liveStatuses.values.contains(where: { $0.state != .receiving }) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                ForEach(media.liveNotices(at: AppLiveSources.now())) { notice in
                    MessageCard(message: notice.text) { EmptyView() }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Tok.bg)
                        .accessibilityLabel("Live source \(notice.itemName): \(notice.text)")
                }
            }
        }
    }
}

/// A frame of a live source as a small picture, looked up a few times a second while it is on screen.
struct LivePreviewImage: View {
    let app: AppModel
    let assetID: UUID

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            ZStack {
                Tok.surface3
                if let buffer = app.mediaRegistry.livePixelBuffer(for: assetID), let image = Self.image(buffer) {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right").font(.wf(11)).foregroundStyle(Tok.muted)
                }
            }
        }
        .frame(width: 46, height: 26)
        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
        .accessibilityHidden(true)
    }

    static func image(_ buffer: CVPixelBuffer) -> CGImage? {
        var out: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &out)
        return out
    }
}

/// The live item chosen in the Media tab's player: a small picture, its state, and (only where the fake is in use) controls to drop and bring back the
/// pretend source so the lost and returned states can be seen.
struct LiveStripInfo: View {
    let app: AppModel
    @Bindable var media: MediaModel
    let asset: MediaAsset

    var body: some View {
        HStack(spacing: 8) {
            LivePreviewImage(app: app, assetID: asset.id)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let now = AppLiveSources.now()
                Text(media.liveStatuses[asset.id].flatMap { $0.operatorText(at: now) } ?? stateWord(now))
                    .font(.wf(11)).foregroundStyle(Tok.muted).lineLimit(1).truncationMode(.tail)
                    .help(asset.liveSourceName ?? "")
            }
            if let fake = AppLiveSources.fake, let name = asset.liveSourceName {
                Button("Fake: drop") { fake.dropSource(name) }.buttonStyle(HeaderButtonStyle())
                    .help("Test only: the pretend source leaves the network")
                Button("Fake: return") { fake.setSource(name) }.buttonStyle(HeaderButtonStyle())
                    .help("Test only: the pretend source comes back")
            }
        }
    }

    private func stateWord(_ now: Double) -> String {
        guard let status = media.liveStatuses[asset.id] else { return "Live source: \(asset.liveSourceName ?? "")" }
        let size = (status.width != nil && status.height != nil) ? " \u{00B7} \(status.width!)\u{00D7}\(status.height!)" : ""
        return "Receiving \(status.sourceName)\(size)"
    }
}

/// "Add live source": the sources the finder reports, and a field for one that is not listed. The finder runs only while this sheet is open.
struct LiveSourcePickerSheet: View {
    let app: AppModel
    @Bindable var picker: LiveSourcePickerModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LiveSourceNotice.pickerTitle).font(.wfHeadline)
            Text(LiveSourceNotice.pickerIntro)
                .font(.wf(12)).foregroundStyle(Tok.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text(LiveSourceNotice.trademarkLine).font(.wf(11)).foregroundStyle(Tok.muted)
                Link("ndi.video", destination: LiveSourceNotice.siteURL).font(.wf(11))
            }
            if let message = picker.entry.message {
                Text(message).font(.wf(12)).foregroundStyle(Tok.text)
                if let link = picker.entry.linkText { Text(link).font(.wf(12)).foregroundStyle(Tok.muted).textSelection(.enabled) }
            }
            List(picker.sources) { source in
                Button { picker.manualName = source.name } label: {
                    HStack {
                        Image(systemName: "dot.radiowaves.left.and.right").frame(width: 15)
                        Text(source.name).lineLimit(1)
                        Spacer()
                        if let address = source.address { Text(address).font(.wfMono(11)).foregroundStyle(Tok.muted) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Live source \(source.name)")
                .accessibilityAddTraits(picker.manualName == source.name ? .isSelected : [])
            }
            .frame(minHeight: 120)
            if let note = picker.note { Text(note).font(.wf(12)).foregroundStyle(Tok.muted).fixedSize(horizontal: false, vertical: true) }
            TextField("Source name (as it shows on the network)", text: $picker.manualName)
                .textFieldStyle(.roundedBorder).focused($nameFocused)
                .onSubmit { add() }
                .accessibilityLabel("Live source name")
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add") { add() }.keyboardShortcut(.defaultAction).disabled(picker.nameToAdd == nil || !picker.entry.isEnabled)
            }
        }
        .padding(16).frame(width: 460)
        .onAppear { picker.open(); nameFocused = true }
        .onDisappear { picker.close() }
    }

    private func add() {
        guard let name = picker.nameToAdd, picker.entry.isEnabled else { return }
        Task { if await app.addLiveSource(named: name) { dismiss() } }
    }
}
