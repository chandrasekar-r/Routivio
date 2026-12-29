import Foundation
import Vision

guard CommandLine.arguments.count >= 3 else {
    fatalError("Usage: DesignScreenOCR screenshot.png expected-text [expected-text...]")
}

func normalized(_ text: String) -> String {
    text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        .filter { !$0.isEmpty }.joined(separator: " ")
}

let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["en-US"]
try VNImageRequestHandler(url: URL(fileURLWithPath: CommandLine.arguments[1])).perform([request])
let recognized = normalized((request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " "))
let required = CommandLine.arguments.dropFirst(2)
let missing = required.filter { !recognized.contains(normalized($0)) }
if !missing.isEmpty {
    print("Missing expected visible labels: \(missing.joined(separator: ", "))")
    print("Recognized text: \(recognized)")
    exit(1)
}
print("PASS: \(required.joined(separator: " · "))")
