import Foundation
import ClaudeMonitorCore
import ClaudeMonitorShared

/// Was das Tray-Item gerade zeigt — Beschriftung, Symbol, Menü.
public struct TrayView: Equatable, Sendable {

    /// Der Text neben dem Symbol im Panel (`XAyatanaLabel`), mit einem
    /// farbigen Stufen-Marker je Account.
    /// Darf leer sein — ein leerer Text ja, ein verschwundenes Item nie
    /// (Fachentscheid 5.2).
    public let labelText: String
    /// Derselbe Panel-Text **ohne** Stufen-Marker — für den Vorlesetext, damit
    /// ein Screenreader nicht „green circle …" liest (CM-25).
    public let spokenLabelText: String
    /// Das eine Symbol des Items.
    public let icon: TrayIconStatus
    /// Die Einträge des Menüs, flach, in Anzeigereihenfolge.
    public let menu: [TrayMenuItem]
    /// `Status` des Items: `Active`, außer die Popover-Extension lebt (CM-41),
    /// dann `Passive`.
    public let itemStatus: String
    /// Der Popover-Zustand (CM-41), aus denselben Typen wie ``menu``.
    public let popover: TrayPopoverState

    public init(
        labelText: String,
        spokenLabelText: String,
        icon: TrayIconStatus,
        menu: [TrayMenuItem],
        itemStatus: String,
        popover: TrayPopoverState
    ) {
        self.labelText = labelText
        self.spokenLabelText = spokenLabelText
        self.icon = icon
        self.menu = menu
        self.itemStatus = itemStatus
        self.popover = popover
    }
}

/// Der **eine** Übersetzungspunkt von ``MonitorViewState`` auf die
/// Tray-Oberfläche.
///
/// Alles, was auf macOS die Views entscheiden, entscheiden dort bereits die
/// framework-freien Typen aus `Shared/` — ``MenuBarDisplay``,
/// ``PopoverContent``, ``AccountWindowsDisplay``, ``AccountCardDisplay``,
/// ``AccountStatusLine``, ``AccountBindingDisplay``, ``WindowKindNaming``,
/// ``PercentFormatting``, ``ResetDisplay``, ``ResetCountdownFormat``,
/// ``DataAgeDisplay``, ``ActiveAccountDisplay``, ``IssuePresentation``. Diese
/// Datei **benutzt** sie und entscheidet nichts davon neu. Jede Regel, die hier
/// noch einmal stünde, liefe früher oder später gegen ihre macOS-Fassung.
///
/// `Shared/` bekommt in dieser Karte null Diff; alle genannten Typen waren
/// bereits `public`.
public enum TrayPresentation {

    /// Der Modus der Leiste ist auf Linux **fest** ``MenuBarMode/overview``.
    ///
    /// Der Umschalter (`MonitorPopoverView.swift:146-149`) bleibt im Menü
    /// abgetrennt (§3.1): Er bräuchte eine Persistenz, und der Tray-Prozess hat
    /// zugesagt, nie zu schreiben. Das Popover (CM-41) bekommt beide
    /// Segmentsätze (``TrayPopoverState/panel``) und schaltet selbst um; der
    /// Tray speichert nichts, und das Leistenlabel bleibt `overview`.
    public static let mode = MenuBarMode.overview

    /// Zwischen zwei Account-Segmenten im Panel-Text.
    static let segmentSeparator = "  "

    /// Einrückung der Auskunftszeilen unter einem Account.
    static let indent = "   "

