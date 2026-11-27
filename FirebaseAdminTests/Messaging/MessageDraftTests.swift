import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct MessageDraftTests {
    private func message(_ d: MessageDraft, validateOnly: Bool = false) throws -> (root: [String: Any], message: [String: Any]) {
        let j = try JSONSerialization.jsonObject(with: d.requestBody(validateOnly: validateOnly)) as! [String: Any]
        return (j, j["message"] as! [String: Any])
    }

    @Test func topicBodyShape() throws {
        var d = MessageDraft(target: .topic("/topics/news")); d.title = "T"; d.body = "B"; d.iosBadge = 3; d.iosContentAvailable = true; d.androidChannelID = "c"
        d.data = [.init(key: "k", value: "v")]
        let j = try JSONSerialization.jsonObject(with: d.requestBody(validateOnly: true)) as! [String: Any]
        let m = j["message"] as! [String: Any]
        #expect(j["validate_only"] as? Bool == true); #expect(m["topic"] as? String == "news")
        #expect(((m["apns"] as! [String: Any])["payload"] as! [String: Any])["aps"] as? NSDictionary == ["sound": "default", "badge": 3, "content-available": 1])
        #expect((m["android"] as! [String: Any])["priority"] as? String == "HIGH"); #expect(m["data"] as? [String: String] == ["k": "v"])
        #expect(((m["android"] as! [String: Any])["notification"] as! [String: Any])["channel_id"] as? String == "c")
        #expect((m["notification"] as! [String: Any])["title"] as? String == "T")
    }

    @Test func emptyPartsOmitted() throws {
        var d = MessageDraft(target: .token("tok")); d.title = "Only"
        d.iosSound = false; d.androidHighPriority = false
        let (root, m) = try message(d)
        #expect(root["validate_only"] == nil)
        #expect(m["token"] as? String == "tok")
        #expect(m["data"] == nil)
        let n = m["notification"] as! [String: Any]
        #expect(n["image"] == nil); #expect(n["body"] == nil); #expect(n["title"] as? String == "Only")
        #expect(m["apns"] == nil); #expect(m["android"] == nil)
        let d2 = MessageDraft(target: .token("tok"))
        var d3 = d2; d3.title = "x"
        let (_, m3) = try message(d3)
        #expect((m3["android"] as! [String: Any])["notification"] == nil)
        #expect(((m3["apns"] as! [String: Any])["payload"] as! [String: Any])["aps"] as? NSDictionary == ["sound": "default"])
    }

    @Test func conditionTargetAndImage() throws {
        var d = MessageDraft(target: .condition("'a' in topics")); d.body = "B"; d.imageURL = "https://i/x.png"
        let (_, m) = try message(d)
        #expect(m["condition"] as? String == "'a' in topics")
        #expect((m["notification"] as! [String: Any])["image"] as? String == "https://i/x.png")
    }

    @Test func problems() {
        #expect(MessageDraft(target: .topic("bad topic!")).problems().contains(.invalidTopicName))
        #expect(MessageDraft(target: .token("")).problems().contains(.emptyTarget))
        var d = MessageDraft(target: .token("t")); #expect(d.problems() == [.emptyContent])
        d.title = "x"; d.data = [.init(key: "google.x", value: "1"), .init(key: "a", value: "1"), .init(key: "a", value: "2")]
        #expect(d.problems() == [.reservedDataKey("google.x"), .duplicateDataKey("a")])
    }

    @Test func imageMustBeHTTPS() {
        var d = MessageDraft(target: .token("t")); d.title = "x"
        d.imageURL = "http://i/x.png"; #expect(d.problems() == [.invalidImageURL])
        d.imageURL = "https://i/x.png"; #expect(d.problems().isEmpty)
    }

    @Test func topicNameRules() {
        var d = MessageDraft(target: .topic("/topics/news-1.a~b%")); d.title = "x"
        #expect(d.problems().isEmpty)
        d.target = .topic("a_b"); #expect(d.problems().isEmpty)
        d.target = .topic("/topics/"); #expect(d.problems().contains(.emptyTarget))
        d.target = .topic(String(repeating: "a", count: 901)); #expect(d.problems().contains(.invalidTopicName))
    }

    @Test func reservedKeysAndEmptyKeysIgnored() {
        var d = MessageDraft(target: .token("t"))
        d.data = [.init(key: "from", value: "1"), .init(key: "notification", value: "1"), .init(key: "message_type", value: "1"), .init(key: "gcm.a", value: "1"), .init(key: "", value: "ignored")]
        #expect(d.problems() == [.reservedDataKey("from"), .reservedDataKey("notification"), .reservedDataKey("message_type"), .reservedDataKey("gcm.a")])
        d.data = [.init(key: "", value: "v")]
        #expect(d.problems() == [.emptyContent])
    }

    @Test func topicValueStripsPrefix() {
        #expect(MessageTarget.topic("/topics/news").value == "news")
        #expect(MessageTarget.topic("news").isBroadcast)
        #expect(MessageTarget.condition("x").isBroadcast)
        #expect(!MessageTarget.token("x").isBroadcast)
    }
}
