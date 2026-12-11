import EverywhereProtocol
import Foundation
import Testing
@testable import UnifyAudioEverywhere

/// The scripts run as root, so this checks their text without ever running them.
struct DriverInstallerTests {
    private let path = #"/Applications/It's "my" $(touch /tmp/x) \app/UnifyAudioEverywhere.driver"#
    private let requirement = #"certificate leaf = H"0123""#

    /// Runs `/bin/sh` with these arguments and returns its output, or nil if it fails.
    private func shell(_ arguments: String...) throws -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = arguments
        process.standardOutput = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    @Test func scriptsHaveValidSyntax() throws {
        for script in [
            DriverInstaller.installScript(driver: path, requirement: requirement),
            DriverInstaller.installScript(driver: path, requirement: nil), DriverInstaller.removeScript,
        ] {
            #expect(try shell("-n", "-c", script) != nil)
        }
    }

    @Test func shellQuotingKeepsTextAsItIs() throws {
        for text in [path, requirement, "", "'", "a\nb"] {
            #expect(try shell("-c", "printf '%s' \(DriverInstaller.shellQuoted(text))") == text)
        }
    }

    @Test func appleScriptQuotingKeepsTextAsItIs() {
        for text in [path, requirement, DriverInstaller.removeScript] {
            var error: NSDictionary?
            let result = NSAppleScript(source: DriverInstaller.appleScriptQuoted(text))?.executeAndReturnError(&error)
            #expect(result?.stringValue == text)
        }
    }

    @Test func installScriptChecksTheCopyBeforeItGoesInPlace() throws {
        let script = DriverInstaller.installScript(driver: path, requirement: requirement)
        let check = try #require(script.range(of: "codesign --verify"))
        let place = try #require(script.range(of: "/bin/mv \"$stage/UnifyAudioEverywhere.driver\""))
        #expect(check.lowerBound < place.lowerBound)
        #expect(!DriverInstaller.installScript(driver: path, requirement: nil).contains("codesign"))
    }

    @Test func scriptsUseTheDriversKeyPath() {
        #expect(DriverInstaller.installScript(driver: path, requirement: nil).contains("\"\(UAE_KEY_PATH)\""))
        #expect(DriverInstaller.removeScript.contains("\"\(UAE_KEY_PATH)\""))
    }

    @Test func parsesKeys() {
        #expect(ReceiverKey.parse(String(repeating: "0f", count: 32)) == Data(repeating: 15, count: 32))
        #expect(ReceiverKey.parse(String(repeating: "0f", count: 31)) == nil)
        #expect(ReceiverKey.parse(String(repeating: "0g", count: 32)) == nil)
        #expect(ReceiverKey.parse(String(repeating: "+f", count: 32)) == nil)
    }
}
