import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct RemoteConfigTemplateTests {
    private func template() throws -> RemoteConfigTemplate {
        try RemoteConfigTemplate(raw: JSONValue.parse(Fixture.data("remote_config_template")), etag: "etag-1")
    }

    private func param(_ t: RemoteConfigTemplate, _ key: String) -> RemoteConfigParameter? {
        t.parameters.first { $0.key == key }
    }

    @Test func parsesParametersConditionsAndVersion() throws {
        let t = try template()
        #expect(t.etag == "etag-1")
        #expect(t.conditions.map(\.name) == ["ios_beta", "ten_percent"])
        #expect(t.conditions.first?.tagColor == "BLUE")
        for key in ["show_new_paywall", "max_items", "theme", "welcome_copy", "experiment_param", "personalized_param", "onboarding_variant"] {
            #expect(param(t, key) != nil, "missing \(key)")
        }
        #expect(param(t, "show_new_paywall")?.valueType == .boolean)
        #expect(param(t, "max_items")?.defaultValue == .inAppDefault)
        #expect(param(t, "onboarding_variant")?.group == "Onboarding")
        #expect(param(t, "onboarding_variant")?.conditionalValues.first { $0.condition == "ten_percent" }?.value == .managed(.rollout))
        #expect(param(t, "experiment_param")?.defaultValue == .managed(.experiment))
        #expect(param(t, "personalized_param")?.defaultValue == .managed(.personalization))
        #expect(t.parameters.first?.group == "Onboarding")
        #expect(t.version?.number == "42")
        #expect(t.version?.updateUserEmail == "dev@example.com")
        #expect(t.version?.updateTime == ISO8601DateFormatter().date(from: "2026-11-20T10:00:00Z"))
    }

    @Test func unknownConditionSortsLast() throws {
        let t = try template()
        #expect(param(t, "welcome_copy")?.conditionalValues.map(\.condition) == ["ios_beta", "gone_condition"])
    }

    @Test func applyingChangesOnlyTargetedValues() throws {
        let t = try template()
        let out = t.applying([
            RemoteConfigSlot(parameterKey: "show_new_paywall", condition: nil): .value("true"),
            RemoteConfigSlot(parameterKey: "max_items", condition: nil): .value("5"),
        ])
        #expect(out.value(at: ["parameters", "show_new_paywall", "defaultValue"]) == .object(["value": .string("true")]))
        #expect(out.value(at: ["parameters", "max_items", "defaultValue"]) == .object(["value": .string("5")]))
        func stripped(_ v: JSONValue) -> JSONValue {
            v.setting(["parameters", "show_new_paywall", "defaultValue"], to: .null)
                .setting(["parameters", "max_items", "defaultValue"], to: .null)
        }
        #expect(stripped(out) == stripped(t.raw))
        #expect(out != t.raw)
    }

    @Test func valueWithUnknownSiblingKeyIsNotEditable() throws {
        let raw = try JSONValue.parse(Data(#"{"parameters":{"p":{"defaultValue":{"value":"x","futureKey":1}}}}"#.utf8))
        let t = try RemoteConfigTemplate(raw: raw, etag: nil)
        #expect(t.parameters.first?.defaultValue == nil)
        let slot = RemoteConfigSlot(parameterKey: "p", condition: nil)
        #expect(t.applying([slot: .value("y")]) == raw)
    }

    @Test func editsGroupedParameterInPlace() throws {
        let t = try template()
        let out = t.applying([RemoteConfigSlot(parameterKey: "onboarding_variant", condition: nil): .value("B")])
        #expect(out.value(at: ["parameterGroups", "Onboarding", "parameters", "onboarding_variant", "defaultValue"]) == .object(["value": .string("B")]))
        #expect(out.value(at: ["parameters", "onboarding_variant"]) == nil)
    }

    @Test func editsConditionalValue() throws {
        let t = try template()
        let out = t.applying([RemoteConfigSlot(parameterKey: "show_new_paywall", condition: "ios_beta"): .value("false")])
        #expect(out.value(at: ["parameters", "show_new_paywall", "conditionalValues", "ios_beta"]) == .object(["value": .string("false")]))
    }

    @Test func managedValuesAreNeverWritten() throws {
        let t = try template()
        let out = t.applying([
            RemoteConfigSlot(parameterKey: "onboarding_variant", condition: "ten_percent"): .value("x"),
            RemoteConfigSlot(parameterKey: "experiment_param", condition: nil): .value("x"),
            RemoteConfigSlot(parameterKey: "missing", condition: nil): .value("x"),
        ])
        #expect(out == t.raw)
    }

    @Test func switchToInAppDefault() throws {
        let t = try template()
        let out = t.applying([RemoteConfigSlot(parameterKey: "show_new_paywall", condition: nil): .inAppDefault])
        #expect(out.value(at: ["parameters", "show_new_paywall", "defaultValue"]) == .object(["useInAppDefault": .bool(true)]))
    }

    @Test func numbersRoundTripExactly() throws {
        let again = try JSONValue.parse(JSONValue.parse(Fixture.data("remote_config_template")).encoded())
        #expect(again.value(at: ["futureField", "big"]) == .integer(9007199254740993))
        let x = again.value(at: ["futureField", "x"])
        #expect(x == .integer(1) || x == .double(1))
    }

    @Test func rejectsNonObjectTemplate() {
        #expect(throws: GoogleAPIError.self) { try RemoteConfigTemplate(raw: .array([]), etag: nil) }
        #expect(RemoteConfigTemplate.empty.raw == .object([:]))
    }

    @Test(arguments: [
        (RemoteConfigValueType.boolean, "true", true), (.boolean, "false", true), (.boolean, "True", false), (.boolean, "1", false),
        (.number, "3", true), (.number, "-2.5", true), (.number, " 4 ", true), (.number, "abc", false), (.number, "", false),
        (.number, "nan", false), (.number, "inf", false), (.number, "infinity", false), (.number, "0x10", false),
        (.json, "{\"a\":1}", true), (.json, "[1]", true), (.json, "\"s\"", true), (.json, "{a:1}", false),
        (.string, "anything", true),
    ])
    func valueTypeValidation(type: RemoteConfigValueType, text: String, expected: Bool) {
        #expect(type.accepts(text) == expected)
    }

    @Test func managerLabels() {
        #expect(RemoteConfigManager.rollout.label == "Managed by a rollout")
        #expect(RemoteConfigManager.personalization.label == "Managed by Personalization")
        #expect(RemoteConfigManager.experiment.label == "Managed by an A/B test")
    }
}
