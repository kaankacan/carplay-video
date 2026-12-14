import UIKit
import XCTest
@testable import CarPlayVideo

final class CarBrowserKeyboardTests: XCTestCase {
    @MainActor
    private func descendants(of view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants(of: $0) }
    }

    @MainActor
    func testCompactPadLeavesThePageVisibleAndDoesNotSqueezeTheAddress() throws {
        for size in [CGSize(width: 800, height: 350), CGSize(width: 1280, height: 480),
                     CGSize(width: 480, height: 240)] {
            let keyboard = CarBrowserKeyboard(initial: "https://www.tv8.com.tr/canli-yayin",
                                              placeholder: "Adres yazın", actionTitle: "Git",
                                              submit: { _ in true }, cancel: {})
            keyboard.frame = CGRect(origin: .zero, size: size)
            keyboard.layoutIfNeeded()
            let views = descendants(of: keyboard)
            let panel = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "carWindow.keyboard.panel" })
            let address = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "carWindow.keyboard.value" })
            let cancel = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "carWindow.keyboard.cancel" })
            let submit = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "carWindow.keyboard.submit" })
            let key = try XCTUnwrap(views.first { $0.accessibilityIdentifier == "carWindow.key.q" })

            XCTAssertLessThan(panel.frame.height, size.height, "The keyboard must leave some page visible.")
            XCTAssertLessThanOrEqual(panel.frame.maxY, size.height)
            XCTAssertGreaterThanOrEqual(panel.frame.minX, 0)
            XCTAssertLessThanOrEqual(panel.frame.maxX, size.width)
            let editable = try XCTUnwrap(address as? UIButton)
            XCTAssertEqual(editable.accessibilityValue, "https://www.tv8.com.tr/canli-yayin")
            editable.sendActions(for: .touchUpInside)
            try XCTUnwrap(key as? UIButton).sendActions(for: .touchUpInside)
            XCTAssertEqual(editable.accessibilityValue, "https://www.tv8.com.tr/canli-yayinq")
            XCTAssertGreaterThan(address.frame.width, panel.frame.width / 2,
                                 "The entered address must retain most of the header width.")
            XCTAssertLessThan(cancel.frame.width, address.frame.width)
            XCTAssertLessThan(submit.frame.width, address.frame.width)
            let primary = try XCTUnwrap(submit as? UIButton)
            XCTAssertNotNil(primary.configuration?.image)
            XCTAssertEqual(primary.configuration?.baseBackgroundColor, CarDashboardPalette.accent)
            XCTAssertEqual(primary.configuration?.baseForegroundColor, CarDashboardPalette.ink)
            XCTAssertGreaterThan(primary.convert(primary.bounds, to: panel).midY, panel.bounds.midY)
            XCTAssertGreaterThanOrEqual(primary.bounds.width, 78)
            XCTAssertGreaterThanOrEqual(key.frame.height, 32)
            XCTAssertLessThanOrEqual(key.frame.height, 44)
            XCTAssertFalse(panel.hasAmbiguousLayout)
            XCTAssertFalse(address.hasAmbiguousLayout)

            // A smaller panel must not expose clickable website content behind its backdrop.
            XCTAssertTrue(keyboard.hitTest(CGPoint(x: size.width / 2, y: 1), with: nil) === keyboard)
        }
    }

    @MainActor
    func testCompactRowsKeepURLSymbolsTurkishLettersAndReplacementEditing() throws {
        var submitted: String?
        let keyboard = CarBrowserKeyboard(initial: "https://old.example", placeholder: "Adres yazın",
                                          actionTitle: "Git", submit: { submitted = $0; return true }, cancel: {})
        keyboard.keyboardLanguage = "tr"
        keyboard.frame = CGRect(x: 0, y: 0, width: 800, height: 350)
        keyboard.layoutIfNeeded()

        func button(_ id: String) -> UIButton? {
            descendants(of: keyboard).compactMap { $0 as? UIButton }
                .first { $0.accessibilityIdentifier == "carWindow." + id }
        }
        func tap(_ id: String) throws {
            try XCTUnwrap(button(id), id).sendActions(for: .touchUpInside)
            keyboard.layoutIfNeeded()
        }
        try tap("key.a")
        try tap("keyboard.domain")
        try tap("keyboard.submit")
        XCTAssertEqual(submitted, "a.com")
        try tap("keyboard.clear")
        let typed = "tv8.com.tr/?q=ışık"
        for character in typed {
            let identifier = "key." + String(character)
            if button(identifier) == nil { try tap("keyboard.symbols") }
            try tap(identifier)
        }
        try tap("keyboard.submit")
        XCTAssertEqual(submitted, typed)
        try tap("keyboard.clear")
        try tap("keyboard.shift")
        try tap("key.İ")
        try tap("key.I")
        try tap("keyboard.submit")
        XCTAssertEqual(submitted, "İI")
        try tap("keyboard.clear")
        try tap("keyboard.shift")
        try tap("keyboard.symbols")
        try tap("keyboard.accents")
        try tap("key.ñ")
        try tap("key.é")
        try tap("keyboard.submit")
        XCTAssertEqual(submitted, "ñé")
        try tap("keyboard.clear")
        try tap("keyboard.symbols")
        keyboard.keyboardLanguage = "en"
        try tap("keyboard.shift")
        try tap("key.I")
        try tap("keyboard.submit")
        XCTAssertEqual(submitted, "I")
        XCTAssertNil(button("key.İ"))
    }
}
