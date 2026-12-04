import Foundation
import XCTest
@testable import OpenUsage

/// Compiles the app's string catalog the way the build scripts do, then reads it in Simplified Chinese. The tests
/// otherwise run without the catalog, so this is where a translation the code relies on is read for real.
final class LocalizationCatalogTests: XCTestCase {
    private static let chinese = Locale(identifier: "zh-Hans")

    func testTheCatalogCompilesAndReadsInSimplifiedChinese() throws {
        let bundle = try compiledCatalog()
        func read(_ value: String.LocalizationValue, locale: Locale = Self.chinese) -> String {
            String(localized: LocalizedStringResource(value, locale: locale, bundle: .atURL(bundle)))
        }
        let claude = ProviderKind.claude.displayName

        XCTAssertEqual(read("\(claude) Account"), "Claude 账户", "a default account name is stored in English and shown translated")
        XCTAssertEqual(read("Last \(30) Days"), "最近 30 天", "a window's title translates for any length")
        XCTAssertEqual(read("Spark"), "Spark", "brand names stay as they are")
        XCTAssertEqual(read("Copy Code"), "复制验证码")
    }

    func testTheLogReadsEnglishWhateverTheLanguage() throws {
        let message = LocalizedStringResource(
            "\(ProviderKind.claude.displayName) sign-in expired. Sign in again to keep reading usage.",
            locale: Self.chinese, bundle: .atURL(try compiledCatalog())
        )
        XCTAssertNotEqual(String(localized: message), message.english, "the user reads Chinese")
        XCTAssertEqual(message.english, "Claude sign-in expired. Sign in again to keep reading usage.")
    }

    private func compiledCatalog() throws -> URL {
        let catalog = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/OpenUsage/Localizable.xcstrings")
        let bundle = FileManager.default.temporaryDirectory.appending(path: "OpenUsageStrings-\(UUID().uuidString).bundle")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: bundle) }
        // As script/build_and_run.sh and script/release.sh declare them: English is the development language.
        let info: [String: Any] = ["CFBundleDevelopmentRegion": "en", "CFBundleLocalizations": ["en", "zh-Hans"]]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundle.appending(path: "Info.plist"))
        let compile = Process()
        compile.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compile.arguments = ["xcstringstool", "compile", catalog.path, "--output-directory", bundle.path]
        compile.standardOutput = FileHandle.nullDevice
        try compile.run()
        compile.waitUntilExit()
        XCTAssertEqual(compile.terminationStatus, 0, "xcstringstool compile failed")
        return bundle
    }
}
