// MEDIA-004a (MEDIA, SYS): migration v16 changes no table and no column. It exists so that a build that does not know the `live` media kind refuses
// the library through the newer-library guard (ADR-0010 decision 5, as v15 in ADR-0009). Tests first: a v15 library migrates and keeps every row byte
// for byte, the guard refuses a v16 library for a build that knows only v15 (the guard's own seam, `newerMigration(in:known:)`), the copy before the
// step is the v15 library, a live item stores its source name, and the marks rules refuse a live item as they refuse a picture.
import Testing
import Foundation
import GRDB
import Domain
@testable import Persistence

@Suite struct MEDIA004a_MigrationTests {
    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("wf-media004a-\(UUID().uuidString)", isDirectory: true)
    }

    /// A v15 library with content in the tables the media and show slices write to, markers included.
    private func v15Library(at file: URL) async throws -> UUID {
        let old = try LibraryStore.open(at: file, migratingUpTo: "v15")
        let lib = try await old.createLibrary(name: "Songs")
        let p = try await old.createPresentation(in: lib.id, title: "Song", kind: .song)
        _ = try await old.appendSlide(to: p.id, content: SlideContent(primary: "one", secondary: "một"))
        let video = try await old.addMediaAsset(name: "Loop", kind: .video, path: "/media/loop.mov", bookmark: nil, duration: 12.5, pixelWidth: 1920, pixelHeight: 1080)
        _ = try await old.addMediaAsset(name: "Picture", kind: .image, path: "/media/pic.png", bookmark: Data([1, 2]), duration: nil, pixelWidth: 10, pixelHeight: 20)
        _ = try await old.addMediaAsset(name: "Hymn", kind: .audio, path: "/media/hymn.mp3", bookmark: nil, duration: 30, pixelWidth: nil, pixelHeight: nil)
        _ = try await old.setMediaMarks(markIn: 1, markOut: 5, forAsset: video.id)
        _ = try await old.addMediaMarker(forAsset: video.id, time: 2, name: "Cue")
        try await old.saveScreenProfiles([ScreenProfile(name: "Audience", role: .audience, destination: .window)])
        try old.close()
        return video.id
    }

    private func dump(_ store: LibraryStore) async throws -> [String: [[String]]] {
        try await store.writer.read { db in
            var out: [String: [[String]]] = [:]
            let virtual = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND sql LIKE 'CREATE VIRTUAL%'")
            for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name") {
                if table == "grdb_migrations" || virtual.contains(table) || virtual.contains(where: { table.hasPrefix($0 + "_") }) { continue }
                let names = try db.columns(in: table).map(\.name)
                let rows = try Row.fetchAll(db, sql: "SELECT \(names.map { "\"\($0)\"" }.joined(separator: ", ")) FROM \"\(table)\"")
                out[table] = rows.map { row in names.map { String(describing: row[$0] as DatabaseValue) } }.sorted { $0.joined(separator: "\u{1}") < $1.joined(separator: "\u{1}") }
                out[table + "#columns"] = [names]
            }
            return out
        }
    }

    private func backups(in dir: URL) -> [String] {
        let folder = dir.appendingPathComponent(LibraryStore.importBackupFolderName, isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("Library before migration") && $0.hasSuffix(".sqlite") }.sorted()
    }

    @Test func v16ChangesNoTableAndNoColumnAndKeepsEveryRowByteForByte() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Library.sqlite")
        _ = try await v15Library(at: file)
        let before = try LibraryStore.open(at: file, migratingUpTo: "v15")
        let snapshot = try await dump(before)
        try before.close()

        let after = try LibraryStore.open(at: file)
        #expect(try await after.appliedMigrations() == (1...16).map { "v\($0)" })
        #expect(try await dump(after) == snapshot)
        try after.close()
        let again = try LibraryStore.open(at: file)
        #expect(try await again.appliedMigrations().filter { $0 == "v16" }.count == 1)
        #expect(try await dump(again) == snapshot)
    }

    @Test func aBuildThatKnowsOnlyV15RefusesAV16LibraryWithTheExistingMessage() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Library.sqlite")
        let store = try LibraryStore.open(at: file)
        _ = try await store.addMediaAsset(name: "Camera", kind: .live, path: "STUDIO (Camera 1)", bookmark: nil, duration: nil, pixelWidth: nil, pixelHeight: nil)
        try store.close()

        let v15Build = (1...15).map { "v\($0)" }
        let refusal = try #require(LibraryStore.newerMigration(in: file, known: v15Build))
        #expect(refusal == LibraryFromNewerBuildError(found: "v16", known: "v15"))
        #expect((refusal.errorDescription ?? "").contains("newer WorshipFlow") && (refusal.errorDescription ?? "").contains("Nothing was changed"))
        // This build knows v16 and opens it.
        #expect(LibraryStore.newerMigration(in: file) == nil)
    }

    @Test func aLibraryThatHoldsDataIsCopiedAsideBeforeV16RunsAndTheCopyIsTheV15Library() async throws {
        let dir = folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Library.sqlite")
        _ = try await v15Library(at: file)
        #expect(backups(in: dir).isEmpty)
        let new = try LibraryStore.open(at: file)
        try new.close()
        let made = backups(in: dir)
        #expect(made.count == 1)
        let name = try #require(made.first)
        #expect(name.contains("v15") && name.contains("v16") && name.hasSuffix(".sqlite"))
        let copy = dir.appendingPathComponent(LibraryStore.importBackupFolderName).appendingPathComponent(name)
        let old = try LibraryStore.open(at: copy, migratingUpTo: "v15")
        #expect(try await old.appliedMigrations().last == "v15")
        #expect(try await old.mediaAssets(kind: nil).count == 3)
        try old.close()
    }

    @Test func aLiveItemStoresItsSourceNameAndNothingElseAndReadsBack() async throws {
        let store = try LibraryStore.inMemory()
        let added = try await store.addMediaAsset(name: "Camera 1", kind: .live, path: "STUDIO (Camera 1)", bookmark: nil, duration: nil, pixelWidth: nil, pixelHeight: nil)
        #expect(added.kind == .live && added.path == "STUDIO (Camera 1)" && added.liveSourceName == "STUDIO (Camera 1)")
        #expect(added.bookmark == nil && added.duration == nil && added.markIn == nil && added.markOut == nil)
        let all = try await store.mediaAssets(kind: nil)
        #expect(all.map(\.kind) == [.live])
        #expect(try await store.mediaAssets(kind: .live).map(\.path) == ["STUDIO (Camera 1)"])
        // The same name is the same item.
        let again = try await store.addMediaAsset(name: "Other label", kind: .live, path: "STUDIO (Camera 1)", bookmark: nil, duration: nil, pixelWidth: nil, pixelHeight: nil)
        #expect(again.id == added.id)
        // A video has no source name.
        let video = try await store.addMediaAsset(name: "V", kind: .video, path: "/m/v.mov", bookmark: nil, duration: 5, pixelWidth: nil, pixelHeight: nil)
        #expect(video.liveSourceName == nil)
    }

    @Test func aLiveItemRefusesMarksAsAPictureDoes() async throws {
        let store = try LibraryStore.inMemory()
        let live = try await store.addMediaAsset(name: "Camera", kind: .live, path: "STUDIO (Camera 1)", bookmark: nil, duration: nil, pixelWidth: nil, pixelHeight: nil)
        let picture = try await store.addMediaAsset(name: "Pic", kind: .image, path: "/m/p.png", bookmark: nil, duration: nil, pixelWidth: 1, pixelHeight: 1)
        await #expect(throws: StoreError.invalidValue) { _ = try await store.setMediaMarks(markIn: 1, markOut: 2, forAsset: picture.id) }
        await #expect(throws: StoreError.invalidValue) { _ = try await store.setMediaMarks(markIn: 1, markOut: 2, forAsset: live.id) }
        // Clearing marks that were never there is not an error.
        _ = try await store.clearMediaMarks(forAsset: live.id)
    }
}
