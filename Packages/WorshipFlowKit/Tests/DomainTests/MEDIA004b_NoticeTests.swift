// MEDIA-004b item 5 (ADR-0010): where a live source is chosen or added the words say it works with NDI®: the mark on first use, the trademark line near it,
// a link to ndi.video; the About window carries the trademark line and the notice. NDI is never part of a product or feature name of ours.
import Testing
import Foundation
import Domain

@Suite struct MEDIA004b_NoticeTests {
    @Test func theTrademarkLineIsNDIsOwnWords() {
        #expect(LiveSourceNotice.trademarkLine == "NDI® is a registered trademark of Vizrt NDI AB.")
    }

    @Test func theLinkIsNDIsSite() {
        #expect(LiveSourceNotice.siteURL.absoluteString == "https://ndi.video")
    }

    @Test func everyTextThatNamesNDIMarksItsFirstUse() {
        for text in LiveSourceNotice.allTexts {
            let first = text.range(of: "NDI")
            #expect(first != nil)
            if let first { #expect(text[first.upperBound...].hasPrefix("®"), "\(text)") }
        }
    }

    @Test func thePickerTextSaysItWorksWithNDIAndNamesNoProduct() {
        #expect(LiveSourceNotice.pickerTitle == "Add live source (NDI®)")
        #expect(LiveSourceNotice.pickerIntro.contains("NDI®") && LiveSourceNotice.pickerIntro.contains("live source"))
        #expect(LiveSourceNotice.buttonHelp.contains("NDI®"))
        // the visible name of the feature stays "live source"
        #expect(LiveSourceNotice.entryTitle == "Add live source")
    }

    @Test func aMissingRuntimeMessageSaysNDIAndThatItIsNotInstalled() {
        let entry = LiveSourceEntry(availability: .runtimeMissing(downloadText: "x"))
        #expect(entry.message?.contains("NDI®") == true && entry.message?.contains("not installed") == true)
    }

    @Test func theAboutWindowCarriesTheTrademarkLineAndTheNoticeIsNamed() {
        #expect(AboutInfo.thirdPartyNotices.contains { $0.contains(LiveSourceNotice.trademarkLine) })
        #expect(AboutInfo.thirdPartyNotices.contains { $0.contains("not a product of Vizrt NDI AB") && $0.contains("not sponsored or endorsed") })
        #expect(AboutInfo.ndiNoticeResource == "NOTICE-NDI")
        #expect(AboutInfo.ndiNoticeExtension == "md")
    }

    @Test func noTextOfOursPutsNDIInAProductOrFeatureName() {
        #expect(!AboutInfo.summary.contains("NDI"))
        #expect(!LiveSourceNotice.entryTitle.contains("NDI"))
    }
}
