import Foundation
import Testing
@testable import DevBarCore

private func makeTestJWT(header: [String: Any], payload: [String: Any]) throws -> String {
    func b64url(_ obj: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    return "\(try b64url(header)).\(try b64url(payload)).sig123"
}

@Test func logNoteValueDecoderDecodesJWTsWithExpiryStatus() throws {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let validJWT = try makeTestJWT(
        header: ["alg": "HS256", "typ": "JWT"],
        payload: ["sub": "user-42", "iat": 1_699_999_000, "exp": 1_700_003_600]
    )
    let expiredJWT = try makeTestJWT(
        header: ["alg": "RS256", "typ": "JWT"],
        payload: ["sub": "old-user", "exp": 1_699_900_000]
    )

    let validInsights = LogNoteValueDecoder.analyze(
        message: "Authorization: Bearer \(validJWT)",
        referenceDate: now,
        timeZone: TimeZone(secondsFromGMT: 0)!
    )
    #expect(validInsights.jwts.count == 1)
    #expect(validInsights.jwts[0].headerJSON.contains("\"alg\" : \"HS256\""))
    #expect(validInsights.jwts[0].payloadJSON.contains("\"sub\" : \"user-42\""))
    #expect(validInsights.jwts[0].expiryStatus.isExpired == false)
    #expect(validInsights.jwts[0].expiryStatus.label == "Valid")
    #expect(validInsights.jwts[0].expiresAtFormatted?.contains("2023-11-14") == true)

    let expiredInsights = LogNoteValueDecoder.analyze(
        message: #"{"token":"\#(expiredJWT)"}"#,
        referenceDate: now,
        timeZone: TimeZone(secondsFromGMT: 0)!
    )
    #expect(expiredInsights.jwts.count == 1)
    #expect(expiredInsights.jwts[0].expiryStatus.isExpired == true)
    #expect(expiredInsights.jwts[0].expiryStatus.label == "Expired")
}

@Test func logNoteValueDecoderDecodesEpochsURLsAndExistingSourceLocations() {
    let message = """
    {"userId": 1234567890, "createdAt": 1700000000, "updated_ms": 1700000000123, "callback": "https://api.example.com/auth/cb?code=abc%20123&state=ok"}
    at src/server.ts:118:9
    File "/repo/worker.py", line 42
    missing /does/not/exist.swift:10
    ts=1700000500
    """

    let existingFiles: Set<String> = [
        "/repo/src/server.ts",
        "/repo/worker.py"
    ]

    let insights = LogNoteValueDecoder.analyze(
        message: message,
        workingDirectory: "/repo",
        timeZone: TimeZone(secondsFromGMT: 0)!,
        fileExists: { existingFiles.contains($0) }
    )

    // Epochs: userId ignored (not timestamp-like key), createdAt, updated_ms, ts decoded
    #expect(insights.epochs.count == 3)
    #expect(insights.epochs.contains { $0.fieldName == "createdAt" && !$0.isMilliseconds && $0.utcISO8601 == "2023-11-14T22:13:20Z" })
    #expect(insights.epochs.contains { $0.fieldName == "updated_ms" && $0.isMilliseconds && $0.utcISO8601.contains("2023-11-14T22:13:20.123Z") })
    #expect(insights.epochs.contains { $0.fieldName == "ts" && $0.rawValue == "1700000500" })
    #expect(!insights.epochs.contains { $0.fieldName == "userId" })

    // URL query breakdown
    #expect(insights.urls.count == 1)
    #expect(insights.urls[0].baseURL == "https://api.example.com/auth/cb")
    #expect(insights.urls[0].queryParameters.map(\.name) == ["code", "state"])
    #expect(insights.urls[0].queryParameters.map(\.value) == ["abc 123", "ok"])

    // Source file locations filtered by existence & resolved against workingDirectory
    #expect(insights.sourceLocations.count == 2)
    #expect(insights.sourceLocations.contains { $0.resolvedPath == "/repo/worker.py" && $0.line == 42 && $0.column == nil })
    #expect(insights.sourceLocations.contains { $0.resolvedPath == "/repo/src/server.ts" && $0.line == 118 && $0.column == 9 })
}
