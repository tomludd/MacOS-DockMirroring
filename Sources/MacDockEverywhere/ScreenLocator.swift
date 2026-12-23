import AppKit

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// Finner ut hvilken skjerm den ekte Docken står på, og hvilke skjermer som viser en fullskjermsapp.
enum ScreenLocator {
    private static var cachedDock: NSRunningApplication?
    private static let lock = NSLock()

    static var dockPID: pid_t? {
        lock.lock()
        defer { lock.unlock() }
        if let dock = cachedDock, !dock.isTerminated { return dock.processIdentifier }
        cachedDock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        return cachedDock?.processIdentifier
    }

    private static var dockWindowID: CGWindowID?

    /// Dock-vinduet ligger på nivå `kCGDockWindowLevel` og dekker skjermen Docken står på.
    static func dockDisplayID() -> CGDirectDisplayID? {
        // Rask vei: slå opp bare det kjente Dock-vinduet.
        if let id = dockWindowID, let window = describe(id), let display = dockDisplay(of: window) { return display }
        dockWindowID = nil
        for options: CGWindowListOption in [.optionOnScreenOnly, .optionAll] {
            guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { continue }
            for window in list {
                if let display = dockDisplay(of: window) {
                    dockWindowID = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value
                    return display
                }
            }
        }
        return nil
    }

    private static func describe(_ id: CGWindowID) -> [String: Any]? {
        let values = UnsafeMutablePointer<UnsafeRawPointer?>.allocate(capacity: 1)
        defer { values.deallocate() }
        values[0] = UnsafeRawPointer(bitPattern: UInt(id))
        guard let array = CFArrayCreate(nil, values, 1, nil),
              let list = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] else { return nil }
        return list.first
    }

    private static func dockDisplay(of window: [String: Any]) -> CGDirectDisplayID? {
        guard let dockPID,
              (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == dockPID,
              (window[kCGWindowLayer as String] as? NSNumber)?.intValue == Int(CGWindowLevelForKey(.dockWindow)),
              let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
        var display: CGDirectDisplayID = 0
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(CGPoint(x: bounds.midX, y: bounds.midY), 1, &display, &count)
        return count > 0 ? display : nil
    }

    /// Skjermer som viser en fullskjermsapp (også delt visning), slik den ekte Docken ser det.
    static func fullscreenDisplayIDs() -> Set<CGDirectDisplayID> {
        let spaces = ManagedSpaces.currentSpaceTypes()
        var result = Set<CGDirectDisplayID>()
        var unknown: [NSScreen] = []
        for screen in NSScreen.screens {
            if let uuid = screen.displayUUID, let type = spaces?[uuid] {
                if type == ManagedSpaces.fullscreenType { result.insert(screen.displayID) }
            } else {
                // Felles skrivebord for alle skjermer («Skjermer har separate Spaces» er av), eller
                // WindowServer svarte ikke: da ser vi etter et vindu som dekker hele skjermen.
                unknown.append(screen)
            }
        }
        if !unknown.isEmpty { result.formUnion(displaysCoveredByWindow(unknown)) }
        return result
    }

    /// Skjermer der et vindu på vanlig nivå dekker hele skjermen. Bommer på skjermer med kamerahakk
    /// (fullskjermsappen står under hakket, akkurat som et vanlig vindu som fyller skjermen).
    private static func displaysCoveredByWindow(_ screens: [NSScreen]) -> Set<CGDirectDisplayID> {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let displays = screens.map { ($0.displayID, CGDisplayBounds($0.displayID)) }
        var result = Set<CGDirectDisplayID>()
        for window in list {
            guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value != ownPID,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            for (id, displayBounds) in displays where bounds.equalTo(displayBounds) {
                result.insert(id)
            }
        }
        return result
    }
}

extension NSScreen {
    /// Skjermens UUID slik WindowServer navngir den i listen over skrivebord.
    var displayUUID: String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}

/// Hvilket skrivebord (Space) hver skjerm viser nå, fra WindowServer. En fullskjermsapp får sitt eget
/// skrivebord, så dette er riktig med en gang skrivebordet byttes, uavhengig av vindusrammer og animasjoner.
/// Privat API: slås opp ved kjøring, så appen faller tilbake på vindusrammer hvis det forsvinner.
private enum ManagedSpaces {
    /// Skrivebordstypen for en fullskjermsapp (0 er et vanlig skrivebord).
    static let fullscreenType = 4

    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyManagedDisplaySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let functions: (MainConnection, CopyManagedDisplaySpaces)? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let connection = dlsym(handle, "CGSMainConnectionID"),
              let copySpaces = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(copySpaces, to: CopyManagedDisplaySpaces.self))
    }()

    /// Skjerm-UUID → typen til skrivebordet skjermen viser. `nil` hvis WindowServer ikke svarer.
    static func currentSpaceTypes() -> [String: Int]? {
        guard let (connection, copySpaces) = functions,
              let displays = copySpaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        var result: [String: Int] = [:]
        for display in displays {
            guard let uuid = display["Display Identifier"] as? String,
                  let current = display["Current Space"] as? [String: Any],
                  let type = (current["type"] as? NSNumber)?.intValue else { continue }
            result[uuid] = type
        }
        return result
    }
}
