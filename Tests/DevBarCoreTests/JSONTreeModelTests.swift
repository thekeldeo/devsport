import Foundation
import Testing
@testable import DevBarCore

@Test func jsonTreeBuilderConstructsHierarchyPathsCountsAndTypedValues() {
    let raw = #"{"response":{"items":[{"id":1,"active":true},{"id":2,"active":false},{"id":99,"meta":null}],"nested":"{\"ok\":1}"},"special-key":"hello"}"#

    let root = JSONTreeBuilder.build(from: raw, expandNestedJSON: true)
    #expect(root != nil)
    #expect(root?.jsonPath == "$")
    #expect(root?.kind == .object)
    #expect(root?.childCount == 2)

    let response = root?.children.first { $0.key == "response" }
    #expect(response?.jsonPath == "$.response")
    #expect(response?.displayValue == "{2 keys}")

    let items = response?.children.first { $0.key == "items" }
    #expect(items?.jsonPath == "$.response.items")
    #expect(items?.kind == .array)
    #expect(items?.displayValue == "[3 items]")

    let thirdItemID = items?.children[2].children.first { $0.key == "id" }
    #expect(thirdItemID?.jsonPath == "$.response.items[2].id")
    #expect(thirdItemID?.kind == .number)
    #expect(thirdItemID?.copyValue == "99")

    let activeTrue = items?.children[0].children.first { $0.key == "active" }
    #expect(activeTrue?.kind == .bool)
    #expect(activeTrue?.copyValue == "true")

    let nullNode = items?.children[2].children.first { $0.key == "meta" }
    #expect(nullNode?.kind == .null)
    #expect(nullNode?.copyValue == "null")

    let nestedNode = response?.children.first { $0.key == "nested" }
    #expect(nestedNode?.kind == .object)
    #expect(nestedNode?.children.first?.jsonPath == "$.response.nested.ok")

    let specialNode = root?.children.first { $0.key == "special-key" }
    #expect(specialNode?.jsonPath == #"$["special-key"]"#)
    #expect(specialNode?.copyValue == "hello")
    #expect(specialNode?.displayValue == "\"hello\"")

    // When expandNestedJSON is false, stringified JSON stays a string leaf
    let unexpanded = JSONTreeBuilder.build(from: raw, expandNestedJSON: false)
    let unexpandedNested = unexpanded?.children.first { $0.key == "response" }?.children.first { $0.key == "nested" }
    #expect(unexpandedNested?.kind == .string)
}
