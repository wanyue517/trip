import Foundation

struct PlanningEventParser {
    private var line = [UInt8]()
    private var data = [String]()
    private var dataSize = 0
    private var sequence: Int?
    private let decoder = JSONDecoder()

    mutating func consume(_ byte: UInt8) throws -> PlanningJob? {
        if byte != 10 {
            guard line.count < 65_536 else { throw APIClientError.invalidResponse }
            line.append(byte)
            return nil
        }

        if line.last == 13 { line.removeLast() }
        guard let text = String(bytes: line, encoding: .utf8) else { throw APIClientError.invalidResponse }
        line.removeAll(keepingCapacity: true)
        if text.isEmpty {
            defer {
                sequence = nil
                data.removeAll(keepingCapacity: true)
                dataSize = 0
            }
            guard !data.isEmpty, let sequence else { return nil }
            let decoded = try decoder.decode(PlanningJob.self, from: Data(data.joined(separator: "\n").utf8))
            guard decoded.lastSeq == sequence else { throw APIClientError.invalidResponse }
            return decoded
        }

        guard !text.hasPrefix(":") else { return nil }
        let colon = text.firstIndex(of: ":") ?? text.endIndex
        let field = text[..<colon]
        var value = colon == text.endIndex ? text[text.endIndex...] : text[text.index(after: colon)...]
        if value.first == " " { value = value.dropFirst() }
        switch field {
        case "id":
            sequence = Int(value)
        case "data":
            dataSize += value.utf8.count + 1
            guard dataSize <= 65_536 else { throw APIClientError.invalidResponse }
            data.append(String(value))
        default:
            break
        }
        return nil
    }
}