    /// Bildet die gesamte Oberfläche aus dem Zustand.
    ///
    /// `autostart == nil` heißt „kein Autostart-Block" — nur für Aufrufer
    /// ohne Autostart-Quelle (Tests). Der Tray-Prozess übergibt immer einen
    /// Wert (`TrayProcess.makeView`).
    ///
    /// `popoverExtensionPresent` (CM-41): Die Popover-Extension besitzt ihren
    /// Bus-Namen; das Item meldet dann `Passive`. Der Default `false` lässt
    /// jeden Aufrufer ohne Extension auf `Active`.
    public static func make(
        for state: MonitorViewState,
        now: Date = Date(),
        autostart: TrayAutostartDisplay? = nil,
        autoUpdate: TrayAutoUpdateDisplay? = nil,
        updateCheck: TrayUpdateCheck? = nil,
        popoverExtensionPresent: Bool = false
    ) -> TrayView {
        let display = MenuBarDisplay.make(for: state, mode: mode, now: now)
        return TrayView(
            labelText: labelText(for: display),
            spokenLabelText: labelText(for: display, withMarkers: false),
            icon: TrayIconAggregation.icon(for: display),
            menu: menu(for: state, now: now, autostart: autostart, autoUpdate: autoUpdate, updateCheck: updateCheck),
            itemStatus: popoverExtensionPresent ? "Passive" : "Active",
            popover: TrayPopoverState.make(
                for: state, now: now, autostart: autostart, autoUpdate: autoUpdate, updateCheck: updateCheck
            )
        )
    }

    // MARK: - Panel-Text

    /// Der Text im Panel: `▸🔴74/28 2h04  🟢97/11  ⚪–/–`.
    ///
    /// Reihenfolge je Segment: **Marker · Stufen-Marker · Zahlen · Restzeit**
    /// (Auflage 1). Die Restzeit trägt höchstens ein Segment — das mit der
    /// Reset-Rolle —, und sie ist der Grund, warum man überhaupt hinsieht:
    /// „auf diesen hier wartest du".
    ///
    /// Der Stufen-Marker ist das Gegenstück zum Ampelpunkt der macOS-Leiste
    /// (`MenuBarImageRenderer`): ein farbiges Emoji je Account. Gemessen am
    /// echten GNOME-Panel (Phase-3-Bericht CM-25): `NotoColorEmoji` zeichnet
    /// 🟢 🟠 🔴 ⚪ farbig im SNI-Label. Das Symbol trägt dazu die Gesamtaussage
    /// (siehe ``TrayIconAggregation``).
    ///
    /// Keine Account-Namen — Parität zu `MenuBarLabelView.swift:5-7`; die
    /// Namen stehen im Menü (Fachentscheid 5.3).
    static func labelText(for display: MenuBarDisplay, withMarkers: Bool = true) -> String {
        display.segments.map { segment in
            var parts: [String] = []
            if let marker = segment.markerText { parts.append(marker) }
            if withMarkers { parts.append(statusMarker(for: segment.status)) }
            parts.append(segment.numbersText)
            if let reset = segment.resetText { parts.append(" " + reset) }
            return parts.joined()
        }
        .joined(separator: segmentSeparator)
    }

    /// Der farbige Marker einer Stufe. Gelb wird orange gezeigt — wie im
    /// Symbol (`TrayIconPixmap.color`) und auf macOS (`StatusAppearance.swift:22`);
    /// `nil` (keine Aussage) ist neutral.
    static func statusMarker(for status: StatusLevel?) -> String {
        switch status {
        case .green: return "\u{1F7E2}"
        case .yellow: return "\u{1F7E0}"
        case .red: return "\u{1F534}"
        case nil: return "\u{26AA}"
        }
    }

    // MARK: - Menü

