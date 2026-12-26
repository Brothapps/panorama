import Foundation

/// A text in the language of the Mac. The Catalan in the code is the key; the rest are in Resources/*.lproj, and tools/strings.py checks that none is missing.
/// `Text("…")`, `Button("…")` and the like already do this on their own.
func L(_ key: String.LocalizationValue) -> String { String(localized: key) }
/// For dates and numbers: the language the app is shown in, not the first one of the Mac.
let language = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
/// "50 %" or "50%", as each language writes it
func percent(_ n: Int) -> String { (Double(n) / 100).formatted(.percent.precision(.fractionLength(0)).locale(language)) }
