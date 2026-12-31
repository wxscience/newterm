import Foundation

struct CommandResult: Equatable, Identifiable {
    let id: UUID
    let duration: TimeInterval
    let status: Int
    let interrupted: Bool
}

enum CommandEvent: Equatable {
    case start(sequence: Int)
    case finish(sequence: Int, duration: TimeInterval, status: Int, interrupted: Bool)

    init?(_ value: String, token: String) {
        let fields = value.split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false)
        guard fields.count >= 3, fields[0] == token, let sequence = Int(fields[1]), sequence > 0 else {
            return nil
        }
        switch fields[2] {
        case "start" where fields.count == 3:
            self = .start(sequence: sequence)
        case "finish" where fields.count == 6:
            guard let duration = TimeInterval(fields[3]), duration.isFinite, duration >= 0,
                let status = Int(fields[4]), (0...255).contains(status), fields[5] == "0" || fields[5] == "1"
            else { return nil }
            self = .finish(
                sequence: sequence, duration: duration, status: status, interrupted: fields[5] == "1")
        default:
            return nil
        }
    }
}