    /// Der vollständige Menüaufbau.
    ///
    /// **Inventar gegen das macOS-Detailfenster** (Auflage 8) — je Posten
    /// „drin/draußen + Grund":
    ///
    /// | Posten (`MonitorPopoverView.swift`) | Hier | Grund |
    /// |---|---|---|
    /// | Kopfzeile „ClaudeMonitor" (`:59`) | drin | Menükopf |
    /// | Versionszeile (`:65,307-312`) | drin | einzige Auskunft, welche Fassung läuft |
    /// | „Jetzt aktualisieren" (`:69-77`) | drin | sonst wartet man bis zu 30 s |
    /// | Hinweisbalken (`IssueBannerView`) Titel + Erklärung | drin | erklärt, warum keine Zahlen da sind |
    /// | Hinweisbalken Diagnose-Detail (`IssueBannerView.swift:63-72`) | **draußen** | enthält Pfade und fremden Decoder-Text; ein Menüeintrag ist weder markierbar noch mehrzeilig, und der Wert gehört in die Diagnose, nicht in die Oberfläche. Er geht redigiert nach stderr. |
    /// | Account-Kärtchen (`AccountCardView`) | drin | Kern der Parität |
    /// | Statuszeile (`AccountCardView.swift:104-141`) | drin | Auflage 7 |
    /// | Fensterzeilen (`LimitWindowRowView`) | drin | ohne sie keine Zahlen |
    /// | Fortschrittsbalken (`LimitWindowRowView.swift:37-39`) | **draußen** | ein dbusmenu-Eintrag ist eine Textzeile; die Zahl steht daneben |
    /// | Kärtchen-Fußzeile „Updated … ago" (`AccountCardView.swift:36-41`) | drin | bedingt, wie dort |
    /// | „Loading…"/„No accounts"/„All accounts are disabled" (`:96-106`) | drin | sonst wäre ein leeres Menü mehrdeutig |
    /// | Globale Fußzeile „Checked … ago" (`:287-291`) | drin | Einordnung des Datenalters |
    /// | „Beenden" (`:295-300`) | drin | **Pflicht** — ein residenter Prozess ohne Programmmenü wäre sonst nicht beendbar |
    /// | Umschalter Aktiv/Überblick (`:146-149`) | **draußen** (Menü) | abgetrennte Randmenge §3.1, bräuchte Persistenz; das Popover bekommt beide Segmentsätze (CM-41) und schaltet selbst. Popover = Extension, eingebettet, `--install-gnome-extension` (CM-43) |
    /// | „Beim Anmelden starten" (`:173-203`) | drin — `CM-30` | ankreuzbar, spiegelt `systemctl --user is-enabled`; bei Maske oder nicht messbarem Zustand gesperrt mit einer Hinweiszeile (``TrayAutostartDisplay``) |
    /// | Update-Block (`:211-281`) | drin — `CM-37` | „Automatic updates" ankreuzbar, spiegelt `is-enabled` des Timers (``TrayAutoUpdateDisplay``); „Check for updates now" startet `--update` als Kindprozess, das Ergebnis steht als eine Zeile darunter (``TrayUpdateCheck``). Sparkle selbst bleibt macOS-only |
    static func menu(
        for state: MonitorViewState,
        now: Date,
        autostart: TrayAutostartDisplay? = nil,
        autoUpdate: TrayAutoUpdateDisplay? = nil,
        updateCheck: TrayUpdateCheck? = nil
    ) -> [TrayMenuItem] {
        var items: [TrayMenuItem] = [
            .information(key: "header", label: TrayTexts.header),
            .separator(key: "header.separator")
        ]

        if let issue = state.issue {
            items.append(.information(key: "issue.title", label: TrayTexts.issueTitle(for: issue)))
            items.append(.information(
                key: "issue.explanation",
                label: TrayTexts.issueExplanation(for: issue)
            ))
            items.append(.separator(key: "issue.separator"))
        }

        switch PopoverContent.make(for: state, now: now) {
        case .issueOnly:
            // Der Hinweis darüber erklärt die Lage bereits — eine zweite Zeile
            // wäre nur Lärm (dieselbe Entscheidung wie `:93-95`).
            break
        case .loading:
            items.append(.information(key: "content.loading", label: TrayTexts.loading))
        case .empty:
            items.append(.information(key: "content.empty", label: TrayTexts.noAccounts))
        case .allDisabled:
            items.append(.information(key: "content.empty", label: TrayTexts.allAccountsDisabled))
        case .noUsageData:
            items.append(.information(key: "content.empty", label: TrayTexts.noUsageData))
        case .accounts(let accounts):
            // Reihenfolge: nach Account-Nummer, nicht nach Ranking — das Menü
            // ist die Nachschlage-, nicht die Empfehlungsansicht
            // (Fachentscheid 5.4, `PopoverContent.swift:39-51`).
            for (index, account) in accounts.enumerated() {
                if index > 0 { items.append(.separator(key: "account.\(account.id).separator")) }
                items += card(for: account, now: now)
            }
        }

        items.append(.separator(key: "footer.separator"))
        items += settingsItems(autostart: autostart, autoUpdate: autoUpdate, updateCheck: updateCheck)
        if let text = checkedText(for: state, now: now) {
            items.append(.information(key: "footer.checked", label: text))
        }
        items.append(refreshItem)
        items.append(quitItem)
        return items
    }

