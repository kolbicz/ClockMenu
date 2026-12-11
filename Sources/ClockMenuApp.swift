import SwiftUI
import ServiceManagement

@main
struct ClockMenuApp: App {
    @StateObject private var clock = Clock()
    @StateObject private var updates = UpdateChecker()
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @AppStorage("timeZoneID") private var timeZoneID = "America/Sao_Paulo"
    @AppStorage("use24Hour") private var use24Hour = true
    @AppStorage("showLabel") private var showLabel = true
    @AppStorage("showFlag") private var showFlag = true
    /// JSON object mapping time zone ID -> user-chosen menu bar prefix.
    @AppStorage("customLabels") private var customLabelsJSON = "{}"

    private var customLabels: [String: String] {
        get { (try? JSONDecoder().decode([String: String].self, from: Data(customLabelsJSON.utf8))) ?? [:] }
        nonmutating set {
            customLabelsJSON = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? "{}"
        }
    }

    private var label: String { customLabels[timeZoneID] ?? shortName(timeZoneID) }

    private var zone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }

    var body: some Scene {
        MenuBarExtra {
            Text("\(flagged(timeZoneID)): \(format(clock.now, in: zone, dateStyle: true))")
            Text("Local: \(format(clock.now, in: .current, dateStyle: true))")
            Text(verbatim: offsetDescription(zone, at: clock.now))
            Divider()

            Menu("Time Zone") {
                ForEach(regions, id: \.name) { region in
                    Menu(LocalizedStringKey(region.name)) {
                        ForEach(region.ids, id: \.self) { id in
                            Toggle(flagged(id), isOn: Binding(
                                get: { timeZoneID == id },
                                set: { if $0 { timeZoneID = id } }
                            ))
                        }
                    }
                }
            }
            Toggle("24-Hour Time", isOn: $use24Hour)
            Toggle("Show City in Menu Bar", isOn: $showLabel)
            Toggle("Show Flag in Menu Bar", isOn: $showFlag)
            Button("Set Menu Bar Label…") { promptForLabel() }
            Toggle("Launch at Login", isOn: Binding(
                get: { launchAtLogin },
                set: { _ in
                    // Act on the real registration state, not on what the menu last displayed:
                    // the menu is not redrawn after a change, so the value it passes in can be stale.
                    let service = SMAppService.mainApp
                    try? service.status == .enabled ? service.unregister() : service.register()
                    launchAtLogin = service.status == .enabled
                }
            ))
            Divider()
            Button("About ClockMenu") { showAboutPanel() }
            if let version = updates.availableVersion {
                Button("Update Available: \(version)…") { updates.showUpdateAvailable(version) }
            } else {
                Button("Check for Updates…") { updates.check(userInitiated: true) }
            }
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Text(menuBarTitle)
                .monospacedDigit()
        }
    }

    private var menuBarTitle: String {
        let time = format(clock.now, in: zone, dateStyle: false) + dayShift(zone, at: clock.now)
        let text = showLabel && !label.isEmpty ? "\(label) \(time)" : time
        guard showFlag, let flag = flag(timeZoneID) else { return text }
        return "\(flag) \(text)"
    }

    /// City name with its country flag in front, where the country is known.
    private func flagged(_ id: String) -> String {
        flag(id).map { "\($0) \(cityName(id))" } ?? cityName(id)
    }

    /// Asks for a custom prefix for the current zone; leaving it empty restores the default.
    private func promptForLabel() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Menu Bar Label for \(cityName(timeZoneID))")
        alert.informativeText = String(localized: "Leave empty to use the default (\(shortName(timeZoneID))).")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.stringValue = customLabels[timeZoneID] ?? ""
        field.placeholderString = shortName(timeZoneID)
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.window.initialFirstResponder = field
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        customLabels[timeZoneID] = text.isEmpty ? nil : text
    }

    private func format(_ date: Date, in zone: TimeZone, dateStyle: Bool) -> String {
        let f = DateFormatter()
        f.timeZone = zone
        // Weekday and month names follow the app language; the pattern comes from the strings file.
        f.locale = Locale(identifier: String(localized: "date-locale"))
        let time = use24Hour ? "HH:mm" : "h:mm a"
        f.dateFormat = dateStyle ? "\(String(localized: "date-pattern")), \(time)" : time
        return f.string(from: date)
    }

    /// "+1" / "-1" when the other zone is on a different calendar day than local.
    private func dayShift(_ zone: TimeZone, at date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        let local = cal.ordinality(of: .day, in: .era, for: date) ?? 0
        cal.timeZone = zone
        let other = cal.ordinality(of: .day, in: .era, for: date) ?? 0
        let diff = other - local
        return diff == 0 ? "" : (diff > 0 ? " +\(diff)" : " \(diff)")
    }

    private func offsetDescription(_ zone: TimeZone, at date: Date) -> String {
        let seconds = zone.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)
        if seconds == 0 { return String(localized: "Same time as local") }
        let hours = Double(abs(seconds)) / 3600
        let amount = hours == hours.rounded() ? String(Int(hours)) : String(format: "%g", hours)
        return seconds > 0 ? String(localized: "\(amount)h ahead of local")
                           : String(localized: "\(amount)h behind local")
    }
}

