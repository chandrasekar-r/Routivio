import ActivityKit
import Foundation

struct RideActivity: ActivityAttributes {
    let line: String
    let direction: String

    struct ContentState: Codable, Hashable {
        let nextStop: String?
        let delay: Int?
        let exitStop: String?
        let stopsUntilExit: Int?
    }

}
