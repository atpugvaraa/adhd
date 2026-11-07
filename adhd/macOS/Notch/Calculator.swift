import Foundation

/// Evaluates a typed arithmetic expression for universal search.
///
/// Supports + - * / × ÷ ^ (right-associative), postfix % (percent) and !
/// (factorial), parentheses, unary minus, the constants pi/π and e, and
/// sqrt cbrt abs ln log log2 exp sin cos tan asin acos atan sinh cosh tanh
/// floor ceil round. Trig uses radians. Recursive descent, no NSExpression
/// (which raises an Objective-C exception on bad input).
/// ponytail: no units, currencies or variables; add a token kind when wanted.
enum Calculator {
    /// The value of `input`, or nil when it isn't a complete expression or is
    /// just a lone number (typing "42" should search, not calculate).
    static func evaluate(_ input: String) -> Double? {
        evaluateDetailed(input)?.value
    }

    /// Like `evaluate`, and also reports whether k/m/b/t suffixes were used
    /// (so the result can be shown the same way: "16.1m"). With
    /// `allowLoneNumber`, "1.5m" alone is accepted (used for amounts).
    static func evaluateDetailed(_ input: String, allowLoneNumber: Bool = false) -> (value: Double, usedSuffix: Bool)? {
        var parser = Parser(input)
        guard let value = parser.parseExpression(), parser.isAtEnd,
              parser.sawOperation || allowLoneNumber, value.isFinite
        else { return nil }
        return (value, parser.usedSuffix)
    }

    /// Hypixel-style short form: 16_100_000 -> "16.1m", 1_250 -> "1.25k".
    static func compact(_ value: Double) -> String {
        let steps: [(Double, String)] = [(1e12, "t"), (1e9, "b"), (1e6, "m"), (1e3, "k")]
        for (size, suffix) in steps where abs(value) >= size {
            return (value / size).formatted(.number.precision(.fractionLength(0...3)).grouping(.never)) + suffix
        }
        return format(value)
    }

