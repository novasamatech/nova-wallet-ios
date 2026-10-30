// Analytics capture kit, core. Records EVENT and NAV lines and prints the capture stream.
// Wireframe doubles call `CaptureRecorder.nav("<method> key=value …")` for every child navigation
// that carries analytics values. bin/run.sh keeps only the lines printed with the marker below.

import Foundation
import NovaAnalytics
@testable import novawallet

final class CaptureRecorder {
    static var current: CaptureRecorder?

    private var lines: [String] = []

    static func nav(_ text: String) {
        current?.append("NAV \(text)")
    }

    func append(_ line: String) {
        lines.append(line)
    }

    func drain() -> [String] {
        defer { lines = [] }
        return lines
    }
}

enum CaptureOutput {
    static let marker = "[analytics-capture] "

    static func emit(_ line: String) {
        print(marker + line)
        fflush(stdout)
    }
}

enum CaptureEventFormatter {
    static func line(for event: AnalyticsEvent) -> String {
        let properties = Dictionary(uniqueKeysWithValues: event.properties.map { ($0.key.rawValue, $0.value) })

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        let json = (try? encoder.encode(properties)).flatMap { String(data: $0, encoding: .utf8) } ?? "<unencodable>"

        return "EVENT \(event.name.rawValue) \(json)"
    }
}

enum CaptureDescribe {
    static func rational(_ value: BigRational?) -> String {
        value.map { "\($0.numerator)/\($0.denominator)" } ?? "none"
    }

    static func value<T>(_ value: T?) -> String {
        value.map { String(describing: $0) } ?? "none"
    }
}
