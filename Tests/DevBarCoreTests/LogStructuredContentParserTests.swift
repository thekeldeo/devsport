import Foundation
import Testing
@testable import DevBarCore

@Test func structuredContentParserDetectsAndFormatsFullAndEmbeddedJSON() {
    let fullObject = #"{"z":true,"a":{"id":42,"name":"devbar"},"items":[1,2]}"#
    let parsedFull = LogStructuredContentParser.parse(fullObject)
    #expect(parsedFull?.kind == .json)
    #expect(parsedFull?.rawPayload == fullObject)
    #expect(parsedFull?.formattedPayload.contains("\n") == true)
    #expect(parsedFull?.formattedPayload.contains("\"a\" : {") == true)
    #expect(parsedFull?.tokens.contains(where: { $0.kind == .key && $0.text == "\"z\"" }) == true)
    #expect(parsedFull?.tokens.contains(where: { $0.kind == .booleanNull && $0.text == "true" }) == true)
    #expect(parsedFull?.tokens.contains(where: { $0.kind == .number && $0.text == "42" }) == true)
    #expect(parsedFull?.tokens.contains(where: { $0.kind == .string && $0.text == "\"devbar\"" }) == true)

    let embeddedObject = #"INFO [api] payload={"user":{"id":1,"tags":["a","b"]}} duration=12ms"#
    let parsedEmbedded = LogStructuredContentParser.parse(embeddedObject)
    #expect(parsedEmbedded?.kind == .json)
    #expect(parsedEmbedded?.rawPayload == #"{"user":{"id":1,"tags":["a","b"]}}"#)
    #expect(parsedEmbedded?.formattedPayload.contains("\"id\" : 1") == true)

    let embeddedArray = #"[worker] batch=[{"ok":false},{"count":null}]"#
    let parsedArray = LogStructuredContentParser.parse(embeddedArray)
    #expect(parsedArray?.kind == .json)
    #expect(parsedArray?.rawPayload == #"[{"ok":false},{"count":null}]"#)
    #expect(parsedArray?.tokens.contains(where: { $0.kind == .booleanNull && $0.text == "false" }) == true)
    #expect(parsedArray?.tokens.contains(where: { $0.kind == .booleanNull && $0.text == "null" }) == true)
}

@Test func structuredContentParserIgnoresInvalidJSONLikeText() {
    #expect(LogStructuredContentParser.parse("[2026-12-09] [info] server listening on :3000") == nil)
    #expect(LogStructuredContentParser.parse("error parsing {not valid json} in config") == nil)
    #expect(LogStructuredContentParser.parse(#"partial {"a": 1"#) == nil)
}

@Test func structuredContentParserDetectsAndFormatsAllSQLStatementKinds() {
    let selectLine = "DEBUG Executed: SELECT id, name FROM users LEFT JOIN orgs ON users.org_id = orgs.id WHERE active = true AND org_id = 42 ORDER BY name LIMIT 10"
    let parsedSelect = LogStructuredContentParser.parse(selectLine)
    #expect(parsedSelect?.kind == .sql)
    #expect(parsedSelect?.rawPayload.hasPrefix("SELECT id, name FROM users") == true)
    #expect(parsedSelect?.formattedPayload.contains("\nFROM users") == true)
    #expect(parsedSelect?.formattedPayload.contains("\nWHERE active = true") == true)
    #expect(parsedSelect?.formattedPayload.contains("\n  AND org_id = 42") == true)
    #expect(parsedSelect?.formattedPayload.contains("\nORDER BY name") == true)
    #expect(parsedSelect?.tokens.contains(where: { $0.kind == .keyword && $0.text == "SELECT" }) == true)
    #expect(parsedSelect?.tokens.contains(where: { $0.kind == .booleanNull && $0.text == "true" }) == true)
    #expect(parsedSelect?.tokens.contains(where: { $0.kind == .number && $0.text == "42" }) == true)

    let insertLine = "INSERT INTO audit_logs (actor, action) VALUES ('admin', 'login')"
    let parsedInsert = LogStructuredContentParser.parse(insertLine)
    #expect(parsedInsert?.kind == .sql)
    #expect(parsedInsert?.formattedPayload.contains("\nVALUES") == true)
    #expect(parsedInsert?.tokens.contains(where: { $0.kind == .string && $0.text == "'admin'" }) == true)

    let updateLine = "UPDATE sessions SET revoked_at = NULL WHERE user_id = 7"
    let parsedUpdate = LogStructuredContentParser.parse(updateLine)
    #expect(parsedUpdate?.kind == .sql)
    #expect(parsedUpdate?.formattedPayload.contains("\nSET revoked_at = NULL") == true)

    let deleteLine = "DELETE FROM temp_tokens WHERE expires_at < '2026-01-01'"
    let parsedDelete = LogStructuredContentParser.parse(deleteLine)
    #expect(parsedDelete?.kind == .sql)
    #expect(parsedDelete?.formattedPayload.contains("\nWHERE") == true)

    let withLine = "WITH active_users AS (SELECT id FROM users WHERE active = true) SELECT id FROM active_users"
    #expect(LogStructuredContentParser.parse(withLine)?.kind == .sql)

    let createLine = "CREATE TABLE migrations (id INT PRIMARY KEY, name TEXT)"
    #expect(LogStructuredContentParser.parse(createLine)?.kind == .sql)

    let alterLine = "ALTER TABLE users ADD COLUMN role TEXT"
    #expect(LogStructuredContentParser.parse(alterLine)?.kind == .sql)

    let dropLine = "DROP INDEX idx_users_email"
    #expect(LogStructuredContentParser.parse(dropLine)?.kind == .sql)
}

@Test func structuredContentParserRejectsSQLProseFalsePositives() {
    let proseLines = [
        "Please select an option from the menu to continue",
        "You should update your profile settings before saving",
        "Unable to delete the file from the temporary folder",
        "Create a new project directory in your workspace",
        "With this change as expected, startup completed cleanly",
        "Alter the timeout value in config if requests drop",
        "Drop the connection when client disconnects"
    ]
    for line in proseLines {
        #expect(LogStructuredContentParser.parse(line) == nil, "Unexpected match for prose: \(line)")
    }
}
