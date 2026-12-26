import Foundation
import GRDB

/// The site a work's metadata comes from. A source records the one picked
/// when it was imported; a work's own is told by its id's format.
public enum Catalog: String, Codable, Sendable, CaseIterable, DatabaseValueConvertible {
    case dlsite, fanza

    /// `RJ` + digits is DLsite; anything else is a FANZA 番号.
    public static func of(_ productId: String) -> Catalog {
        productId.wholeMatch(of: /RJ\d+/) != nil ? .dlsite : .fanza
    }

    /// The work id a folder name carries.
    public func extractId(_ name: String) -> String? {
        switch self {
        case .dlsite: RJID.extract(name)
        case .fanza: FanzaNumber.extract(name)
        }
    }

    /// The id a folder name carries for either catalog, RJ first.
    public static func anyId(_ name: String) -> String? {
        RJID.extract(name) ?? FanzaNumber.extract(name)
    }

    public var label: String {
        switch self {
        case .dlsite: "DLsite"
        case .fanza: "FANZA"
        }
    }

    /// Bump when this catalog's parser or server schema gains or changes fields,
    /// so enriched works with a lower `metadata_version` are offered for upgrade.
    public var metadataVersion: Int {
        switch self {
        case .dlsite: 1
        case .fanza: 1
        }
    }
}

extension QueryInterfaceRequest<Work> {
    /// Works of `catalog`, told apart by id as `Catalog.of` does: a 番号's
    /// letters are followed by its hyphen, never by a digit.
    public func filter(catalog: Catalog) -> Self {
        filter(sql: "product_id \(catalog == .dlsite ? "" : "NOT ")GLOB 'RJ[0-9]*'")
    }
}

public enum FanzaNumber {
    /// First 番号 in `text` with an uppercased prefix and its digits as
    /// written (`ssis-001` → `SSIS-001`, `3DSVR-0001`, `300MIUM-001`). The
    /// hyphen is required, or `hhd800.com@SSIS-001` would yield `HHD800`, and
    /// no letter or digit may touch either end.
    public static func extract(_ text: String) -> String? {
        text.firstMatch(of: /(?:^|[^A-Za-z0-9])(\d{0,3}[A-Za-z]{2,6})-(\d{3,5})(?![A-Za-z0-9])/)
            .map { "\($0.1.uppercased())-\($0.2)" }
    }

    /// Whether FANZA's 品番 `code` is `number` itself rather than a variant
    /// such as START-023-V; FANZA may pad the digits (START-0190).
    public static func isExact(_ code: String, of number: String) -> Bool {
        let pattern = /(\d{0,3}[A-Za-z]{2,6})-(\d{3,5})/
        guard let a = code.wholeMatch(of: pattern), let b = number.wholeMatch(of: pattern) else { return false }
        return a.1.uppercased() == b.1.uppercased() && Int(a.2) == Int(b.2)
    }
}
