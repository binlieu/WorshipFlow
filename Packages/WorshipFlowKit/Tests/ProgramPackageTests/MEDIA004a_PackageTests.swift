// MEDIA-004a (LIB, MEDIA): a program package that holds a live source carries its name and nothing else: no file is copied, the package is not refused
// for having no file behind it, and importing it on a Mac where the source is not on the network gives an item that simply reports "not found".
import Testing
import Foundation
import Domain
@_spi(ProgramPackage) import Persistence
@testable import ProgramPackage

@Suite struct MEDIA004a_PackageTests {
    private func homeWithLiveBackground(_ rig: Rig) async throws -> (HomeProgram, MediaAsset) {
        let home = try await HomeProgram.make(rig)
        let live = try await home.store.addMediaAsset(name: "Stage camera", kind: .live, path: "STUDIO (Camera 1)", bookmark: nil,
                                                      duration: nil, pixelWidth: nil, pixelHeight: nil)
        var slides = try await home.store.slides(of: home.songTwo)
        slides[0].content.background = MediaSelection(assetID: live.id, kind: .live, duration: nil)
        try await home.store.updateSlide(slides[0])
        return (home, live)
    }

    @Test func aLiveBackgroundTravelsAsItsNameOnlyAndNoFileIsCopiedForIt() async throws {
        let rig = try Rig()
        let (home, live) = try await homeWithLiveBackground(rig)
        let package = try await home.export()
        let manifest = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: package.appendingPathComponent(ProgramFormat.manifestName))) as? [String: Any])
        let assets = try #require(manifest["mediaAssets"] as? [[String: Any]])
        let entry = try #require(assets.first { ($0["id"] as? String) == live.id.uuidString })
        #expect(entry["kind"] as? String == "live" && entry["file"] as? String == "STUDIO (Camera 1)")
        let files = (manifest["media"] as? [[String: Any]] ?? []).compactMap { $0["file"] as? String }
        #expect(!files.contains("STUDIO (Camera 1)") && !files.contains { $0.contains("Camera") })
        #expect(!rig.listing(package.appendingPathComponent("media")).contains { $0.contains("Camera") })
        #expect(try ProgramPackageContents.open(package).document.mediaAssets.contains { $0.kind == .live })
    }

    @Test func importingItOnAnotherMacGivesALiveItemThatReportsNotFoundNotAnError() async throws {
        let rig = try Rig()
        let (home, live) = try await homeWithLiveBackground(rig)
        let package = try await home.export()
        let church = try rig.openStore("church")
        let result = try await ProgramImporter.apply(try ProgramPackageContents.open(package), into: church)
        let imported = try #require(try await church.mediaAssets(kind: nil).first { $0.id == live.id })
        #expect(imported.kind == .live && imported.path == "STUDIO (Camera 1)" && imported.liveSourceName == "STUDIO (Camera 1)")
        #expect(imported.markIn == nil && imported.markOut == nil && imported.bookmark == nil)
        let backgrounds = try await home.sermonBackgrounds(in: church)
        #expect(backgrounds.first??.kind == .live && backgrounds.first??.assetID == live.id)
        #expect(!result.warnings.contains { $0.localizedCaseInsensitiveContains("missing") && $0.contains("Camera") })
    }

    @Test func marksAndMarkersOnALiveEntryAreNotImported() async throws {
        let rig = try Rig()
        let (home, live) = try await homeWithLiveBackground(rig)
        let package = try await home.export()
        try editManifest(package) { root in
            var assets = root["mediaAssets"] as? [[String: Any]] ?? []
            for i in assets.indices where (assets[i]["id"] as? String) == live.id.uuidString { assets[i]["markIn"] = 1.0; assets[i]["markOut"] = 4.0 }
            root["mediaAssets"] = assets
        }
        let church = try rig.openStore("church")
        let result = try await ProgramImporter.apply(try ProgramPackageContents.open(package), into: church)
        let imported = try #require(try await church.mediaAssets(kind: nil).first { $0.id == live.id })
        #expect(imported.markIn == nil && imported.markOut == nil)
        #expect(result.warnings.contains { $0.contains("live source") && $0.contains("marks") })
    }
}
