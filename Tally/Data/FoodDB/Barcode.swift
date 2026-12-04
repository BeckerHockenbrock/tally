import Foundation

/// Barcode helpers. The branded pack stores UPCs as digits without leading zeros, so UPC-A "012345678905",
/// EAN-13 "0012345678905" and GTIN-14 "00012345678905" are the same key.
enum Barcode {
    static func normalized(_ code: String) -> String? {
        let digits = String(code.filter(\.isASCII).filter(\.isNumber).drop { $0 == "0" })
        return (6...14).contains(digits.count) ? digits : nil
    }

    /// Keys to try for a scanned code: itself, plus the UPC-A form of a short UPC-E code ("04252614" → "042100005264").
    static func lookupKeys(_ code: String) -> [String] {
        let digits = code.filter(\.isNumber)
        var keys = [digits]
        if let expanded = upcEToUPCA(digits) { keys.append(expanded) }
        var seen = Set<String>()
        return keys.compactMap(normalized).filter { seen.insert($0).inserted }
    }

    /// UPC-E (8 digits: number system, 6 data digits, check digit) expanded to UPC-A (12 digits).
    static func upcEToUPCA(_ code: String) -> String? {
        let d = Array(code)
        guard d.count == 8, d[0] == "0" || d[0] == "1", d.allSatisfy(\.isNumber) else { return nil }
        let x = d[1...6].map(String.init)
        let body: String
        switch x[5] {
        case "0", "1", "2": body = x[0] + x[1] + x[5] + "0000" + x[2] + x[3] + x[4]
        case "3": body = x[0] + x[1] + x[2] + "00000" + x[3] + x[4]
        case "4": body = x[0] + x[1] + x[2] + x[3] + "00000" + x[4]
        default: body = x[0] + x[1] + x[2] + x[3] + x[4] + "0000" + x[5]
        }
        return String(d[0]) + body + String(d[7])
    }
}
