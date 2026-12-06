import AppKit
import Foundation

struct ChromeTab: Identifiable, Hashable {
    let id: String
    let chromeTabId: String
    let windowIndex: Int
    let tabIndex: Int
    let title: String
    let url: String
    let domain: String
}

enum ChromeTabsError: LocalizedError {
    case chromeNotRunning
    case appleScriptFailed(String)

    var errorDescription: String? {
        switch self {
        case .chromeNotRunning:
            return "Google Chrome is not running."
        case .appleScriptFailed(let message):
            return message
        }
    }
}

enum ChromeTabs {
    private static let fieldSeparator = "\u{001f}"

    static func isChromeRunning() -> Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.google.Chrome"
        }
    }

    static func fetchTabs() throws -> [ChromeTab] {
        guard isChromeRunning() else {
            throw ChromeTabsError.chromeNotRunning
        }

        let sep = fieldSeparator
        let script = """
        tell application "Google Chrome"
            set output to ""
            set windowIndex to 1
            repeat with w in windows
                set tabIndex to 1
                repeat with t in tabs of w
                    set tabId to id of t
                    set tabTitle to title of t
                    set tabURL to URL of t
                    set output to output & windowIndex & "\(sep)" & tabIndex & "\(sep)" & tabId & "\(sep)" & tabTitle & "\(sep)" & tabURL & linefeed
                    set tabIndex to tabIndex + 1
                end repeat
                set windowIndex to windowIndex + 1
            end repeat
            return output
        end tell
        """

        let raw = try runAppleScript(script)
        return parseTabs(raw)
    }

    static func activateTab(_ tab: ChromeTab) throws {
        guard isChromeRunning() else {
            throw ChromeTabsError.chromeNotRunning
        }

        let script = """
        tell application "Google Chrome"
            activate
            if (count of windows) >= \(tab.windowIndex) then
                set index of window \(tab.windowIndex) to 1
                tell window 1
                    if (count of tabs) >= \(tab.tabIndex) then
                        set active tab index to \(tab.tabIndex)
                    end if
                end tell
            end if
        end tell
        """
        _ = try runAppleScript(script)
    }

    static func closeTab(_ tab: ChromeTab) throws {
        try closeTabs([tab])
    }

    /// Bookmarks the tab under Bookmarks Bar → "TabCloser save for later", then closes it.
    static func bookmarkAndCloseTab(_ tab: ChromeTab) throws {
        guard isChromeRunning() else {
            throw ChromeTabsError.chromeNotRunning
        }

        let folderName = "TabCloser save for later"
        let title = escapeAppleScriptString(tab.title)
        let url = escapeAppleScriptString(tab.url)
        let chromeTabId = escapeAppleScriptString(tab.chromeTabId)

        let script = """
        tell application "Google Chrome"
            set folderName to "\(folderName)"
            set bar to bookmarks bar
            set targetFolder to missing value
            repeat with f in bookmark folders of bar
                if title of f is folderName then
                    set targetFolder to f
                    exit repeat
                end if
            end repeat
            if targetFolder is missing value then
                tell bar
                    set targetFolder to make new bookmark folder with properties {title:folderName}
                end tell
            end if
            tell targetFolder
                make new bookmark item with properties {title:"\(title)", URL:"\(url)"}
            end tell
            repeat with w in windows
                repeat with t in tabs of w
                    if id of t is "\(chromeTabId)" then
                        close t
                        return
                    end if
                end repeat
            end repeat
        end tell
        """
        _ = try runAppleScript(script)
    }

    /// Closes tabs by Chrome tab id so shifting indices cannot invalidate the targets.
    static func closeTabs(_ tabs: [ChromeTab]) throws {
        guard isChromeRunning() else {
            throw ChromeTabsError.chromeNotRunning
        }
        guard !tabs.isEmpty else { return }

        let uniqueIds = Array(Set(tabs.map(\.chromeTabId))).filter { !$0.isEmpty }
        guard !uniqueIds.isEmpty else { return }

        let idList = uniqueIds
            .map { "\"\(escapeAppleScriptString($0))\"" }
            .joined(separator: ", ")

        let script = """
        tell application "Google Chrome"
            set targetIds to { \(idList) }
            repeat with w in windows
                set tabsToClose to {}
                repeat with t in tabs of w
                    set tabId to id of t as text
                    if targetIds contains tabId then
                        set end of tabsToClose to t
                    end if
                end repeat
                repeat with t in tabsToClose
                    try
                        close t
                    end try
                end repeat
            end repeat
        end tell
        """
        _ = try runAppleScript(script)
    }

    private static func escapeAppleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func parseTabs(_ raw: String) -> [ChromeTab] {
        let lines = raw.split(whereSeparator: \.isNewline)
        var tabs: [ChromeTab] = []

        for line in lines {
            let parts = line.split(separator: Character(fieldSeparator), maxSplits: 4, omittingEmptySubsequences: false)
            guard parts.count == 5,
                  let windowIndex = Int(parts[0]),
                  let tabIndex = Int(parts[1]) else {
                continue
            }

            let chromeTabId = String(parts[2])
            let title = String(parts[3])
            let url = String(parts[4])
            let domain = domain(from: url)
            let id = chromeTabId.isEmpty ? "\(windowIndex)-\(tabIndex)-\(url)-\(title)" : chromeTabId
            tabs.append(
                ChromeTab(
                    id: id,
                    chromeTabId: chromeTabId,
                    windowIndex: windowIndex,
                    tabIndex: tabIndex,
                    title: title.isEmpty ? url : title,
                    url: url,
                    domain: domain
                )
            )
        }

        return tabs
    }

    static func groupedByDomain(_ tabs: [ChromeTab]) -> [(domain: String, tabs: [ChromeTab])] {
        let grouped = Dictionary(grouping: tabs, by: \.domain)
        return grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { domain in
                let sortedTabs = (grouped[domain] ?? []).sorted {
                    $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
                return (domain: domain, tabs: sortedTabs)
            }
    }

    private static func domain(from urlString: String) -> String {
        guard let url = URL(string: urlString), let host = url.host, !host.isEmpty else {
            return "(no domain)"
        }
        return host.lowercased()
    }

    private static func runAppleScript(_ source: String) throws -> String {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            throw ChromeTabsError.appleScriptFailed("Could not create AppleScript.")
        }

        let result = script.executeAndReturnError(&error)
        if let error {
            let message = error[NSAppleScript.errorMessage] as? String ?? "AppleScript failed."
            throw ChromeTabsError.appleScriptFailed(message)
        }

        return result.stringValue ?? ""
    }
}
