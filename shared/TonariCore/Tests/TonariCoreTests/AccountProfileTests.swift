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
}
