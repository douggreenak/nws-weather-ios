import Foundation

/// Aviation weather text for the airport/station card: the raw METAR, TAF and AIRMET products, each with a plain-English reading.
/// Sources are all National Weather Service: the station's latest observation (`rawMessage`) and the AIRMET bulletins from
/// api.weather.gov, and the TAF from the NWS Aviation Weather Center (aviationweather.gov).
struct AviationAdvisory: Sendable, Identifiable { let id: String; let title: String; let issued: Date?; let text: String }
struct AviationBundle: Sendable { var metar: String?; var metarTime: Date?; var taf: String?; var advisories: [AviationAdvisory] = [] }

struct AvLine: Identifiable { enum Kind { case heading, zone, text }; let id = UUID(); let kind: Kind; let text: String }

enum Aviation {
    // MARK: Which regional AIRMET bulletins cover a point (NWS product codes WA0…WA9)
    static func airmetCodes(lat: Double, lon: Double) -> [String] {
        if lat > 50, lon < -130 || lon > 170 {                      // Alaska: Juneau / Anchorage / Fairbanks
            if lat >= 62.5 && lon > -158 { return ["WA9"] }
            if lon > -141 && lat < 61 { return ["WA7"] }
            return ["WA8"]
        }
        if lat < 25, lon < -150 { return ["WA0"] }                    // Hawaii / Pacific
        if lon <= -114 { return ["WA6"] }                             // West Coast
        if lon <= -102 { return ["WA5"] }                             // Rocky Mountains
        if lat >= 37, lon <= -84 { return ["WA3"] }                   // North Central
        if lat < 37, lon <= -88 { return ["WA4"] }                    // South Central
        return lat >= 38.5 ? ["WA1"] : ["WA2"]                        // Northeast / Southeast
    }

    // MARK: Tokens
    private static let ordinal: (Int) -> String = { n in
        let s = (n % 100 >= 11 && n % 100 <= 13) ? "th" : ["th", "st", "nd", "rd", "th", "th", "th", "th", "th", "th"][n % 10]
        return "\(n)\(s)"
    }
    private static let compass = ["north", "north-northeast", "northeast", "east-northeast", "east", "east-southeast", "southeast", "south-southeast",
                                  "south", "south-southwest", "southwest", "west-southwest", "west", "west-northwest", "northwest", "north-northwest"]
    private static func dirName(_ deg: Int) -> String { compass[Int(((Double(deg) + 11.25) / 22.5).rounded(.down)) % 16] }
    private static func num(_ n: Int) -> String { let f = NumberFormatter(); f.numberStyle = .decimal; return f.string(from: NSNumber(value: n)) ?? "\(n)" }
    private static func f(_ c: Double) -> Int { Int((c * 9 / 5 + 32).rounded()) }