    /// Der Einstellungsblock zwischen Inhalt und Fußzeile — Menü und Popover
    /// (``TrayPopoverState/controls``) bauen ihn aus dieser einen Stelle.
    static func settingsItems(
        autostart: TrayAutostartDisplay?,
        autoUpdate: TrayAutoUpdateDisplay?,
        updateCheck: TrayUpdateCheck?
    ) -> [TrayMenuItem] {
        var items: [TrayMenuItem] = []
        // CM-30 · F8: Einstellungszeile zwischen Inhalt und Fußzeile, wie
        // auf macOS (`MonitorPopoverView.swift:40-47`).
        if let autostart {
            items.append(.startAtLogin(
                key: "action.startAtLogin",
                label: TrayTexts.startAtLogin,
                checkmark: autostart.checkmark
            ))
            if let hint = autostart.hint {
                items.append(.information(key: "startAtLogin.hint", label: hint))
            }
        }
        // CM-37 · FE 6: Reihenfolge wie macOS (`loginItemRow` → `updateRow` →
        // `footer`, `MonitorPopoverView.swift:45-47`).
        if let autoUpdate {
            items.append(.automaticUpdates(
                key: "action.automaticUpdates",
                label: TrayTexts.automaticUpdates,
                checkmark: autoUpdate.checkmark
            ))
            if let hint = autoUpdate.hint {
                items.append(.information(key: "automaticUpdates.hint", label: hint))
            }
        }
        if let updateCheck {
            items += updateCheck.menuItems
        }
        return items
    }

    static let refreshItem = TrayMenuItem(key: "action.refresh", role: .refresh, label: TrayTexts.refresh)
    static let quitItem = TrayMenuItem(key: "action.quit", role: .quit, label: TrayTexts.quit)

    /// Die globale Fußzeile „Checked … ago"; `nil` ohne Lesestand.
    static func checkedText(for state: MonitorViewState, now: Date) -> String? {
        guard let capturedAt = state.snapshot?.capturedAt,
              let age = TrayAgeFormat.text(for: now.timeIntervalSince(capturedAt))
        else { return nil }
        return TrayTexts.checked(ago: age)
    }

    /// Ein Account-Kärtchen als Folge flacher Einträge.
    static func card(for account: MonitoredAccount, now: Date) -> [TrayMenuItem] {
        var items: [TrayMenuItem] = [
            .information(key: "account.\(account.id)", label: headerText(for: account))
        ]

        if let text = statusText(for: account, now: now) {
            items.append(.information(key: "account.\(account.id).status", label: indent + text))
        }

        switch AccountWindowsDisplay.make(for: account) {
        case .noUsableData:
            items.append(.information(
                key: "account.\(account.id).noData",
                label: indent + TrayTexts.noUsableData
            ))
        case .windows(let windows):
            for window in windows {
                items.append(.information(
                    key: "account.\(account.id).window.\(window.id)",
                    label: indent + windowText(for: window, now: now)
                ))
            }
        }

        if let text = updatedText(for: account, now: now) {
            items.append(.information(key: "account.\(account.id).updated", label: indent + text))
        }
        return items
    }

