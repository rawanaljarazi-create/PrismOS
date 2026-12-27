import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// StikJIT / StikDebug CS_DEBUGGED status and activation manager for PrismOS iOS.
@MainActor
@Observable
public final class StikJITManager {
    public enum Status: Equatable, Sendable {
        case enabled
        case waitingForStikJIT
        case missingEntitlement
        case unsupportedPlatform
    }

    public private(set) var status: Status = .waitingForStikJIT
    public private(set) var rawFlags: UInt32 = 0
    public private(set) var hasGetTaskAllow: Bool = false
    public private(set) var wxWriteProtectSupported: Bool = false
    public private(set) var lastActivationMessage: String?

    public var isJITEnabled: Bool { status == .enabled }
    public var formattedFlagsHex: String { String(format: "0x%08X", rawFlags) }

    public init() {
        refresh()
    }

    @discardableResult
    public func refresh() -> Status {
        let info = prism_jit_query_status()
        rawFlags = info.raw_flags
        hasGetTaskAllow = info.has_get_task_allow
        wxWriteProtectSupported = info.wx_write_protect_supported

        if !info.supported {
            status = .unsupportedPlatform
        } else if info.is_debugged {
            status = .enabled
            lastActivationMessage = nil
        } else if !info.has_get_task_allow && info.raw_flags != 0 {
            status = .missingEntitlement
        } else {
            status = .waitingForStikJIT
        }
        return status
    }

    public func launchURL(
        scheme: String,
        bundleID: String = Bundle.main.bundleIdentifier ?? "org.prismos.companion",
        includePID: Bool = true
    ) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "enable-jit"
        var items = [URLQueryItem(name: "bundle-id", value: bundleID)]
        if includePID {
            items.append(URLQueryItem(name: "pid", value: String(getpid())))
        }
        c.queryItems = items
        return c.url
    }

    public func requestActivation() async -> Bool {
        #if canImport(UIKit)
        let bundleID = Bundle.main.bundleIdentifier ?? "org.prismos.companion"
        let pid = getpid()
        let candidates: [(String, URL)] = [
            ("StikJIT", launchURL(scheme: "stikjit", bundleID: bundleID, includePID: true)),
            ("StikDebug", launchURL(scheme: "stikdebug", bundleID: bundleID, includePID: true)),
            ("StikJIT", launchURL(scheme: "stikjit", bundleID: bundleID, includePID: false)),
            ("StikDebug", launchURL(scheme: "stikdebug", bundleID: bundleID, includePID: false)),
            ("StikJIT", URL(string: "stikjit://")),
            ("StikDebug", URL(string: "stikdebug://"))
        ].compactMap { name, url in url.map { (name, $0) } }

        var openedApp: String?
        for (name, url) in candidates {
            if await UIApplication.shared.open(url) {
                openedApp = name
                break
            }
        }

        if let openedApp {
            lastActivationMessage = "Opened \(openedApp) — waiting for CS_DEBUGGED (PID \(pid))..."
            let ok = await pollUntilEnabled(timeoutSeconds: 15)
            if !ok {
                lastActivationMessage = "\(openedApp) opened, but CS_DEBUGGED is still 0. Attach to PrismOS in \(openedApp)."
            }
            return ok
        } else {
            UIPasteboard.general.string = bundleID
            lastActivationMessage = "No StikJIT/StikDebug URL handler responded. Attach manually to \(bundleID) (copied, PID \(pid))."
            return false
        }
        #else
        lastActivationMessage = "StikJIT activation is only available on iOS."
        return false
        #endif
    }

    public func pollUntilEnabled(timeoutSeconds: TimeInterval = 15) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if refresh() == .enabled { return true }
            try? await Task.sleep(for: .milliseconds(350))
        }
        return refresh() == .enabled
    }
}
