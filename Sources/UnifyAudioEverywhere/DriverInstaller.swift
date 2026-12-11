import CryptoKit
import Foundation
import Security

/// Installs the Everywhere driver, which takes the administrator password, and restarts
/// Core Audio so that it loads. All sound stops for a moment.
@MainActor
enum DriverInstaller {
    enum Failure: LocalizedError {
        case noDriver
        case noKey
        case noSignature
        case script(String)

        var errorDescription: String? {
            switch self {
            case .noDriver: "This copy of UnifyAudio has no AirPlay Everywhere driver. Install UnifyAudio again."
            case .noKey: "The keychain didn\u{2019}t accept the key for AirPlay Everywhere. Unlock it and try again."
            case .noSignature: "UnifyAudio\u{2019}s signature can\u{2019}t be read. Install UnifyAudio again."
            case .script(let message): message
            }
        }
    }

    private static let installed = URL(filePath: "/Library/Audio/Plug-Ins/HAL/UnifyAudioEverywhere.driver")
    private static let bundled = Bundle.main.url(forResource: "UnifyAudioEverywhere", withExtension: "driver")

    static var isInstalled: Bool { version(of: installed) != nil }

    /// Whether the app comes with another driver than the one that is installed.
    static var isOutdated: Bool {
        guard let installed = version(of: installed), let bundled, let new = version(of: bundled) else { return false }
        return installed != new
    }

    /// Reads the file each time, as Bundle would remember the old version.
    private static func version(of driver: URL) -> String? {
        let info = try? Data(contentsOf: driver.appending(path: "Contents/Info.plist"))
        let plist = info.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        return (plist as? [String: Any])?["CFBundleVersion"] as? String
    }

    /// Returns false if the user cancelled.
    static func install() throws -> Bool {
        guard let bundled else { throw Failure.noDriver }
        let requirement = try ownRequirement()
        EverywherePlayer.log.notice("Installing the driver if \(requirement ?? "unsigned", privacy: .public)")
        guard
            let output = try run(
                installScript(driver: bundled.path, requirement: requirement),
                prompt: "UnifyAudio wants to add the AirPlay Everywhere sound output. Sound will stop for a moment.")
        else { return false }
        // From here on the driver only answers to the new key.
        guard let key = ReceiverKey.parse(output), ReceiverKey.save(key) else { throw Failure.noKey }
        return true
    }

    /// Returns false if the user cancelled.
    static func remove() throws -> Bool {
        let prompt = "UnifyAudio wants to remove the AirPlay Everywhere sound output. Sound will stop for a moment."
        guard try run(removeScript, prompt: prompt) != nil else { return false }
        ReceiverKey.delete()
        return true
    }

    /// Passes the script along as text. A script file inside the app could be changed by
    /// other programs before it runs as root.
    private static func run(_ script: String, prompt: String) throws -> String? {
        let source =
            "do shell script \(appleScriptQuoted(script)) with prompt \(appleScriptQuoted(prompt)) "
            + "with administrator privileges"
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return result?.stringValue ?? "" }
        if error[NSAppleScript.errorNumber] as? Int == -128 { return nil }  // userCanceledErr
        throw Failure.script(error[NSAppleScript.errorMessage] as? String ?? "The installation failed.")
    }

    // MARK: - Scripts

    /// For the same reason, the copy that root owns is checked before it goes in place:
    /// it must have the same signature as the running app. The key path has to match
    /// UAE_KEY_PATH.
    nonisolated static func installScript(driver: String, requirement: String?) -> String {
        let check = requirement.map {
            "/usr/bin/codesign --verify --strict -R=\(shellQuoted($0)) \"$stage/UnifyAudioEverywhere.driver\""
        }
        return """
            set -eu
            umask 022
            /bin/mkdir -p /Library/Audio/Plug-Ins/HAL "/Library/Application Support/UnifyAudio"
            stage=$(/usr/bin/mktemp -d /Library/Audio/Plug-Ins/UnifyAudio.XXXXXX)
            trap '/bin/rm -rf "${stage:?}"' EXIT
            /usr/bin/ditto \(shellQuoted(driver)) "$stage/UnifyAudioEverywhere.driver"
            /usr/sbin/chown -R root:wheel "$stage/UnifyAudioEverywhere.driver"
            /bin/chmod -R go-w "$stage/UnifyAudioEverywhere.driver"
            /usr/bin/xattr -cr "$stage/UnifyAudioEverywhere.driver"
            \(check ?? ":")
            secret=$(/usr/bin/openssl rand -hex 32)
            (umask 077; printf '%s' "$secret" > "$stage/everywhere.key")
            /usr/sbin/chown root:_coreaudiod "$stage/everywhere.key"
            /bin/chmod 0440 "$stage/everywhere.key"
            /bin/mv -f "$stage/everywhere.key" "/Library/Application Support/UnifyAudio/everywhere.key"
            /bin/rm -rf /Library/Audio/Plug-Ins/HAL/UnifyAudioEverywhere.driver
            /bin/mv "$stage/UnifyAudioEverywhere.driver" /Library/Audio/Plug-Ins/HAL/UnifyAudioEverywhere.driver
            /usr/bin/killall -TERM coreaudiod || :
            printf '%s' "$secret"
            """
    }

    nonisolated static let removeScript = """
        set -eu
        /bin/rm -rf /Library/Audio/Plug-Ins/HAL/UnifyAudioEverywhere.driver
        /bin/rm -f "/Library/Application Support/UnifyAudio/everywhere.key"
        /bin/rmdir "/Library/Application Support/UnifyAudio" 2>/dev/null || :
        /usr/bin/killall -TERM coreaudiod || :
        """

    nonisolated static func shellQuoted(_ text: String) -> String {
        "'" + text.replacing("'", with: #"'\''"#) + "'"
    }

    nonisolated static func appleScriptQuoted(_ text: String) -> String {
        "\"" + text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\""
    }

    /// The certificate that signed the running app, as a code requirement.
    private static func ownRequirement() throws -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode
        else { throw Failure.noSignature }
        return try requirement(signerOf: staticCode)
    }

    /// Nil for an ad hoc signature, which has no certificate. Only `release.sh --dry-run`
    /// and `swift build` make those. Anything else without one is an error, so that the
    /// check is never skipped by accident.
    nonisolated static func requirement(signerOf code: SecStaticCode) throws -> String? {
        var result: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &result)
            == errSecSuccess, let info = result as? [CFString: Any], let flags = info[kSecCodeInfoFlags] as? UInt32
        else { throw Failure.noSignature }
        if SecCodeSignatureFlags(rawValue: flags).contains(.adhoc) { return nil }
        guard let leaf = (info[kSecCodeInfoCertificates] as? [SecCertificate])?.first else { throw Failure.noSignature }
        let hash = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data)
        return "certificate leaf = H\"\(hash.map { String(format: "%02x", $0) }.joined())\""
    }
}
