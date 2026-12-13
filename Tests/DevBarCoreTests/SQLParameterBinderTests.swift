import Foundation
import Testing
@testable import DevBarCore

@Test func sqlParameterBinderSubstitutesPositionalDollarAndQuestionPlaceholders() {
    let jsonMessage = #"{"sql":"SELECT * FROM orders WHERE user_id = $1 AND status = $2 AND note = '$1'","params":[42,"paid's"]}"#
    let bound = SQLParameterBinder.bind(
        sql: "SELECT * FROM orders WHERE user_id = $1 AND status = $2 AND note = '$1'",
        inJSONMessage: jsonMessage,
        keyPath: "sql"
    )
    #expect(bound != nil)
    #expect(bound?.rawSQL == "SELECT * FROM orders WHERE user_id = 42 AND status = 'paid''s' AND note = '$1'")
    #expect(bound?.formattedSQL.contains("WHERE user_id = 42") == true)
    #expect(bound?.formattedSQL.contains("AND status = 'paid''s'") == true)

    let questionMessage = #"{"query":"INSERT INTO items (name, active, deleted_at, meta) VALUES (?, ?, ?, ?)","bindings":["widget",true,null,{"k":1}]}"#
    let qBound = SQLParameterBinder.bind(
        sql: "INSERT INTO items (name, active, deleted_at, meta) VALUES (?, ?, ?, ?)",
        inJSONMessage: questionMessage,
        keyPath: "query"
    )
    #expect(qBound?.rawSQL == #"INSERT INTO items (name, active, deleted_at, meta) VALUES ('widget', TRUE, NULL, '{"k":1}')"#)
}

@Test func sqlParameterBinderSupportsNamedParamsCommentsCastsAndParentBindings() {
    let sql = "SELECT id::int FROM users WHERE org_id = :orgId AND role = @role AND active = $active -- ignore :orgId"
    let jsonMessage = #"{"meta":{"sql":"\#(sql)"},"bindParams":{"orgId":7,"role":"admin","active":false}}"#
    let bound = SQLParameterBinder.bind(
        sql: sql,
        inJSONMessage: jsonMessage,
        keyPath: "meta.sql"
    )
    #expect(bound != nil)
    #expect(bound?.rawSQL == "SELECT id::int FROM users WHERE org_id = 7 AND role = 'admin' AND active = FALSE -- ignore :orgId")

    // Inline log pattern
    let inlineMessage = #"Executed SQL: SELECT * FROM jobs WHERE id = ? AND state = ? bindings=[99, 'running']"#
    let inlineBound = SQLParameterBinder.bindInline(
        sql: "SELECT * FROM jobs WHERE id = ? AND state = ?",
        inMessage: inlineMessage
    )
    #expect(inlineBound?.rawSQL == "SELECT * FROM jobs WHERE id = 99 AND state = 'running'")
}

@Test func sqlParameterBinderReturnsNilWhenBindingsMissingOrMismatched() {
    // Missing bindings
    #expect(SQLParameterBinder.bind(
        sql: "SELECT * FROM users WHERE id = $1",
        inJSONMessage: #"{"sql":"SELECT * FROM users WHERE id = $1"}"#,
        keyPath: "sql"
    ) == nil)

    // Mismatched placeholder count
    #expect(SQLParameterBinder.bind(
        sql: "SELECT * FROM users WHERE id = ? AND org = ?",
        inJSONMessage: #"{"sql":"SELECT * FROM users WHERE id = ? AND org = ?","params":[1]}"#,
        keyPath: "sql"
    ) == nil)

    // Missing named binding
    #expect(SQLParameterBinder.bind(
        sql: "SELECT * FROM users WHERE id = :userId",
        inJSONMessage: #"{"sql":"SELECT * FROM users WHERE id = :userId","params":{"other":1}}"#,
        keyPath: "sql"
    ) == nil)

    // No placeholders
    #expect(SQLParameterBinder.bind(
        sql: "SELECT * FROM users",
        inJSONMessage: #"{"sql":"SELECT * FROM users","params":[1]}"#,
        keyPath: "sql"
    ) == nil)
}
