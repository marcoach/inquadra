/// Pure state machine of the capture panel (no AppKit), so it can be unit-tested headlessly.
///
/// The panel starts on a FIXED single capture with [Annulla] [OK] [Scroll]: OK keeps the fixed shot,
/// Scroll switches to a scrolling capture and the Scroll button becomes STOP (OK disappears).
/// The dedicated "Cattura Scorrimento" command enters the scrolling phase straight away.
public struct ScrollPanelState: Equatable {
    public enum Phase: Equatable { case fixed, scrolling }
    public enum Outcome: Equatable { case cancel, ok, done }

    public private(set) var phase: Phase = .fixed
    /// First outcome wins; later calls to `finish` are ignored.
    public private(set) var outcome: Outcome?

    public init(scrolling: Bool = false) {
        if scrolling { phase = .scrolling }
    }

    public var isScrolling: Bool { phase == .scrolling }

    /// Switches to the scrolling phase (Scroll button, or the dedicated command). No-op if already scrolling.
    public mutating func startScrolling() {
        guard outcome == nil else { return }
        phase = .scrolling
    }

    /// The Scroll/STOP button: starts scrolling when fixed, ends with `.done` when scrolling.
    public mutating func scrollOrStop() {
        if isScrolling { finish(.done) } else { startScrolling() }
    }

    /// Enter/Return: OK while fixed, STOP once scrolling.
    public mutating func defaultAction() {
        finish(isScrolling ? .done : .ok)
    }

    public mutating func finish(_ o: Outcome) {
        if outcome == nil { outcome = o }
    }

    // MARK: Texts (Italian UI)

    public var message: String {
        isScrolling ? "Scorri la pagina, poi premi STOP per unire tutto."
                    : "Cattura pronta. OK per salvarla, oppure Scroll per catturarne di più scorrendo."
    }

    public var scrollButtonTitle: String { isScrolling ? "STOP" : "Scroll" }

    public var showsOK: Bool { !isScrolling }

    public func status(frames: Int) -> String {
        guard isScrolling else { return "Cattura pronta" }
        return frames <= 1 ? "Scorrimento…" : "Scorrimento · \(frames) fotogrammi"
    }
}
