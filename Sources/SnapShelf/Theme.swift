import SwiftUI

/// Retro sunset accents on an otherwise standard Mac layout.
enum Theme {
    static let yellow = Color(red: 1.0, green: 0.82, blue: 0.25)
    static let orange = Color(red: 1.0, green: 0.54, blue: 0.24)
    static let coral = Color(red: 1.0, green: 0.31, blue: 0.43)
    static let magenta = Color(red: 0.78, green: 0.17, blue: 0.84)

    static let sunset = LinearGradient(colors: [yellow, orange, coral, magenta], startPoint: .leading, endPoint: .trailing)
}
