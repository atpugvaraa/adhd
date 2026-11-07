import Combine
import Foundation

/// Unit and currency conversion for universal search.
///
/// "5 km to mi", "100 f in c", "2 gb to mb", "100 usd to inr", "$20 in eur",
/// "100 eur" (to your local currency). The amount may be an expression
/// ("3*12 in to cm"). Units use Foundation's Measurement; currencies use
/// the ECB daily reference rates from Frankfurter (no key), cached for 12h.
@MainActor
enum Converter {
    enum Outcome: Equatable {
        case value(String, detail: String)
        /// A currency query, but rates are not loaded yet (a fetch was started).
        case waitingForRates
    }

    static func convert(_ query: String) -> Outcome? {
        guard let parts = split(query) else { return nil }

        if let from = unit(named: parts.from), let target = parts.to.flatMap(unit(named:)),
           sameFamily(from, target) {
            let result = Measurement(value: parts.amount, unit: from).converted(to: target)
            return .value("\(format(result.value)) \(target.symbol)", detail: "Unit conversion · Return copies the result")
        }

        guard let from = currency(named: parts.from) else { return nil }
        let targetCode = parts.to.flatMap(currency(named:)) ?? Locale.current.currency?.identifier
        guard let targetCode, targetCode != from else { return nil }
        guard let rates = CurrencyRates.shared.rates else {
            CurrencyRates.shared.refreshIfNeeded()
            return .waitingForRates
        }
        CurrencyRates.shared.refreshIfNeeded()
        guard let fromRate = rates.rate(for: from), let toRate = rates.rate(for: targetCode) else { return nil }
        let value = parts.amount / fromRate * toRate
        return .value("\(format(value, maxDigits: 2)) \(targetCode)",
                      detail: "Currency · ECB rate \(rates.date) · Return copies")
    }

    /// The amount, source and optional target of "<amount> <from> [to|in|as <to>]".
    private static func split(_ query: String) -> (amount: Double, from: String, to: String?)? {
        var text = query.trimmingCharacters(in: .whitespaces).lowercased()
        // A leading currency symbol: "$20 in eur" reads as "20 $ in eur".
        if let symbol = text.first, currencySymbols[String(symbol)] != nil {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
            let rest = text.drop { $0.isNumber || $0 == "." || $0 == "," }
            text = String(text.prefix(text.count - rest.count)) + " \(symbol)" + rest
        }

        var target: String?
        for connector in [" to ", " in ", " as ", " -> ", " => "] {
            if let range = text.range(of: connector, options: .backwards) {
                target = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                text = String(text[..<range.lowerBound])
                break
            }
        }

        guard target?.isEmpty != true else { return nil }
        // Try each place the unit could start, longest unit first; keep the first
        // split whose unit is known and whose rest is a number or an expression.
        let chars = Array(text)
        for start in chars.indices.dropFirst() where chars[start] != " " {
            let previous = chars[start - 1]
            guard previous.isNumber || previous == " " || previous == ")" || previous == "%" || previous == "!" else { continue }
            let unitText = String(chars[start...]).trimmingCharacters(in: .whitespaces)
            let amountText = String(chars[..<start]).trimmingCharacters(in: .whitespaces)
            guard !amountText.isEmpty, unit(named: unitText) != nil || currency(named: unitText) != nil,
                  let amount = Double(amountText.replacingOccurrences(of: ",", with: "")) ?? Calculator.evaluateDetailed(amountText, allowLoneNumber: true)?.value
            else { continue }
            return (amount, unitText, target)
        }
        return nil
    }

    private static func format(_ value: Double, maxDigits: Int = 6) -> String {
        if maxDigits == 2 {
            return value.formatted(.number.precision(.fractionLength(0...2)))
        }
        return value.formatted(.number.precision(.significantDigits(1...maxDigits)).grouping(.never))
    }

    // MARK: Units

    /// Built-in units are private subclasses (_NSStatic_NSUnitVolume), so
    /// compare families with isKind(of:) rather than exact types.
    private static let families: [Dimension.Type] = [
        UnitLength.self, UnitMass.self, UnitTemperature.self, UnitVolume.self, UnitSpeed.self,
        UnitDuration.self, UnitInformationStorage.self, UnitArea.self, UnitEnergy.self,
        UnitPower.self, UnitPressure.self, UnitAngle.self
    ]

    private static func sameFamily(_ a: Dimension, _ b: Dimension) -> Bool {
        families.contains { a.isKind(of: $0) && b.isKind(of: $0) }
    }

