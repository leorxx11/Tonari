import Foundation
import Testing
@testable import TonariCore

struct AccountProfileTests {
    private static func json(_ text: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
    }

    @Test func baiduShowsTheNetdiskNameAndMembership() {
        let user = Self.json(#"""
        {"avatar_url": "https://himg.bdimg.com/sys/portrait/item/a.jpg", "baidu_name": "account", "errmsg": "succ", "errno": 0,
         "netdisk_name": "网盘昵称", "request_id": "1", "uk": 1, "vip_type": 2}
        """#)
        let quota = Self.json(#"{"errno": 0, "expire": false, "free": 0, "total": 16492674416640, "used": 997061206547}"#)
        #expect(BaiduClient.profile(user: user, quota: quota) == AccountProfile(
            name: "网盘昵称", detail: "超级会员", avatar: URL(string: "https://himg.bdimg.com/sys/portrait/item/a.jpg"),
            storage: .init(used: 997_061_206_547, total: 16_492_674_416_640)
        ))
        var plain = user
        plain["vip_type"] = 0
        #expect(BaiduClient.profile(user: plain, quota: quota).detail == "普通用户")
    }

    @Test func googleQuotaMayBeUnlimited() {
        let profile = GDriveClient.profile(Self.json(#"""
        {"user": {"displayName": "Example User", "emailAddress": "user@example.com", "photoLink": "https://lh3.googleusercontent.com/a/x=s64"},
         "storageQuota": {"limit": "2199023255552", "usage": "44270569062"}}
        """#))
        #expect(profile == AccountProfile(
            name: "Example User", detail: "user@example.com", avatar: URL(string: "https://lh3.googleusercontent.com/a/x=s64"),
            storage: .init(used: 44_270_569_062, total: 2_199_023_255_552)
        ))
        let unlimited = GDriveClient.profile(Self.json(#"""
        {"user": {"displayName": "Example User", "emailAddress": "user@example.com"}, "storageQuota": {"usage": "10"}}
        """#))
        #expect(unlimited.avatar == nil && unlimited.storage == .init(used: 10, total: nil))
    }

    @Test func dlsiteKnowsTheAccountByItsLoginId() async throws {
        let signedIn = DLsiteWishlist(cookie: "x=1") { request in
            #expect(request.url?.path() == "/maniax/load/member/status")
            let body = #"{"data":{"loginStatus":1,"loginId":"user@example.com","customerId":"SFT1","point":0,"cart":[]}}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        #expect(try await signedIn.loginId() == "user@example.com")

        let lapsed = DLsiteWishlist(cookie: "x=1") { request in
            (Data(#"{"data":{"loginStatus":1,"loginId":null,"customerId":null}}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        await #expect(throws: DLsiteWishlist.Failure.expired) { try await lapsed.loginId() }
    }
}
