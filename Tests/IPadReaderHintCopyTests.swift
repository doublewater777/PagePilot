import Foundation
import XCTest

final class IPadReaderHintCopyTests: XCTestCase {
    func testIPadReaderHintCopyIsLocalizedForSupportedLanguages() throws {
        let expected: [String: (title: String, detail: String, forbidden: [String])] = [
            "en": (
                title: "Remote Page Turns on iPad",
                detail: "Connect this iPad in Page Turn on your iPhone to flip pages from your iPhone or via Apple Watch relayed through your iPhone.",
                forbidden: ["Live Activity", "paired Apple Watch"]
            ),
            "zh-Hans": (
                title: "在 iPad 上遥控翻页",
                detail: "在配对的 iPhone 上打开「翻页」连接此 iPad，即可用 iPhone 或经 iPhone 中转的 Apple Watch 翻页。",
                forbidden: ["实时活动", "已配对的 Apple Watch"]
            ),
            "de": (
                title: "Auf dem iPad per Fernbedienung blättern",
                detail: "Verbinde dieses iPad auf deinem iPhone unter „Umblättern“, um per iPhone oder über die per iPhone verbundene Apple Watch umzublättern.",
                forbidden: ["Live-Aktivität", "gekoppelten Apple Watch"]
            ),
            "es": (
                title: "Pasa páginas a distancia en el iPad",
                detail: "Conecta este iPad en Pasar página en tu iPhone para pasar páginas desde el iPhone o con el Apple Watch mediante tu iPhone.",
                forbidden: ["Actividad en Vivo", "Apple Watch emparejado"]
            ),
            "fr": (
                title: "Tourner les pages à distance sur iPad",
                detail: "Connectez cet iPad dans Tourner les pages sur votre iPhone pour tourner les pages depuis l’iPhone ou avec l’Apple Watch relayée par l’iPhone.",
                forbidden: ["activité en direct", "Apple Watch jumelée"]
            ),
        ]

        for (language, strings) in expected {
            let bundleURL = try XCTUnwrap(
                Bundle.main.url(forResource: language, withExtension: "lproj"),
                "Missing localization bundle for \(language)"
            )
            let bundle = try XCTUnwrap(Bundle(url: bundleURL))

            let title = bundle.localizedString(forKey: "onboarding_ipad_reader_hint_title", value: nil, table: nil)
            let detail = bundle.localizedString(forKey: "onboarding_ipad_reader_hint_detail", value: nil, table: nil)

            XCTAssertEqual(title, strings.title, "\(language) title")
            XCTAssertEqual(detail, strings.detail, "\(language) detail")
            XCTAssertTrue(detail.contains("iPhone"), "\(language) iPad hint must clarify iPhone relay")
            for forbidden in strings.forbidden {
                XCTAssertFalse(detail.contains(forbidden), "\(language) iPad hint must not contain \(forbidden)")
            }
        }
    }
}
