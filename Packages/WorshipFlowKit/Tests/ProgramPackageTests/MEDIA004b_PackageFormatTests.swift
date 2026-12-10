// MEDIA-004b item 7: program package format 3. A package that holds a live source is something build 224 (which reads up to format 2) cannot
// read, so a build with live sources writes 3, reads 1, 2 and 3, and refuses 4 and above as "newer".
import Testing
import Foundation
import Domain
@_spi(ProgramPackage) import Persistence
@testable import ProgramPackage

@Suite struct MEDIA004b_PackageFormatTests {
    @Test func theFormatThisBuildWritesIsThree() {
        #expect(ProgramFormat.version == 3)
    }

    @Test func aPackageWithALiveSourceIsWrittenAsFormatThree() async throws {
        let rig = try Rig()
        let home = try await HomeProgram.make(rig)
        let live = try await home.store.addMediaAsset(name: "Stage camera", kind: .live, path: "STUDIO (Camera 1)", bookmark: nil,
                                                      duration: nil, pixelWidth: nil, pixelHeight: nil)
        var slides = try await home.store.slides(of: home.songTwo)
        slides[0].content.background = MediaSelection(assetID: live.id, kind: .live, duration: nil)
        try await home.store.updateSlide(slides[0])
        let package = try await home.export()
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: package.appendingPathComponent(ProgramFormat.manifestName))) as? [String: Any])
        #expect(object["formatVersion"] as? Int == 3)
    }

    @Test(arguments: [1, 2, 3])
    func formatsOneTwoAndThreeAreRead(_ version: Int) async throws {
        let rig = try Rig()
        let home = try await HomeProgram.make(rig)
        let package = try await home.export()
        try editManifest(package) { $0["formatVersion"] = version }
        let contents = try ProgramPackageContents.open(package)
        #expect(contents.document.formatVersion == version)
    }

    @Test(arguments: [4, 99, Int.max])
    func aFormatAboveThreeIsRefusedAsNewerNotAsDamaged(_ version: Int) async throws {
        let rig = try Rig()
        let home = try await HomeProgram.make(rig)
        let package = try await home.export()
        try editManifest(package) { $0["formatVersion"] = version }
        do { _ = try ProgramPackageContents.open(package); Issue.record("expected a refusal") }
        catch let error as ProgramPackageError {
            #expect(error == .newerFormat(found: version, supported: 3))
            let message = try #require(error.errorDescription)
            #expect(message.contains("newer") && !message.contains("damaged"))
        }
    }
}
