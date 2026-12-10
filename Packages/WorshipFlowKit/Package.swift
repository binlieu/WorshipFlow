// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WorshipFlowKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "RenderEngine", targets: ["RenderEngine"]),
        .library(name: "MediaEngine", targets: ["MediaEngine"]),
        .library(name: "OutputEngine", targets: ["OutputEngine"]),
        .library(name: "Persistence", targets: ["Persistence"]),
        .library(name: "OperatorCore", targets: ["OperatorCore"]),
        .library(name: "SDIEngine", targets: ["SDIEngine"]),
        .library(name: "DeckLinkSDI", targets: ["DeckLinkSDI"]),
        .library(name: "CueEngine", targets: ["CueEngine"]),
        .library(name: "ScriptureEngine", targets: ["ScriptureEngine"]),
        .library(name: "ScriptureStore", targets: ["ScriptureStore"]),
        .library(name: "CueStore", targets: ["CueStore"]),
        .library(name: "MIDIIO", targets: ["MIDIIO"]),
        .library(name: "RemoteControl", targets: ["RemoteControl"]),
        .library(name: "ProgramPackage", targets: ["ProgramPackage"]),
        .executable(name: "wf-bible-import", targets: ["BibleImportTool"]),
        .executable(name: "wf-looks-probe", targets: ["LooksProbe"]),
        .executable(name: "wf-test-data-import", targets: ["TestDataImportTool"]),
        .executable(name: "wf-ndi-probe", targets: ["NDIProbe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
    ],
    targets: [
        // Platform-independent rules. Must not import AppKit, SwiftUI, Metal, AVFoundation.
        .target(name: "Domain"),
        .target(name: "RenderEngine", dependencies: ["Domain"]),
        .target(name: "MediaEngine", dependencies: ["Domain", "NDIC"]),
        // MEDIA-004b: the NDI bridge (ADR-0010). Plain C around the SDK's own unmodified headers in sdk/; the NDI runtime is loaded with dlopen
        // at run time, never linked and never bundled. Normal builds and tests need no NDI library.
        .target(name: "NDIC",
                exclude: ["sdk/README.md"],
                cSettings: [.headerSearchPath("sdk")]),
        .target(name: "OutputEngine", dependencies: ["Domain", "RenderEngine", "SDIEngine"]),
        .target(name: "Persistence", dependencies: ["Domain", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "PersistenceTests", dependencies: ["Persistence", "Domain"]),
        // SYS-002 settings storage tests, separate so parallel slices do not block each other.
        .testTarget(name: "SettingsStoreTests", dependencies: ["Persistence", "Domain"]),
        // STAGE-001a: stage layouts and timers, separate targets so parallel slices do not block each other.
        .testTarget(name: "StageTests", dependencies: ["Domain"]),
        .testTarget(name: "StageStoreTests", dependencies: ["Persistence", "Domain"]),
        // MEDIA-002: media transport rules.
        .testTarget(name: "MediaRulesTests", dependencies: ["Domain"]),
        .testTarget(name: "MediaEngineTests", dependencies: ["MediaEngine", "Domain", "NDIC"]),
        // SLIDE-001a: slide objects (shapes, images, text boxes) across model, compositor and storage.
        .testTarget(name: "SlideObjectTests", dependencies: ["Domain", "RenderEngine", "Persistence"]),
        // HW-001: SDI device abstraction, scheduler, connector planning and simulator. No vendor SDK here.
        .target(name: "SDIEngine", dependencies: ["Domain"]),
        .testTarget(name: "SDIEngineTests", dependencies: ["SDIEngine", "Domain"]),
        // HW-003: Blackmagic DeckLink bridge. DeckLinkC is Objective-C++ around the vendor headers in sdk/
        // (ADR-0006); its public header is plain Objective-C. DeckLinkSDI adapts it to the SDIEngine protocols.
        .target(name: "DeckLinkC",
                exclude: ["sdk/README.md"],
                cxxSettings: [.headerSearchPath("sdk")],
                linkerSettings: [.linkedFramework("CoreFoundation"), .linkedFramework("Foundation"), .linkedFramework("CoreVideo")]),
        .target(name: "DeckLinkSDI", dependencies: ["DeckLinkC", "SDIEngine", "Domain"]),
        .testTarget(name: "DeckLinkSDITests", dependencies: ["DeckLinkSDI", "DeckLinkC", "SDIEngine"]),
        // CUE-001: show-control rules (actions, macros, schedule, playback markers, MIDI mapping). Pure Swift.
        .target(name: "CueEngine", dependencies: ["Domain"]),
        .testTarget(name: "CueEngineTests", dependencies: ["CueEngine", "Domain"]),
        // LIB-004: scripture references, verse splitting into slides, translation file format. Pure Swift.
        .target(name: "ScriptureEngine", dependencies: ["Domain"]),
        .testTarget(name: "ScriptureEngineTests", dependencies: ["ScriptureEngine", "Domain"]),
        // LIB-004b: translations stored in the church library, and the command-line importer (ADR-0008).
        .target(name: "ScriptureStore", dependencies: ["ScriptureEngine", "Persistence", "Domain", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "ScriptureStoreTests", dependencies: ["ScriptureStore", "ScriptureEngine", "Persistence"]),
        // UI-005h: measures the output looks (rectangles, pictures, frame time); run by hand.
        .executableTarget(name: "LooksProbe", dependencies: ["Domain", "RenderEngine", "SDIEngine"]),
        // MEDIA-004b: run by hand on a Mac with the NDI runtime and a sender; prints sources found, frame size and frames per second.
        .executableTarget(name: "NDIProbe", dependencies: ["Domain", "MediaEngine"]),
        .executableTarget(name: "BibleImportTool", dependencies: ["ScriptureStore", "ScriptureEngine", "Persistence"]),
        // TESTDATA-001: loads the synthetic songs and pictures of scripts/make-test-data.sh into a library through the Persistence API.
        .target(name: "TestDataKit", dependencies: ["Domain", "Persistence"]),
        .executableTarget(name: "TestDataImportTool", dependencies: ["TestDataKit"]),
        .testTarget(name: "TestDataTests", dependencies: ["TestDataKit", "Persistence", "Domain"]),
        // CUE-002a: storage of macros, slide actions, schedule and MIDI bindings in the church library.
        .target(name: "CueStore", dependencies: ["CueEngine", "Persistence", "Domain", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "CueStoreTests", dependencies: ["CueStore", "CueEngine", "Persistence"]),
        // CUE-003: CoreMIDI devices behind a protocol. CUE-004: local remote-control server (off by default).
        .target(name: "MIDIIO", dependencies: ["CueEngine"]),
        .testTarget(name: "MIDIIOTests", dependencies: ["MIDIIO", "CueEngine"]),
        .target(name: "RemoteControl", dependencies: ["CueEngine", "Domain"]),
        .testTarget(name: "RemoteControlTests", dependencies: ["RemoteControl", "CueEngine", "Domain"]),
        // LIB-005: program export and import (a playlist, its presentations and its media as one folder package). Pure Swift,
        // no UI; separate targets so the media slice and this one do not block each other's builds.
        .target(name: "ProgramPackage", dependencies: ["Domain", "CueEngine", "Persistence", .product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "ProgramPackageTests", dependencies: ["ProgramPackage", "Persistence", "Domain", "OperatorCore", .product(name: "GRDB", package: "GRDB.swift")]),
        // Operator workspace logic (view models). SwiftUI views stay in the app target.
        // CUE-002b: OperatorCore also wires the cue rules, their storage, MIDI and the remote server into the app.
        // LIB-004c: and the scripture engine and store (the Scripture view's model).
        .target(name: "OperatorCore", dependencies: ["Domain", "RenderEngine", "Persistence", "CueEngine", "CueStore", "MIDIIO", "RemoteControl", "ScriptureEngine", "ScriptureStore"]),
        .testTarget(name: "OperatorCoreTests", dependencies: ["OperatorCore", "Domain", "Persistence", "CueEngine", "CueStore", "MIDIIO", "RemoteControl", "ScriptureEngine", "ScriptureStore"]),
        // Themes, Looks and props. Separate from DomainTests so slices built in parallel do not block each other.
        .testTarget(name: "CompositionTests", dependencies: ["Domain"]),
        .testTarget(name: "DomainTests", dependencies: ["Domain"]),
        .testTarget(name: "RenderEngineTests", dependencies: ["RenderEngine", "Domain"]),
        .testTarget(name: "OutputEngineTests", dependencies: ["OutputEngine"]),
        // UI-005h: the output looks across model, rasteriser, compositor, fill and key matte, and migration v13.
        .testTarget(name: "UI005hTests", dependencies: ["Domain", "RenderEngine", "SDIEngine", "OutputEngine", "Persistence", "OperatorCore", "ProgramPackage", "ScriptureEngine", .product(name: "GRDB", package: "GRDB.swift")]),
    ],
    cxxLanguageStandard: .cxx17
)
