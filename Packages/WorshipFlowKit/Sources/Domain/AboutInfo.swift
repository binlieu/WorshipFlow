// UI-004: the words of the About window, kept here so a test can check them. The developer's name and e-mail address are the
// only personal details; the third-party notices repeat NOTICE and the README.
import Foundation

public enum AboutInfo {
    public static let summary = "WorshipFlow is a local-first Mac app for presenting worship lyrics, Scripture, slides, images and video on the audience screen, the stage monitors and the broadcast feed, each with its own look. It keeps working without the internet."
    public static let developerLine = "Developed by Simon Lieu"
    public static let developerEmail = "me@simonlieu.com"
    public static let developerMailURL = URL(string: "mailto:me@simonlieu.com")!
    public static let projectURL = URL(string: "https://github.com/binlieu/WorshipFlow")!
    public static let licenceLine = "Released under the Apache License 2.0."
    /// The notice file the app carries in its resources (the repository's NOTICE-NDI.md) and the About window shows or opens.
    public static let ndiNoticeResource = "NOTICE-NDI"
    public static let ndiNoticeExtension = "md"
    public static let thirdPartyNotices: [String] = [
        "Blackmagic DeckLink SDK include files: copyright Blackmagic Design, used unmodified under the licence notice in each file. The Desktop Video driver is not included. \"DeckLink\" and \"Blackmagic Design\" are trademarks of Blackmagic Design Pty. Ltd.; this app is not affiliated with or endorsed by Blackmagic Design.",
        "\(LiveSourceNotice.trademarkLine) WorshipFlow can work with NDI® sources through the NDI® runtime that you install yourself; the runtime is not part of WorshipFlow. WorshipFlow is not a product of Vizrt NDI AB and is not sponsored or endorsed by it. NDI SDK header files: copyright Vizrt NDI AB, used unmodified under the MIT licence printed in each file. More about NDI®: https://ndi.video",
        "GRDB.swift: copyright Gwendal Roué, MIT License, used for SQLite access.",
        "Inter 4.1: copyright The Inter Project Authors, SIL Open Font License 1.1, used unmodified for the operator interface. The licence text is in the app bundle (Resources/Inter/LICENSE.txt).",
        "No Bible translation text is included with the app.",
    ]
}
