import Foundation

/// Mac TCP host — updated by build.sh from `ipconfig getifaddr en0`.
enum NetworkEndpoints {
    static let host = "192.168.0.17"
    static let videoPort: UInt16 = 9876
}