    static func unit(named raw: String) -> Dimension? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        if let unit = units[name] { return unit }
        // Plurals: "meters", "inches", "feet" already listed; strip a trailing "s".
        if name.hasSuffix("s"), let unit = units[String(name.dropLast())] { return unit }
        return nil
    }

    private static let day = UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400))
    private static let week = UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604_800))
    /// Foundation's `.cups` is the 240 mL metric cup; recipes mean the US cup,
    /// matching Foundation's US gallons, pints and fluid ounces.
    private static let usCup = UnitVolume(symbol: "cup", converter: UnitConverterLinear(coefficient: 0.2365882365))
    private static let atmosphere = UnitPressure(symbol: "atm", converter: UnitConverterLinear(coefficient: 101_325))

    private static let units: [String: Dimension] = {
        var table: [String: Dimension] = [:]
        func add(_ unit: Dimension, _ names: String...) { names.forEach { table[$0] = unit } }
        // Length
        add(UnitLength.meters, "m", "meter", "metre")
        add(UnitLength.kilometers, "km", "kilometer", "kilometre")
        add(UnitLength.centimeters, "cm", "centimeter", "centimetre")
        add(UnitLength.millimeters, "mm", "millimeter", "millimetre")
        add(UnitLength.micrometers, "µm", "um", "micrometer")
        add(UnitLength.miles, "mi", "mile")
        add(UnitLength.yards, "yd", "yard")
        add(UnitLength.feet, "ft", "foot", "feet", "'")
        add(UnitLength.inches, "in", "inch", "inches", "\"")
        add(UnitLength.nauticalMiles, "nmi", "nautical mile")
        // Mass
        add(UnitMass.grams, "g", "gram", "gramme")
        add(UnitMass.kilograms, "kg", "kilo", "kilogram")
        add(UnitMass.milligrams, "mg", "milligram")
        add(UnitMass.metricTons, "t", "tonne", "metric ton")
        add(UnitMass.pounds, "lb", "lbs", "pound")
        add(UnitMass.ounces, "oz", "ounce")
        add(UnitMass.stones, "st", "stone")
        // Temperature
        add(UnitTemperature.celsius, "c", "°c", "celsius", "degc")
        add(UnitTemperature.fahrenheit, "f", "°f", "fahrenheit", "degf")
        add(UnitTemperature.kelvin, "k", "kelvin")
        // Volume
        add(UnitVolume.liters, "l", "liter", "litre")
        add(UnitVolume.milliliters, "ml", "milliliter", "millilitre")
        add(UnitVolume.cubicMeters, "m3", "m³", "cubic meter")
        add(UnitVolume.gallons, "gal", "gallon")
        add(UnitVolume.quarts, "qt", "quart")
        add(UnitVolume.pints, "pt", "pint")
        add(usCup, "cup")
        add(UnitVolume.fluidOunces, "fl oz", "floz", "fluid ounce")
        add(UnitVolume.tablespoons, "tbsp", "tablespoon")
        add(UnitVolume.teaspoons, "tsp", "teaspoon")
        // Speed
        add(UnitSpeed.kilometersPerHour, "km/h", "kmh", "kph")
        add(UnitSpeed.milesPerHour, "mph", "mi/h")
        add(UnitSpeed.metersPerSecond, "m/s", "mps")
        add(UnitSpeed.knots, "kn", "knot", "kt")
        // Time
        add(UnitDuration.milliseconds, "ms", "millisecond")
        add(UnitDuration.seconds, "s", "sec", "second")
        add(UnitDuration.minutes, "min", "minute")
        add(UnitDuration.hours, "h", "hr", "hour")
        add(day, "d", "day")
        add(week, "wk", "week")
        // Data (decimal, as macOS reports sizes; binary with "i")
        add(UnitInformationStorage.bits, "bit")
        add(UnitInformationStorage.bytes, "byte")
        add(UnitInformationStorage.kilobytes, "kb", "kilobyte")
        add(UnitInformationStorage.megabytes, "mb", "megabyte")
        add(UnitInformationStorage.gigabytes, "gb", "gigabyte")
        add(UnitInformationStorage.terabytes, "tb", "terabyte")
        add(UnitInformationStorage.kibibytes, "kib")
        add(UnitInformationStorage.mebibytes, "mib")
        add(UnitInformationStorage.gibibytes, "gib")
        add(UnitInformationStorage.megabits, "mbit", "megabit")
        add(UnitInformationStorage.gigabits, "gbit", "gigabit")
        // Area
        add(UnitArea.squareMeters, "m2", "m²", "sqm", "square meter")
        add(UnitArea.squareKilometers, "km2", "km²", "square kilometer")
        add(UnitArea.squareFeet, "ft2", "ft²", "sqft", "square foot", "square feet")
        add(UnitArea.acres, "acre", "ac")
        add(UnitArea.hectares, "ha", "hectare")
        // Energy, power, pressure, angle
        add(UnitEnergy.joules, "j", "joule")
        add(UnitEnergy.kilojoules, "kj", "kilojoule")
        add(UnitEnergy.kilocalories, "kcal", "calorie", "cal")
        add(UnitEnergy.kilowattHours, "kwh", "kilowatt hour")
        add(UnitPower.watts, "w", "watt")
        add(UnitPower.kilowatts, "kw", "kilowatt")
        add(UnitPower.horsepower, "hp", "horsepower")
        add(UnitPressure.bars, "bar")
        add(UnitPressure.poundsForcePerSquareInch, "psi")
        add(UnitPressure.kilopascals, "kpa", "kilopascal")
        add(UnitPressure.newtonsPerMetersSquared, "pa", "pascal")
        add(atmosphere, "atm", "atmosphere")
        add(UnitAngle.degrees, "deg", "degree", "°")
        add(UnitAngle.radians, "rad", "radian")
        return table
    }()

    // MARK: Currency

    private static let currencySymbols: [String: String] = [
        "$": "USD", "€": "EUR", "£": "GBP", "₹": "INR", "¥": "JPY", "₩": "KRW", "₺": "TRY", "₽": "RUB"
    ]
    private static let currencyNames: [String: String] = [
        "dollar": "USD", "usd": "USD", "euro": "EUR", "rupee": "INR", "rs": "INR",
        "yen": "JPY", "yuan": "CNY", "rmb": "CNY", "won": "KRW", "franc": "CHF",
        "pound sterling": "GBP", "quid": "GBP", "aussie dollar": "AUD", "loonie": "CAD"
    ]

    /// An ISO code for a symbol, a name, or a three-letter code the rates know.
    static func currency(named raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        if let code = currencySymbols[name] ?? currencyNames[name] { return code }
        if name.hasSuffix("s"), let code = currencyNames[String(name.dropLast())] { return code }
        let upper = name.uppercased()
        guard upper.count == 3, upper.allSatisfy(\.isLetter) else { return nil }
        // Before rates load, accept any ISO code the system knows; afterwards, only quoted ones.
        if let rates = CurrencyRates.shared.rates { return rates.rate(for: upper) != nil ? upper : nil }
        return Locale.Currency.isoCurrencies.contains { $0.identifier == upper } ? upper : nil
    }
}