/// Publishes the current time, ticking on each minute boundary.
final class Clock: ObservableObject {
    @Published var now = Date()
    private var timer: Timer?

    init() { schedule() }

    private func schedule() {
        let next = Calendar.current.nextDate(after: Date(), matching: DateComponents(second: 0),
                                             matchingPolicy: .nextTime) ?? Date().addingTimeInterval(60)
        timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
            self?.now = Date()
            self?.schedule()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }
}

struct Region {
    let name: String
    let ids: [String]
}

/// tz identifiers in South America; the tz database files them under America/, Atlantic/ and Pacific/.
let southAmericaIDs: Set<String> = [
    "America/Araguaina", "America/Asuncion", "America/Bahia", "America/Belem", "America/Boa_Vista",
    "America/Bogota", "America/Campo_Grande", "America/Caracas", "America/Cayenne", "America/Cuiaba",
    "America/Eirunepe", "America/Fortaleza", "America/Guayaquil", "America/Guyana", "America/La_Paz",
    "America/Lima", "America/Maceio", "America/Manaus", "America/Montevideo", "America/Noronha",
    "America/Paramaribo", "America/Porto_Velho", "America/Punta_Arenas", "America/Recife",
    "America/Rio_Branco", "America/Santarem", "America/Santiago", "America/Sao_Paulo",
    "Atlantic/Stanley", "Pacific/Easter", "Pacific/Galapagos",
]

func regionName(_ id: String) -> String {
    if southAmericaIDs.contains(id) || id.hasPrefix("America/Argentina/") { return "South America" }
    let prefix = String(id.split(separator: "/")[0])
    return prefix == "America" ? "North America" : prefix
}

let regions: [Region] = {
    let grouped = Dictionary(grouping: TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") },
                             by: regionName)
    return grouped
        .map { Region(name: $0.key, ids: $0.value.sorted { cityName($0) < cityName($1) }) }
        .sorted { $0.name < $1.name }
}()

/// City as spelled in the time zone ID, e.g. "Sao Paulo".
func rawCityName(_ id: String) -> String {
    (id.split(separator: "/").last.map(String.init) ?? id).replacingOccurrences(of: "_", with: " ")
}

private var cityNameCache: [String: String] = [:]

private func exemplarCity(_ zone: TimeZone, language: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: language)
    formatter.timeZone = zone
    formatter.dateFormat = "VVV"  // the zone's exemplar city
    return formatter.string(from: Date())
}

/// City name for display, in the app's language, e.g. "São Paulo", or "Zürich" in German.
func cityName(_ id: String) -> String {
    if let cached = cityNameCache[id] { return cached }
    let raw = rawCityName(id)
    var name = raw
    if let zone = TimeZone(identifier: id) {
        // Old zone names (e.g. America/Montreal) are aliases whose exemplar city is a different
        // place (Toronto). Only translate when the system's city is the one the ID names.
        func letters(_ text: String) -> String {
            String(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter(\.isLetter))
        }
        if letters(exemplarCity(zone, language: "en")).hasPrefix(letters(raw)) {
            let city = exemplarCity(zone, language: Bundle.main.preferredLocalizations.first ?? "en")
            if !city.isEmpty { name = city }
        }
    }
    cityNameCache[id] = name
    return name
}

/// Compact menu bar label, e.g. "NYC", "LON", "TOK".
func shortName(_ id: String) -> String {
    let overrides = ["America/New_York": "NYC", "America/Los_Angeles": "LA", "America/Sao_Paulo": "SAO",
                     "Asia/Hong_Kong": "HK", "Asia/Kolkata": "IND", "Europe/London": "LON", "Europe/Zurich": "ZRH"]
    if let short = overrides[id] { return short }
    let city = rawCityName(id)
    return city.count <= 4 ? city.uppercased() : String(city.prefix(3)).uppercased()
}
