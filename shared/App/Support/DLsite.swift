import Foundation

enum DLsite {
    static func workURL(_ productId: String) -> URL {
        URL(string: "https://www.dlsite.com/maniax/work/=/product_id/\(productId).html/?locale=zh_CN")!
    }
}
