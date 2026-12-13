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

@Test func structuredContentParserDetectsEmbeddedSQLInsideJSONLogString() {
    let sqlLogLine = #"[10:16:24.373] [stdout] [Default] {"correlation":"52546ebb-ba4b-47b2-9f82-e52e28a853db","database":"develop","host":"127.0.0.1","latency":"95ms","level":"info","message":"SQL Query","operationName":"getPendingRefundsCounter","queryStatement":"\n          SELECT\n            COUNT(t.id_hash64) AS total\n          FROM\n            develop_cs.transactions_new_cs AS t\n            LEFT JOIN data_types AS dt\n              ON ( t.`EMVTags.APPLabel_hash32` = dt.label_hash32 )\n            INNER JOIN merchants AS m\n              ON ( m.MID_hash32 = t.MID_hash32 )\n            INNER JOIN rel_users_companies AS ruc\n              ON ( ruc.company_id = m.company_id )\n          WHERE ruc.user_id = ?\n            AND t.created_by <> ?\n            AND t.MID IS NOT NULL\n            AND t.Desc = 'f'\n            AND t.State = 'n'\n            AND ISNULL(t.delete)\n            \n        ","service":"mentor-server","timestamp":"2026-12-10T03:16:24.293Z","userId":1090}"#

    let badgeInfo = LogStructuredContentParser.detectBadgeInfo(in: sqlLogLine)
    #expect(badgeInfo?.primaryKind == .json)
    #expect(badgeInfo?.hasEmbeddedSQL == true)
    #expect(badgeInfo?.hasEmbeddedJSON == false)

    let parsed = LogStructuredContentParser.parse(sqlLogLine)
    #expect(parsed?.kind == .json)
    #expect(parsed?.hasEmbeddedSQL == true)
    let sqlField = parsed?.embeddedSQLFields.first
    #expect(sqlField?.keyPath == "queryStatement")
    #expect(sqlField?.formattedPayload.contains("SELECT") == true)
    #expect(sqlField?.formattedPayload.contains("\nFROM") == true)
    #expect(sqlField?.formattedPayload.contains("\nLEFT JOIN") == true)
    #expect(sqlField?.formattedPayload.contains("\nINNER JOIN") == true)
    #expect(sqlField?.formattedPayload.contains("\nWHERE") == true)
    #expect(sqlField?.formattedPayload.contains("\n  AND") == true)
    #expect(sqlField?.tokens.contains(where: { $0.kind == .key && $0.text == "`EMVTags.APPLabel_hash32`" }) == true)
    #expect(sqlField?.tokens.contains(where: { $0.kind == .keyword && $0.text == "ISNULL" }) == true)
}

@Test func structuredContentParserDetectsAndFormatsNestedJSONString() {
    let nestedJSONLogLine = #"{"level":"error","message":"{\"message\":\"Access denied!\",\"locations\":[{\"line\":2,\"column\":3}],\"path\":[\"currentUser\"],\"extensions\":{\"code\":\"UNAUTHENTICATED\",\"exception\":{\"stacktrace\":[\"AuthenticationError: Access denied!\",\"    at userFromContext (/Users/user/Documents/Work/mentor-dmg/server/modules/directives.js:74:11)\"]}}}","service":"mentor-server","timestamp":"2026-12-10T03:11:02.842Z"}"#

    let badgeInfo = LogStructuredContentParser.detectBadgeInfo(in: nestedJSONLogLine)
    #expect(badgeInfo?.primaryKind == .json)
    #expect(badgeInfo?.hasEmbeddedJSON == true)
    #expect(badgeInfo?.hasEmbeddedSQL == false)

    let parsed = LogStructuredContentParser.parse(nestedJSONLogLine)
    #expect(parsed?.kind == .json)
    #expect(parsed?.hasEmbeddedJSON == true)
    #expect(parsed?.embeddedJSONFields.first?.keyPath == "message")

    let expanded = LogStructuredContentParser.formatJSONWithExpandedNestedStrings(parsed!.rawPayload)
    #expect(expanded != nil)
    #expect(expanded?.formatted.contains("\"code\" : \"UNAUTHENTICATED\"") == true)
    #expect(expanded?.formatted.contains("\"stacktrace\" : [") == true)
    #expect(expanded?.tokens.contains(where: { $0.kind == .key && $0.text == "\"code\"" }) == true)
}