/// ECB reference rates (EUR base) from Frankfurter, cached on disk for 12 hours.
@MainActor
final class CurrencyRates: ObservableObject {
    static let shared = CurrencyRates()

    struct Rates: Codable {
        let date: String
        /// Units of each currency per 1 EUR; EUR itself is 1.
        let rates: [String: Double]
        let fetchedAt: Date

        func rate(for code: String) -> Double? { code == "EUR" ? 1 : rates[code] }
    }

    @Published private(set) var rates: Rates?
    private var isFetching = false
    private let cacheURL: URL
    private static let maxAge: TimeInterval = 12 * 3600
    private static let endpoint = URL(string: "https://api.frankfurter.dev/v1/latest?base=EUR")!

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheURL = support.appendingPathComponent("adhd/currency-rates.json")
        if let data = try? Data(contentsOf: cacheURL) {
            rates = try? JSONDecoder().decode(Rates.self, from: data)
        }
    }

    func refreshIfNeeded() {
        if let rates, Date().timeIntervalSince(rates.fetchedAt) < Self.maxAge { return }
        guard !isFetching else { return }
        isFetching = true
        Task {
            defer { isFetching = false }
            let timer = PerfLog.start("currency-rates-fetch")
            do {
                let (data, _) = try await URLSession.shared.data(from: Self.endpoint)
                struct Response: Decodable { let date: String; let rates: [String: Double] }
                let response = try JSONDecoder().decode(Response.self, from: data)
                let fresh = Rates(date: response.date, rates: response.rates, fetchedAt: Date())
                rates = fresh
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? JSONEncoder().encode(fresh).write(to: cacheURL, options: .atomic)
                PerfLog.end(timer)
                PerfLog.info("Currency rates updated for \(fresh.date) (\(fresh.rates.count) currencies)")
            } catch {
                PerfLog.end(timer)
                PerfLog.warning("Currency rates fetch failed: \(error.localizedDescription)")
            }
        }
    }
}

#if DEBUG
/// Minimal self-check of unit parsing and conversion (no network needed).
enum ConverterCheck {
    @MainActor static func run() {
        func value(_ query: String) -> String? {
            if case .value(let text, _) = Converter.convert(query) { return text }
            return nil
        }
        let cases: [(String, String?)] = [
            ("5 km to mi", "3.10686 mi"), ("100 f to c", "37.7778 °C"), ("1 gb to mb", "1000 MB"),
            ("3*12 in to cm", "91.44 cm"), ("5 m2 to ft2", "53.8196 ft²"), ("2 cups in ml", "473.176 mL"),
            ("10 fl oz to ml", "295.735 mL"), ("1 day to h", "24 hr"), ("90 min in hours", "1.5 hr"),
            ("1.5k m to km", "1.5 km"), ("5 kg to km", nil), ("hello to world", nil), ("iphone 15 pro", nil), ("10 tips", nil)
        ]
        for (query, expected) in cases {
            let got = value(query)
            assert(got == expected, "\(query) -> \(String(describing: got)), want \(String(describing: expected))")
        }
    }
}
#endif