    /// A result for display and copying: up to 12 significant digits, no grouping.
    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(format: "%.0f", value)
        }
        return value.formatted(.number.precision(.significantDigits(1...12)).grouping(.never))
    }

    private struct Parser {
        private let characters: [Character]
        private var index = 0
        /// Any operator or function was used.
        private(set) var sawOperation = false
        /// A k/m/b/t magnitude suffix was used.
        private(set) var usedSuffix = false

        init(_ text: String) { characters = Array(text) }

        var isAtEnd: Bool {
            mutating get { skipSpaces(); return index == characters.count }
        }

        // expression := term (("+" | "-") term)*
        mutating func parseExpression() -> Double? {
            guard var value = parseTerm() else { return nil }
            while let op = take(oneOf: "+-") {
                sawOperation = true
                guard let rhs = parseTerm() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        // term := unary (("*" | "/" | "×" | "÷") unary)*
        private mutating func parseTerm() -> Double? {
            guard var value = parseUnary() else { return nil }
            while let op = take(oneOf: "*/×÷·") {
                sawOperation = true
                guard let rhs = parseUnary() else { return nil }
                value = (op == "/" || op == "÷") ? value / rhs : value * rhs
            }
            return value
        }

        // unary := ("-" | "+") unary | power   (so -3^2 is -(3^2))
        private mutating func parseUnary() -> Double? {
            if let op = take(oneOf: "-+") {
                guard let value = parseUnary() else { return nil }
                return op == "-" ? -value : value
            }
            return parsePower()
        }

        // power := postfix ("^" unary)?   (right-associative; allows 2^-1)
        private mutating func parsePower() -> Double? {
            guard let base = parsePostfix() else { return nil }
            guard take(oneOf: "^") != nil else { return base }
            sawOperation = true
            guard let exponent = parseUnary() else { return nil }
            return pow(base, exponent)
        }

        // postfix := primary ("%" | "!")*
        private mutating func parsePostfix() -> Double? {
            guard var value = parsePrimary() else { return nil }
            while let op = take(oneOf: "%!") {
                sawOperation = true
                if op == "%" {
                    value /= 100
                } else {
                    guard value >= 0, value == value.rounded(), value <= 170 else { return nil }
                    value = (1...max(1, Int(value))).reduce(1.0) { $0 * Double($1) }
                }
            }
            return value
        }

        // primary := number | "(" expression ")" | name "(" expression ")" | constant
        private mutating func parsePrimary() -> Double? {
            skipSpaces()
            guard index < characters.count else { return nil }
            let c = characters[index]

            if c.isNumber || c == "." { return parseNumber() }
            if c == "(" {
                index += 1
                guard let value = parseExpression(), take(oneOf: ")") != nil else { return nil }
                return value
            }
            // Constants alone ("e", "pi") don't make a calculation; operators do.
            if c == "π" { index += 1; return .pi }
            guard c.isLetter else { return nil }

            let start = index
            while index < characters.count, characters[index].isLetter || characters[index].isNumber { index += 1 }
            let name = String(characters[start..<index]).lowercased()
            switch name {
            case "pi": return .pi
            case "e": return M_E
            default:
                sawOperation = true
                guard let function = Self.functions[name], take(oneOf: "(") != nil,
                      let argument = parseExpression(), take(oneOf: ")") != nil
                else { return nil }
                return function(argument)
            }
        }

        private mutating func parseNumber() -> Double? {
            let start = index
            while index < characters.count, characters[index].isNumber || characters[index] == "." || characters[index] == "," {
                index += 1
            }
            // Thousands separators are allowed ("1,250*3"), decimal point is ".".
            guard let number = Double(String(characters[start..<index]).replacingOccurrences(of: ",", with: "")) else {
                return nil
            }
            // Magnitude suffix touching the number, not followed by another letter:
            // "5.6m" is 5,600,000, while "5min" and "5 m" stay units.
            if index < characters.count,
               let multiplier = Self.suffixes[Character(characters[index].lowercased())],
               index + 1 == characters.count || !characters[index + 1].isLetter {
                index += 1
                usedSuffix = true
                return number * multiplier
            }
            return number
        }

        private static let suffixes: [Character: Double] = ["k": 1e3, "m": 1e6, "b": 1e9, "t": 1e12]

        private mutating func take(oneOf symbols: String) -> Character? {
            skipSpaces()
            guard index < characters.count, symbols.contains(characters[index]) else { return nil }
            defer { index += 1 }
            return characters[index]
        }

        private mutating func skipSpaces() {
            while index < characters.count, characters[index].isWhitespace { index += 1 }
        }

        private static let functions: [String: (Double) -> Double] = [
            "sqrt": { $0.squareRoot() }, "cbrt": cbrt, "abs": { abs($0) },
            "ln": log, "log": log10, "log2": log2, "exp": exp,
            "sin": sin, "cos": cos, "tan": tan, "asin": asin, "acos": acos, "atan": atan,
            "sinh": sinh, "cosh": cosh, "tanh": tanh,
            "floor": { $0.rounded(.down) }, "ceil": { $0.rounded(.up) }, "round": { $0.rounded() }
        ]
    }
}

#if DEBUG
/// Minimal self-check; runs once at launch in debug builds.
enum CalculatorCheck {
    static func run() {
        let cases: [(String, Double?)] = [
            ("2+2", 4), ("2 + 3 * 4", 14), ("(2+3)*4", 20), ("2^3^2", 512),
            ("-3^2", -9), ("10/4", 2.5), ("50%", 0.5), ("200*15%", 30),
            ("5!", 120), ("sqrt(16)+1", 5), ("2*pi", 2 * .pi), ("1,250*2", 2500),
            ("12 ÷ 4 × 3", 9), ("log(1000)", 3),
            ("2^-1", 0.5), ("e", nil), ("pi", nil),
            ("10m + 5.6m + 500k", 16_100_000), ("1.5B - 200m", 1_300_000_000), ("2k*3", 6000),
            ("10m", nil), ("5min", nil), ("5 m + 2", nil),
            ("42", nil), ("hello", nil), ("2+", nil), ("(2", nil), ("1/0", nil), ("safari", nil)
        ]
        for (input, expected) in cases {
            let got = Calculator.evaluate(input)
            if let expected {
                assert(got.map { abs($0 - expected) < 1e-9 } == true, "\(input) = \(String(describing: got)), want \(expected)")
            } else {
                assert(got == nil, "\(input) should not calculate, got \(String(describing: got))")
            }
        }
        assert(Calculator.format(4) == "4" && Calculator.format(2.5) == "2.5")
        assert(Calculator.compact(16_100_000) == "16.1m" && Calculator.compact(1_250) == "1.25k")
        assert(Calculator.evaluateDetailed("1.5m", allowLoneNumber: true)?.value == 1_500_000)
    }
}
#endif