    /// Die Statuszeile eines Kärtchens; `nil`, wenn es keine Warnung gibt.
    static func statusText(for account: MonitoredAccount, now: Date) -> String? {
        let statusLine = AccountStatusLine.make(for: account, now: now)
        guard statusLine.isWarning else { return nil }
        return TrayTexts.statusText(for: statusLine, now: now)
    }

    /// Die Kärtchen-Fußzeile „Updated … ago".
    ///
    /// Nicht doppelt: Nennt die Statuszeile das Alter schon, entfällt sie. Die
    /// Regel steht geprüft in `Shared/`.
    static func updatedText(for account: MonitoredAccount, now: Date) -> String? {
        let statusLine = AccountStatusLine.make(for: account, now: now)
        guard let fetchedAt = account.fetchedAt,
              AccountCardDisplay.showsUpdatedFooter(statusLine: statusLine),
              let age = TrayAgeFormat.text(for: now.timeIntervalSince(fetchedAt))
        else { return nil }
        return TrayTexts.updated(ago: age)
    }

    /// Kopfzeile eines Kärtchens: `▸ Alias  #12  74%`.
    ///
    /// Der aktive Account trägt **nur** den Marker aus ``ActiveAccountDisplay``
    /// — die Fettschrift der macOS-Fassung entfällt ersatzlos (Auflage 18,
    /// Fachentscheid 5.16): Ein SNI-Menüeintrag ist reiner Text ohne
    /// Auszeichnungsmöglichkeit. Das Zeichen trägt die Aussage allein, so wie
    /// es das auf macOS im Kärtchenkopf ohnehin schon tut
    /// (`AccountCardView.swift:56-60`).
    static func headerText(for account: MonitoredAccount) -> String {
        let parts = headerParts(for: account)
        // Der Marker klebt am Namen, statt eine eigene Spalte zu bilden: Er
        // zeichnet den Account aus und ist keine eigene Angabe.
        let name = (parts.marker.map { $0 + " " } ?? "") + parts.name
        return [name, parts.number, parts.binding].joined(separator: "  ")
    }

    /// Die Bestandteile der Kopfzeile — Menü und Popover
    /// (``TrayPopoverState/Account``) lesen sie hier.
    static func headerParts(
        for account: MonitoredAccount
    ) -> (marker: String?, name: String, number: String, binding: String) {
        (
            marker: ActiveAccountDisplay.marker(isActive: account.isActive),
            name: account.displayName,
            number: "#\(account.id)",
            // Kein Wert heißt kein Wert — hier steht bewusst nie „0 %"
            // (`AccountCardView.swift:78-83`).
            binding: AccountBindingDisplay.make(for: account).text ?? MenuBarDisplay.missingText
        )
    }

    /// Eine Fensterzeile: `5 hours  42%  2h04`.
    ///
    /// Der Fortschrittsbalken der macOS-Zeile entfällt — ein Menüeintrag ist
    /// eine Textzeile. Name, Zahl und Restzeit kommen unverändert aus denselben
    /// `Shared/`-Typen wie dort (`LimitWindowRowView.swift:67-92`).
    static func windowText(for window: LimitWindow, now: Date) -> String {
        var parts = [WindowKindNaming.name(for: window.kind)]
        if let percent = PercentFormatting.compact(window.percent) { parts.append(percent) }
        if let reset = resetText(for: window, now: now) { parts.append(reset) }
        return parts.joined(separator: "  ")
    }

    /// Die Restzeit eines Fensters: `2h04`, `due` oder `nil`.
    static func resetText(for window: LimitWindow, now: Date) -> String? {
        switch ResetDisplay.make(for: window, now: now) {
        case .unknown:
            // Ohne bekannten Reset steht hier nichts — die fehlende Angabe
            // sagt bereits alles (`LimitWindowRowView.swift:73-76`).
            return nil
        case .due:
            return "due"
        case .counting(let until):
            return ResetCountdownFormat.text(for: .remaining(until.timeIntervalSince(now)))
        }
    }
}