    /// A date for "day of month, hour, minute" in UTC, picked as the month closest to `now`.
    private static func date(day: Int, hour: Int, minute: Int, now: Date) -> Date? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let base = cal.dateComponents([.year, .month], from: now)
        let cands = [-1, 0, 1].compactMap { off -> Date? in
            guard let m = cal.date(byAdding: .month, value: off, to: cal.date(from: base)!) else { return nil }
            var c = cal.dateComponents([.year, .month], from: m); c.day = day; c.hour = hour == 24 ? 0 : hour; c.minute = minute
            guard var d = cal.date(from: c) else { return nil }
            if hour == 24 { d = d.addingTimeInterval(86_400) }
            return d
        }
        return cands.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
    }
    /// "Sat 2:00 PM (22:00Z)": local time at the station plus the UTC time the product uses.
    private static func when(_ day: Int, _ hour: Int, _ minute: Int, tz: TimeZone, now: Date) -> String {
        guard let d = date(day: day, hour: hour, minute: minute, now: now) else { return "\(ordinal(day)) \(String(format: "%02d:%02d", hour, minute))Z" }
        return "\(Fmt.stamp(d, tz)) (\(String(format: "%02d:%02dZ", hour % 24, minute)))"
    }

    static func weather(_ tok: String) -> String? {
        var t = Substring(tok); var parts: [String] = []
        let desc: [String: String] = ["MI": "shallow", "BC": "patches of", "PR": "partial", "DR": "low drifting", "BL": "blowing", "FZ": "freezing"]
        let phen: [String: String] = ["DZ": "drizzle", "RA": "rain", "SN": "snow", "SG": "snow grains", "IC": "ice crystals", "PL": "ice pellets", "GR": "hail", "GS": "small hail",
                                      "UP": "unknown precipitation", "BR": "mist", "FG": "fog", "FU": "smoke", "VA": "volcanic ash", "DU": "dust", "SA": "sand", "HZ": "haze",
                                      "PY": "spray", "PO": "dust whirls", "SQ": "squalls", "FC": "funnel cloud", "SS": "sandstorm", "DS": "duststorm"]
        var intensity = ""
        if t.hasPrefix("+") { intensity = "heavy"; t = t.dropFirst() } else if t.hasPrefix("-") { intensity = "light"; t = t.dropFirst() }
        var nearby = false; if t.hasPrefix("VC") { nearby = true; t = t.dropFirst(2) }
        var shower = false, thunder = false, d = ""
        while t.count >= 2 {
            let p = String(t.prefix(2))
            if p == "SH" { shower = true } else if p == "TS" { thunder = true } else if let x = desc[p] { d = x } else { break }
            t = t.dropFirst(2)
        }
        var ph: [String] = []
        while t.count >= 2, let x = phen[String(t.prefix(2))] { ph.append(x); t = t.dropFirst(2) }
        guard t.isEmpty, !(ph.isEmpty && !shower && !thunder) else { return nil }
        var s = ph.joined(separator: " and ")
        if shower { s = s.isEmpty ? "showers" : s + " showers" }
        if thunder { s = s.isEmpty ? "thunderstorm" : "thunderstorm with " + s }
        parts = [intensity, d, s]
        var out = parts.filter { !$0.isEmpty }.joined(separator: " ")
        if nearby { out += " in the vicinity" }
        return out
    }

    /// Plain-English phrases for a run of METAR/TAF tokens (wind, visibility, weather, cloud layers, …).
    private static func conditions(_ toks: [String], tz: TimeZone, now: Date) -> [String] {
        var out: [String] = []; var i = 0
        func m(_ p: String, _ s: String) -> [String]? {
            guard let r = try? NSRegularExpression(pattern: p), let x = r.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
            return (0..<x.numberOfRanges).map { k in Range(x.range(at: k), in: s).map { String(s[$0]) } ?? "" }
        }
        while i < toks.count {
            let t = toks[i]; i += 1
            if t == "CAVOK" { out.append("ceiling and visibility OK (10 km or more, no significant cloud or weather)"); continue }
            if let g = m(#"^(\d{3}|VRB)(\d{2,3})(?:G(\d{2,3}))?KT$"#, t) {
                let sp = Int(g[2])!, mph = Int((Double(sp) * 1.15078).rounded())
                if sp == 0 { out.append("calm wind"); continue }
                var s = g[1] == "VRB" ? "wind variable at \(sp) knots (\(mph) mph)" : "wind from the \(dirName(Int(g[1])!)) (\(g[1])°) at \(sp) knots (\(mph) mph)"
                if let gu = Int(g[3]) { s += ", gusting to \(gu) knots (\(Int((Double(gu) * 1.15078).rounded())) mph)" }
                out.append(s); continue
            }
            if let g = m(#"^(\d{3})V(\d{3})$"#, t) { out.append("wind direction varying between \(g[1])° and \(g[2])°"); continue }
            if let g = m(#"^(M|P)?(\d+)SM$"#, t) {
                let q = g[1] == "M" ? "less than " : g[1] == "P" ? "more than " : ""
                out.append("visibility \(q)\(g[2]) mile\(g[2] == "1" ? "" : "s")"); continue
            }
            if let g = m(#"^(M|P)?(\d)/(\d)SM$"#, t) { out.append("visibility \(g[1] == "M" ? "less than " : "")\(g[2])/\(g[3]) mile"); continue }
            if t.count == 1, Int(t) != nil, i < toks.count, let g = m(#"^(\d)/(\d)SM$"#, toks[i]) { out.append("visibility \(t) \(g[1])/\(g[2]) miles"); i += 1; continue }
            if let g = m(#"^(\d{4})$"#, t), let v = Int(g[1]), i == 1 || out.last?.hasPrefix("wind") == true || out.last?.hasPrefix("calm") == true {
                out.append(v >= 9999 ? "visibility 10 km or more" : "visibility \(v) metres"); continue
            }
            if let g = m(#"^(FEW|SCT|BKN|OVC)(\d{3})(CB|TCU)?$"#, t) {
                let n = ["FEW": "few clouds", "SCT": "scattered clouds", "BKN": "broken clouds", "OVC": "overcast"][g[1]]!
                let h = Int(g[2])! * 100
                out.append("\(n) at \(num(h)) ft" + (g[3] == "CB" ? " (cumulonimbus)" : g[3] == "TCU" ? " (towering cumulus)" : "")); continue
            }
            if let g = m(#"^VV(\d{3})$"#, t) { out.append("sky obscured, vertical visibility \(num(Int(g[1])! * 100)) ft"); continue }
            if ["SKC", "CLR", "NSC", "NCD"].contains(t) { out.append("clear skies"); continue }
            if let w = weather(t) { out.append(w); continue }
            if let g = m(#"^(M?)(\d{2})/(M?)(\d{2})?$"#, t) {
                let tc = Double(g[2])! * (g[1] == "M" ? -1 : 1)
                var s = "temperature \(Int(tc)) °C (\(f(tc)) °F)"
                if !g[4].isEmpty { let dc = Double(g[4])! * (g[3] == "M" ? -1 : 1); s += ", dew point \(Int(dc)) °C (\(f(dc)) °F)" }
                out.append(s); continue
            }
            if let g = m(#"^A(\d{2})(\d{2})$"#, t) { out.append("altimeter \(g[1]).\(g[2]) inHg"); continue }
            if let g = m(#"^Q(\d{4})$"#, t) { out.append("pressure \(g[1]) hPa"); continue }
            if t == "NSW" { out.append("no significant weather"); continue }
            if let g = m(#"^WS(\d{3})/(\d{3})(\d{2,3})KT$"#, t) { out.append("low-level wind shear at \(num(Int(g[1])! * 100)) ft: wind from \(g[2])° at \(g[3]) knots"); continue }
        }
        return out
    }
    private static func cap(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }
    /// Capitalises the start of every sentence ("... . no change." becomes "... . No change.").
    private static func sentences(_ s: String) -> String {
        var out = "", up = true
        for ch in s { if up, ch.isLetter { out += ch.uppercased(); up = false } else { out.append(ch) }; if ".!?".contains(ch) { up = true } }
        return out
    }

    private static func flightCategory(_ raw: String) -> String? {
        let toks = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        var vis: Double?, ceil: Double?
        for (i, t) in toks.enumerated() {
            if t == "RMK" { break }
            if t.hasSuffix("SM"), let n = Double(t.dropLast(2).replacingOccurrences(of: "P", with: "").replacingOccurrences(of: "M", with: "")) { vis = n }
            else if t.hasSuffix("SM"), t.contains("/") {
                let p = t.dropLast(2).replacingOccurrences(of: "M", with: "").split(separator: "/")
                if p.count == 2, let a = Double(p[0]), let b = Double(p[1]) { vis = (i > 0 ? Double(toks[i - 1]) ?? 0 : 0) + a / b }
            }
            for k in ["BKN", "OVC", "VV"] where t.hasPrefix(k) && t.count >= k.count + 3 { if let h = Double(t.dropFirst(k.count).prefix(3)) { ceil = min(ceil ?? .infinity, h * 100) } }
        }
        guard vis != nil || ceil != nil else { return nil }
        let v = vis ?? 99, c = ceil ?? 99_999
        if c < 500 || v < 1 { return "LIFR (low instrument flight rules)" }
        if c < 1000 || v < 3 { return "IFR (instrument flight rules)" }
        if c <= 3000 || v <= 5 { return "MVFR (marginal VFR)" }
        return "VFR (visual flight rules)"
    }

    // MARK: METAR
    static func decodeMETAR(_ raw: String, tz: TimeZone, now: Date = Date()) -> [AvLine] {
        var toks = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        var lines: [AvLine] = []
        let head = toks.prefix(4)
        var kind = "Routine observation"
        if head.contains("SPECI") { kind = "Special observation (issued because conditions changed)" }
        if head.contains("COR") { kind += ", corrected" }
        if head.contains("AUTO") { kind += ", automated" }
        toks.removeAll { ["METAR", "SPECI", "COR", "AUTO"].contains($0) }
        if let st = toks.first { lines.append(.init(kind: .heading, text: "\(kind) from \(st)")); toks.removeFirst() }
        if let t = toks.first, let g = try? NSRegularExpression(pattern: #"^(\d{2})(\d{2})(\d{2})Z$"#).firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let d = Range(g.range(at: 1), in: t), let h = Range(g.range(at: 2), in: t), let mi = Range(g.range(at: 3), in: t) {
            lines.append(.init(kind: .text, text: "Observed \(when(Int(t[d])!, Int(t[h])!, Int(t[mi])!, tz: tz, now: now))."))
            toks.removeFirst()
        }
        var main = toks, rmk: [String] = []
        if let k = toks.firstIndex(of: "RMK") { main = Array(toks[..<k]); rmk = Array(toks[(k + 1)...]) }
        for p in conditions(main, tz: tz, now: now) { lines.append(.init(kind: .text, text: cap(p) + ".")) }
        if let fc = flightCategory(raw) { lines.append(.init(kind: .text, text: "Flight category: \(fc).")) }
        var rem: [String] = []
        for r in rmk {
            if r == "AO1" { rem.append("automated station without a precipitation sensor") }
            else if r == "AO2" { rem.append("automated station with a precipitation sensor") }
            else if r == "$" { rem.append("the station needs maintenance") }
            else if r.hasPrefix("SLP"), r.count == 6, let v = Int(r.dropFirst(3)) { let h = Double(v) / 10 + (v < 500 ? 1000 : 900); rem.append("sea-level pressure \(String(format: "%.1f", h)) hPa") }
            else if r.hasPrefix("P"), r.count == 5, let v = Int(r.dropFirst()) { rem.append("\(String(format: "%.2f", Double(v) / 100)) in of precipitation in the last hour") }
        }
        if !rem.isEmpty { lines.append(.init(kind: .text, text: "Remarks: " + rem.joined(separator: "; ") + ".")) }
        return lines
    }

    // MARK: TAF
    static func decodeTAF(_ raw: String, tz: TimeZone, now: Date = Date()) -> [AvLine] {
        var toks = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        var lines: [AvLine] = []
        if toks.first == "TAF" { toks.removeFirst() }
        var amd = ""; if let f = toks.first, f == "AMD" || f == "COR" { amd = f == "AMD" ? " (amended)" : " (corrected)"; toks.removeFirst() }
        let st = toks.isEmpty ? "" : toks.removeFirst()
        func dh(_ s: String) -> (Int, Int, Int)? { // DDHHMMZ
            guard s.hasSuffix("Z"), s.count == 7, let d = Int(s.prefix(2)), let h = Int(s.dropFirst(2).prefix(2)), let m = Int(s.dropFirst(4).prefix(2)) else { return nil }; return (d, h, m)
        }
        func period(_ s: String) -> String? { // DDHH/DDHH
            let p = s.split(separator: "/"); guard p.count == 2, p[0].count == 4, p[1].count == 4,
                let d1 = Int(p[0].prefix(2)), let h1 = Int(p[0].suffix(2)), let d2 = Int(p[1].prefix(2)), let h2 = Int(p[1].suffix(2)) else { return nil }
            return "\(when(d1, h1, 0, tz: tz, now: now)) to \(when(d2, h2, 0, tz: tz, now: now))"
        }
        var issued = "", valid = ""
        if let t = toks.first, let x = dh(t) { issued = when(x.0, x.1, x.2, tz: tz, now: now); toks.removeFirst() }
        if let t = toks.first, let p = period(t) { valid = p; toks.removeFirst() }
        lines.append(.init(kind: .heading, text: "Terminal forecast for \(st)\(amd)"))
        if !issued.isEmpty { lines.append(.init(kind: .text, text: "Issued \(issued).")) }
        if !valid.isEmpty { lines.append(.init(kind: .text, text: "Valid \(valid).")) }
        // split into change groups
        var groups: [(String, [String])] = [("BASE", [])]
        for t in toks {
            if t.hasPrefix("FM"), t.count == 8, Int(t.dropFirst(2)) != nil { groups.append((t, [])) }
            else if t == "TEMPO" || t == "BECMG" || t.hasPrefix("PROB") && t.count == 6 { groups.append((t, [])) }
            else { groups[groups.count - 1].1.append(t) }
        }
        var pendingProb = ""
        for (k, g) in groups {
            var body = g, label = ""
            if k == "BASE" { label = "Forecast" }
            else if k.hasPrefix("FM") {
                let s = String(k.dropFirst(2)); label = "From \(when(Int(s.prefix(2))!, Int(s.dropFirst(2).prefix(2))!, Int(s.suffix(2))!, tz: tz, now: now))"
            } else if k.hasPrefix("PROB") {
                pendingProb = "\(k.dropFirst(4))% chance"; if body.first.flatMap(period) != nil { label = "\(pendingProb), \(period(body.removeFirst())!)" } else { label = pendingProb }; pendingProb = ""
            } else {
                let word = k == "TEMPO" ? "Temporarily" : "Gradually changing"
                if let p = body.first.flatMap(period) { label = "\(word), \(p)"; body.removeFirst() } else { label = word }
            }
            if body.first == "PROB30" || body.first == "PROB40" { label += " (\(body.removeFirst().dropFirst(4))% chance)" }
            let c = conditions(body, tz: tz, now: now)
            lines.append(.init(kind: .zone, text: label))
            lines.append(.init(kind: .text, text: c.isEmpty ? "No change." : cap(c.joined(separator: "; ")) + "."))
        }
        return lines
    }

    // MARK: AIRMET / area text
    private static let words: [String: String] = [
        "OCNL": "occasionally", "ISOL": "isolated", "SCT": "scattered", "WDLY": "widespread", "VIS": "visibility", "BLW": "below", "ABV": "above",
        "NC": "no change", "IMPR": "improving", "WKN": "weakening", "DVLPG": "developing", "MTS": "mountains", "MT": "mountain", "OBSC": "obscured", "CLDS": "clouds",
        "PCPN": "precipitation", "CIG": "ceiling", "MOD": "moderate", "SEV": "severe", "TURB": "turbulence", "ICE": "icing", "LLWS": "low-level wind shear",
        "SFC": "surface", "WND": "wind", "WNDS": "winds", "GTR": "or greater", "OFSHR": "offshore", "ALG": "along", "CST": "coast", "CSTL": "coastal",
        "TIL": "until", "LN": "line", "BTN": "between", "NRN": "northern", "SRN": "southern", "ERN": "eastern", "WRN": "western", "CNTRL": "central",
        "UPR": "upper", "LWR": "lower", "VLY": "valley", "PEN": "peninsula", "SLP": "slope", "MTN": "mountain", "BR": "mist", "FG": "fog", "FZFG": "freezing fog",
        "BLSN": "blowing snow", "SN": "snow", "RA": "rain", "TS": "thunderstorms", "FRQ": "frequent", "EMBD": "embedded", "CB": "cumulonimbus", "TOP": "tops", "TOPS": "tops",
        "BKN": "broken", "OVC": "overcast", "FEW": "few", "LCL": "local", "FZLVL": "freezing level", "FRZLVL": "freezing level", "MULT": "multiple", "LYRS": "layers",
        "CONDS": "conditions", "CONTG": "continuing", "BYD": "beyond", "ASSOCD": "associated", "RPTD": "reported", "ACFT": "aircraft", "JTST": "jet stream",
        "WNDSHR": "wind shear", "N": "north", "S": "south", "E": "east", "W": "west", "NE": "northeast", "NW": "northwest", "SE": "southeast", "SW": "southwest",
        "NNE": "north-northeast", "NNW": "north-northwest", "SSE": "south-southeast", "SSW": "south-southwest", "ENE": "east-northeast", "ESE": "east-southeast",
        "WNW": "west-northwest", "WSW": "west-southwest", "OFSHR/ALG": "offshore/along", "DUE": "due", "MTNS": "mountains", "AND": "and", "IFR": "IFR", "VFR": "VFR",
        "MVFR": "marginal VFR", "STG": "strong", "SUSTAINED": "sustained", "PASS": "pass", "ARND": "around", "VCY": "vicinity", "INTSF": "intensifying", "DSIPT": "dissipating",
        "MOVG": "moving", "BY": "by", "FM": "from", "OF": "of", "TO": "to", "IN": "in", "ON": "on", "OR": "or", "SLO": "slowly", "XTRM": "extreme", "SMOKE": "smoke", "FU": "smoke", "HZ": "haze", "DZ": "drizzle", "SHSN": "snow showers", "BLDU": "blowing dust"
    ]
    private static func expand(_ line: String, tz: TimeZone, now: Date) -> String {
        var out: [String] = []; let toks = line.split(whereSeparator: \.isWhitespace).map(String.init); var prev = ""
        for raw in toks {
            var core = raw, trail = ""
            while let l = core.last, ".,;:=".contains(l) { trail = String(l) + trail; core.removeLast() }
            let pieces = core.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            var conv: [String] = []
            for p in pieces {
                var s = p
                if let w = weather(p) { s = w }
                else if let r = try? NSRegularExpression(pattern: #"^FL(\d{3})-FL(\d{3})$"#), let x = r.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)),
                        let a = Range(x.range(at: 1), in: p), let b = Range(x.range(at: 2), in: p) { s = "\(num(Int(p[a])! * 100))–\(num(Int(p[b])! * 100)) ft" }
                else if let r = try? NSRegularExpression(pattern: #"^FL(\d{3})$"#), let x = r.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)), let a = Range(x.range(at: 1), in: p) { s = "\(num(Int(p[a])! * 100)) ft" }
                else if p.count == 3, let n = Int(p), ["BLW", "ABV", "TOP", "BASE", "TOPS"].contains(prev) { s = "\(num(n * 100)) ft" }
                else if let r = try? NSRegularExpression(pattern: #"^(\d+)SM$"#), let x = r.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)), let a = Range(x.range(at: 1), in: p) { s = "\(p[a]) mile\(p[a] == "1" ? "" : "s")" }
                else if let r = try? NSRegularExpression(pattern: #"^(\d+)KT$"#), let x = r.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)), let a = Range(x.range(at: 1), in: p) { s = "\(p[a]) knots" }
                else if let r = try? NSRegularExpression(pattern: #"^(\d{2})Z$"#), let x = r.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)), let a = Range(x.range(at: 1), in: p) { s = "\(p[a]):00 UTC" }
                else if let w = words[p] { s = w }
                conv.append(s)
                prev = p
            }
            out.append(conv.joined(separator: "/") + trail)
        }
        return out.joined(separator: " ")
    }
    static func decodeAdvisory(_ raw: String, tz: TimeZone, now: Date = Date()) -> [AvLine] {
        var lines: [AvLine] = []
        let zone = try? NSRegularExpression(pattern: #"^[A-Z][A-Z .'&\-/]+ [A-Z]{2}$"#)
        let head = try? NSRegularExpression(pattern: #"^(AIRMET|SIGMET|CONVECTIVE SIGMET)\b(.*?)(?:VALID UNTIL (\d{2})(\d{2})(\d{2}))?$"#)
        for l in raw.components(separatedBy: .newlines) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t == "." || t == "000" || t.allSatisfy({ $0 == "=" }) { continue }
            if t.range(of: #"^[A-Z]{4}\d{2} [A-Z]{4} \d{6}$"#, options: .regularExpression) != nil { continue }      // WMO header
            if t.range(of: #"^[A-Z0-9]{3,4} ?$"#, options: .regularExpression) != nil, t.count <= 4 { continue }      // bulletin id like WA9O
            if t.range(of: #"^(?:=)?[A-Z]{4} WA \d{6}$"#, options: .regularExpression) != nil || t.hasPrefix("=") && t.contains(" WA ") { continue }
            if let h = head?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) {
                func g(_ i: Int) -> String { Range(h.range(at: i), in: t).map { String(t[$0]) } ?? "" }
                let rest = g(2).trimmingCharacters(in: .whitespaces)
                var title = cap(expand(g(1).lowercased().capitalized == "Airmet" ? "AIRMET" : g(1), tz: tz, now: now))
                var dflt = rest
                if dflt.hasPrefix("FOR ") { dflt = String(dflt.dropFirst(4)) }
                let name = dflt.split(separator: " ").first.map(String.init) ?? ""
                if ["SIERRA", "TANGO", "ZULU"].contains(name) { title += " " + name.capitalized; dflt = String(dflt.dropFirst(name.count)).trimmingCharacters(in: .whitespaces); if dflt.hasPrefix("FOR ") { dflt = String(dflt.dropFirst(4)) } }
                if !dflt.isEmpty { title += ": " + expand(dflt, tz: tz, now: now) }
                lines.append(.init(kind: .heading, text: title))
                if !g(3).isEmpty, let d = Int(g(3)), let hh = Int(g(4)), let mm = Int(g(5)) { lines.append(.init(kind: .text, text: "Valid until \(when(d, hh, mm, tz: tz, now: now)).")) }
                continue
            }
            if t.range(of: #"^\.{2,}.*\.{2,}$"#, options: .regularExpression) != nil || (zone?.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil && !t.contains(".")) {
                let z = t.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if let sp = z.lastIndex(of: " "), z[z.index(after: sp)...].count == 2 {
                    lines.append(.init(kind: .zone, text: expand(String(z[..<sp]), tz: tz, now: now).capitalized + " (zone " + z[z.index(after: sp)...] + ")"))
                } else { lines.append(.init(kind: .zone, text: z.capitalized)) }
                continue
            }
            lines.append(.init(kind: .text, text: sentences(expand(t.lowercased() == t ? t.uppercased() : t, tz: tz, now: now))))
        }
        return lines
    }
}
