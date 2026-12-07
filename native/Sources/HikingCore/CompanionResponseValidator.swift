import Foundation

/// Basic factual guard, not a guarantee that generated language is correct.
public enum CompanionResponseValidator {
    public static func accepts(_ text: String, state: CompanionState) -> Bool {
        guard !text.isEmpty, text.count <= 1500 else { return false }
        let question = (state.question ?? "").lowercased()
        if (question.contains("심박") || question.contains("bpm")) && state.heartRate == nil { return false }
        if (question.contains("고도") || question.contains("해발")) && state.sensor?.coordinate.elevation == nil { return false }
        if (question.contains("걸음") || question.contains("몇 보")) && state.steps == nil { return false }
        if (question.contains("거리") || question.contains("얼마나 남")) && state.navigation.remainingMeters == nil { return false }
        // Personal ETA is unimplemented; preserve the explicit reference-time explanation.
        if question.contains("시간") || question.contains("몇 분") { return false }
        var values: [Double] = [state.heartRate, state.steps.map(Double.init), state.sensor?.coordinate.elevation,
                                state.navigation.remainingMeters, state.navigation.remainingMeters.map { $0/1000 }].compactMap { $0 }
        values += values.map { $0.rounded() }
        let regex = try! NSRegularExpression(pattern: #"[-+]?\d+(?:[.,]\d+)?"#)
        let range = NSRange(text.startIndex..., in: text)
        for match in regex.matches(in: text, range: range) {
            guard let span = Range(match.range, in: text), let number = Double(text[span].replacingOccurrences(of: ",", with: "")),
                  values.contains(where: { abs($0-number) <= 0.005 }) else { return false }
        }
        return true
    }
}