@Test func decorationCachesMissAndRespectsCostCancellationAndRowIdentity() async throws {
    let cache = LogDecorations()
    let broken = LogEntry(sequence: 1, source: .supervised, message: String(repeating: "{", count: 65536))
    let invalid = try await cache.prepare(broken, expanded: false)
    #expect(invalid.badge == nil)
    _ = try await cache.prepare(broken, expanded: true)
    #expect(await cache.computations == 1)
    let json = LogEntry(sequence: 2, source: .supervised, message: #"{"key":"SELECT x FROM items"}"#)
    let result = try await cache.prepare(json, expanded: true)
    #expect(result.sequence != invalid.sequence)
    #expect(result.parsed == LogStructuredContentParser.parse(json.message))
    #expect(result.badge == LogStructuredContentParser.detectBadgeInfo(in: json.message))
    let tiny = LogDecorations(budget: 1)
    _ = try await tiny.prepare(json, expanded: true)
    _ = try await tiny.prepare(json, expanded: true)
    #expect(await tiny.computations == 2)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await cache.prepare(json, expanded: true)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
}

@Test func expiredDecorationCannotRefillOrPurgeANewerWindow() async throws {
    let cache = LogDecorations()
    let rows = [1, 129, 150, 260].map {
        LogEntry(sequence: UInt64($0), source: .supervised, message: "plain")
    }
    for row in rows { _ = try await cache.prepare(row, expanded: false) }
    await cache.expire(before: 150)
    await cache.expire(before: 129)
    for row in rows { _ = try await cache.prepare(row, expanded: false) }
    #expect(await cache.computations == 6)
    _ = try await cache.prepare(rows[1], expanded: false)
    #expect(await cache.computations == 7)
}

@Test func logNoteStructuredContentParsesAllPayloadVariants() {
    let fullJSON = LogNoteStructuredContent.parse(#"{"z":true,"a":{"id":42}}"#)
    #expect(fullJSON?.parsed.kind == .json)
    #expect(fullJSON?.nestedJSON == nil)
    #expect(fullJSON?.parsed.embeddedSQLFields.isEmpty == true)

    let embeddedJSON = LogNoteStructuredContent.parse(#"INFO [api] payload={"user":{"id":1}} latency=4ms"#)
    #expect(embeddedJSON?.parsed.kind == .json)
    #expect(embeddedJSON?.parsed.rawPayload == #"{"user":{"id":1}}"#)
    #expect(embeddedJSON?.nestedJSON == nil)

    let nestedJSONLine = #"{"level":"error","message":"{\"code\":\"UNAUTHENTICATED\",\"detail\":{\"retry\":false}}"}"#
    let nested = LogNoteStructuredContent.parse(nestedJSONLine)
    #expect(nested?.parsed.kind == .json)
    #expect(nested?.nestedJSON != nil)
    #expect(nested?.nestedJSON?.formatted.contains("\"code\" : \"UNAUTHENTICATED\"") == true)
    #expect(nested?.nestedJSON?.tokens.contains(where: { $0.kind == .key && $0.text == "\"code\"" }) == true)

    let multiSQLJSON = #"{"primary":"SELECT id, name FROM users WHERE active = true","cleanup":"DELETE FROM sessions WHERE expired = true"}"#
    let embeddedSQL = LogNoteStructuredContent.parse(multiSQLJSON)
    #expect(embeddedSQL?.parsed.kind == .json)
    #expect(embeddedSQL?.nestedJSON == nil)
    #expect(embeddedSQL?.parsed.embeddedSQLFields.count == 2)
    #expect(embeddedSQL?.parsed.embeddedSQLFields.map(\.keyPath) == ["cleanup", "primary"])
    #expect(embeddedSQL?.parsed.embeddedSQLFields.last?.formattedPayload.contains("\nFROM users") == true)

    let standaloneSQL = LogNoteStructuredContent.parse("DEBUG Executed: SELECT id FROM orders WHERE total > 10 ORDER BY id DESC")
    #expect(standaloneSQL?.parsed.kind == .sql)
    #expect(standaloneSQL?.nestedJSON == nil)
    #expect(standaloneSQL?.parsed.formattedPayload.contains("\nFROM orders") == true)
    #expect(standaloneSQL?.parsed.formattedPayload.contains("\nWHERE total > 10") == true)

    #expect(LogNoteStructuredContent.parse("Server listening on http://127.0.0.1:3000") == nil)
}

@Test func structuredContentParserFiltersBracketedTimestampsTagsAndDetectsValidArrays() {
    let ignoredPrefixes = [
        "[13/Dec/2026:12:00:00 +0000] GET /api/health 200",
        "[nodemon] starting `node server.js`",
        "[2026-12-09] [info] server listening on :3000",
        "[10:16:24.373] [stdout] [Default] ready",
        "unmatched { opening brace only",
        "reversed } before { brace"
    ]
    for line in ignoredPrefixes {
        #expect(!LogStructuredContentParser.mightContainStructuredContent(line), "Expected false for: \(line)")
        #expect(LogStructuredContentParser.detectBadgeInfo(in: line) == nil)
    }

    let validArrayLines = [
        "[1, 2]",
        #"["a"]"#,
        #"[{"k":1}]"#,
        "[]",
        "[true]",
        "[false, null]",
        "prefix [ 42 ]"
    ]
    for line in validArrayLines {
        #expect(LogStructuredContentParser.mightContainStructuredContent(line), "Expected true for: \(line)")
        #expect(LogStructuredContentParser.detectBadgeInfo(in: line)?.primaryKind == .json, "Expected JSON badge for: \(line)")
    }

    // Leading JSON at startIndex with SQL inside string reports primaryKind == .json and hasEmbeddedSQL == true
    let leadingJSON = #"{"query":"SELECT id, name FROM users WHERE active = true"}"#
    let leadingBadge = LogStructuredContentParser.detectBadgeInfo(in: leadingJSON)
    #expect(leadingBadge?.primaryKind == .json)
    #expect(leadingBadge?.hasEmbeddedSQL == true)

    // SQL preceding an embedded JSON payload still detects .sql as primaryKind
    let sqlBeforeJSON = #"DEBUG SELECT id FROM users WHERE active = true meta={"ok":true}"#
    let sqlBadge = LogStructuredContentParser.detectBadgeInfo(in: sqlBeforeJSON)
    #expect(sqlBadge?.primaryKind == .sql)
}

@Test func structuredContentParserBoundsLargeNestedNonJSONJSObjectDumps() {
    let nestedUnquoted = String(repeating: "{ a: ", count: 2000) + "1" + String(repeating: " }", count: 2000)
    let quotedInvalidRepeated = String(repeating: #"{ "k": undefined, "#, count: 500) + String(repeating: " }", count: 500)
    let oversizedValidLookingPrefix = "{ \"payload\": \"" + String(repeating: "x", count: 300_000) + "\" }"

    let clock = ContinuousClock()
    let elapsed = clock.measure {
        #expect(LogStructuredContentParser.detectBadgeInfo(in: nestedUnquoted) == nil)
        #expect(LogStructuredContentParser.detectBadgeInfo(in: quotedInvalidRepeated) == nil)
        #expect(LogStructuredContentParser.detectBadgeInfo(in: oversizedValidLookingPrefix) == nil)
    }
    #expect(elapsed < .milliseconds(100))
}
