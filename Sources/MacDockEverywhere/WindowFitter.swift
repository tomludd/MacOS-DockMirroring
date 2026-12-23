import AppKit
import ApplicationServices

/// Bare den ekte Docken kan reservere plass på skjermen (`NSScreen.visibleFrame`), så på skjermer med en kopi
/// fyller vinduer hele høyden. Når et vindu der endrer størrelse inn i kopien (dra i kanten, dobbeltklikk på
/// kanten, zoom, fyll, fliser, nytt vindu), kortes det av så det stopper ved kanten av kopien, slik det gjør
/// ved den ekte Docken. Å flytte et vindu endrer ingenting: det kan dras inn under den ekte Docken også.
///
/// Bruker Tilgjengelighet. Lytter bare på hendelser (ingen spørring), og bare mens en kopi er synlig.
final class WindowFitter {
    /// Området en kopi holder av, i globale koordinater med origo øverst til venstre (som Tilgjengelighet).
    struct Area: Equatable {
        let display: CGRect
        let reserved: CGRect
        let edge: DockOrientation
    }

    /// Vinduer som ville blitt lavere (eller smalere) enn dette, lar vi være.
    private static let minimumLength: CGFloat = 100

    private var areas: [Area] = []
    private var observers: [pid_t: AXObserver] = [:]
    private var pending: [AXUIElement] = []
    private var settleTimer: Timer?
    private var lastTrustCheck: CFTimeInterval = -.infinity
    private let queue = DispatchQueue(label: "dockeverywhere.windows", qos: .userInitiated)

    private var isObserving: Bool { !observers.isEmpty }

    /// Kalles ofte (hver gang kopiene oppdateres); gjør ingenting når ingenting er endret.
    func update(areas newAreas: [Area]) {
        if newAreas != areas { areas = newAreas }
        if areas.isEmpty {
            if isObserving { stop() }
            return
        }
        guard !isObserving else { return }
        // Tilgjengelighet kan bli gitt mens appen kjører; sjekk av og til i stedet for hver gang.
        let now = CACurrentMediaTime()
        guard now - lastTrustCheck > 5 else { return }
        lastTrustCheck = now
        guard AX.isTrusted else { return }
        for app in NSWorkspace.shared.runningApplications { observe(app) }
    }

    func stop() {
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observers.removeAll()
        pending.removeAll()
        settleTimer?.invalidate()
        settleTimer = nil
        lastTrustCheck = -.infinity
    }

    func appLaunched(_ app: NSRunningApplication) {
        guard isObserving else { return }
        observe(app)
    }

    func appTerminated(_ pid: pid_t) {
        guard let observer = observers.removeValue(forKey: pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    // MARK: - Lytting

    private func observe(_ app: NSRunningApplication, attempt: Int = 0) {
        let pid = app.processIdentifier
        guard app.activationPolicy == .regular, !app.isTerminated, observers[pid] == nil,
              pid != ProcessInfo.processInfo.processIdentifier, pid != ScreenLocator.dockPID else { return }
        var created: AXObserver?
        guard AXObserverCreate(pid, windowCallback, &created) == .success, let observer = created else { return }
        let element = AXUIElementCreateApplication(pid)
        // En app som henger skal ikke kunne fryse Docken.
        AXUIElementSetMessagingTimeout(element, 0.5)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var added = false
        for name in [kAXWindowResizedNotification, kAXWindowCreatedNotification] {
            if AXObserverAddNotification(observer, element, name as CFString, refcon) == .success { added = true }
        }
        guard added else {
            // En app som akkurat har startet, svarer ikke alltid med en gang.
            if attempt < 3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, self.isObserving else { return }
                    self.observe(app, attempt: attempt + 1)
                }
            }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    fileprivate func windowChanged(_ window: AXUIElement) {
        guard !areas.isEmpty else { return }
        if !pending.contains(where: { CFEqual($0, window) }) { pending.append(window) }
        scheduleSettle()
    }

    /// Venter til vinduet har sluttet å endre seg (animasjoner) og museknappen er sluppet,
    /// så vi ikke slåss med brukeren midt i en dra-endring av størrelsen.
    private func scheduleSettle() {
        settleTimer?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in self?.settle() }
        RunLoop.main.add(timer, forMode: .common)
        settleTimer = timer
    }

    private func settle() {
        settleTimer = nil
        if NSEvent.pressedMouseButtons & 1 != 0 {
            scheduleSettle()
            return
        }
        let windows = pending
        pending.removeAll()
        let areas = self.areas
        queue.async {
            for window in windows { Self.fit(window, areas: areas) }
        }
    }

    // MARK: - Tilpasning

    private static func fit(_ window: AXUIElement, areas: [Area]) {
        AXUIElementSetMessagingTimeout(window, 0.5)
        guard AX.subrole(window) == kAXStandardWindowSubrole as String,
              AX.bool(window, "AXFullScreen") != true,
              let frame = frame(of: window) else { return }
        let center = CGPoint(x: frame.midX, y: frame.midY)
        guard let area = areas.first(where: { $0.display.contains(center) }) else { return }
        let r = area.reserved
        var target = frame
        switch area.edge {
        case .bottom:
            guard frame.maxY > r.minY + 0.5, r.minY - frame.minY >= minimumLength else { return }
            target.size.height = r.minY - frame.minY
        case .left:
            guard frame.minX < r.maxX - 0.5, frame.maxX - r.maxX >= minimumLength else { return }
            target.origin.x = r.maxX
            target.size.width = frame.maxX - r.maxX
        case .right:
            guard frame.maxX > r.minX + 0.5, r.minX - frame.minX >= minimumLength else { return }
            target.size.width = r.minX - frame.minX
        }
        if target.origin != frame.origin { set(window, kAXPositionAttribute, point: target.origin) }
        set(window, kAXSizeAttribute, size: target.size)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        guard let position = AX.value(window, kAXPositionAttribute), let size = AX.value(window, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    private static func set(_ window: AXUIElement, _ attribute: String, point: CGPoint) {
        var value = point
        guard let axValue = AXValueCreate(.cgPoint, &value) else { return }
        AXUIElementSetAttributeValue(window, attribute as CFString, axValue)
    }

    private static func set(_ window: AXUIElement, _ attribute: String, size: CGSize) {
        var value = size
        guard let axValue = AXValueCreate(.cgSize, &value) else { return }
        AXUIElementSetAttributeValue(window, attribute as CFString, axValue)
    }
}

/// Kalles på hovedtråden (kilden ligger i hovedløkka) når et vindu endrer størrelse eller opprettes.
private let windowCallback: AXObserverCallback = { _, element, _, refcon in
    guard let refcon else { return }
    Unmanaged<WindowFitter>.fromOpaque(refcon).takeUnretainedValue().windowChanged(element)
}
