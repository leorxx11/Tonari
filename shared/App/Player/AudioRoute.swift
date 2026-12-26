/// Where audio is going, shown the way Apple Music labels its AirPlay button.
struct AudioRoute: Equatable {
    /// Nil while playing through the device itself.
    let name: String?
    let symbol: String
}
