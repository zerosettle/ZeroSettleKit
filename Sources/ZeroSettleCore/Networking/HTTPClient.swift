//
//  HTTPClient.swift
//  ZeroSettleCore
//
//  Clean async/await HTTP client with structured error handling.
//

import Foundation

public enum HTTPError: Error, LocalizedError {
    case invalidURL(String)
    case invalidResponse
    case httpError(statusCode: Int, body: Data?)
    case decodingFailed(Error)
    case networkError(Error)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid URL: \(url)"
        case .invalidResponse:
            return "Invalid HTTP response"
        case .httpError(let statusCode, _):
            return "HTTP error: \(statusCode)"
        case .decodingFailed(let error):
            return "Decoding failed: \(error.localizedDescription)"
        case .networkError(let error):
            return "Network error: \(error.localizedDescription)"
        }
    }
}

/// A raw HTTP response: status, headers and body, with no status validation.
///
/// Internal use only. It is public because ZeroSettleCore and ZeroSettleKit
/// ship as one module under CocoaPods; do not depend on it from app code.
public struct HTTPRawResponse: Sendable {
    public let statusCode: Int
    /// Response headers with string keys and values (non-string entries dropped).
    public let headers: [String: String]
    public let body: Data

    public init(statusCode: Int, headers: [String: String], body: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }
}

public final class HTTPClient: @unchecked Sendable {
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(
        session: URLSession = .shared,
        decoder: JSONDecoder = HTTPClient.defaultDecoder(),
        encoder: JSONEncoder = JSONEncoder()
    ) {
        self.session = session
        self.decoder = decoder
        self.encoder = encoder
    }

    /// Default decoder used when callers don't supply one. Uses the permissive
    /// ISO 8601 strategy so the SDK never crashes on a date string with
    /// sub-millisecond precision (e.g. microsecond timestamps from the IAP API).
    public static func defaultDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601Permissive
        return d
    }

    // MARK: - GET

    public func get<T: Decodable>(
        _ url: URL,
        headers: [String: String] = [:],
        responseType: T.Type
    ) async throws -> T {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = ZeroSettleConstants.Network.defaultTimeoutSeconds
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }

        return try await execute(request, responseType: responseType)
    }

    // MARK: - POST

    public func post<Request: Encodable, Response: Decodable>(
        _ url: URL,
        body: Request,
        headers: [String: String] = [:],
        responseType: Response.Type
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = ZeroSettleConstants.Network.defaultTimeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = try encoder.encode(body)

        return try await execute(request, responseType: responseType)
    }

    public func post<Response: Decodable>(
        _ url: URL,
        headers: [String: String] = [:],
        responseType: Response.Type
    ) async throws -> Response {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = ZeroSettleConstants.Network.defaultTimeoutSeconds
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }

        return try await execute(request, responseType: responseType)
    }

    /// Internal use only (public for the single-module CocoaPods build).
    /// POST that returns the response whatever its status code, so callers can
    /// read headers (for example `Retry-After`) and map non-2xx bodies themselves.
    /// Transport failures still throw ``HTTPError/networkError(_:)``.
    public func postRaw<Body: Encodable>(
        _ url: URL,
        body: Body,
        headers: [String: String] = [:],
        timeout: TimeInterval = ZeroSettleConstants.Network.defaultTimeoutSeconds
    ) async throws -> HTTPRawResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = try encoder.encode(body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw HTTPError.networkError(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw HTTPError.invalidResponse
        }
        var flat: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            if let k = key as? String, let v = value as? String { flat[k] = v }
        }
        return HTTPRawResponse(statusCode: http.statusCode, headers: flat, body: data)
    }

    // MARK: - Void Convenience Methods

    public func postVoid<Body: Encodable>(
        _ url: URL,
        body: Body,
        headers: [String: String] = [:]
    ) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = ZeroSettleConstants.Network.defaultTimeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = try encoder.encode(body)
        try await validateResponse(for: request)
    }

    public func patchVoid<Body: Encodable>(
        _ url: URL,
        body: Body,
        headers: [String: String] = [:]
    ) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.timeoutInterval = ZeroSettleConstants.Network.defaultTimeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        request.httpBody = try encoder.encode(body)
        try await validateResponse(for: request)
    }

    // MARK: - Raw Request

    public func execute<T: Decodable>(
        _ request: URLRequest,
        responseType: T.Type
    ) async throws -> T {
        let data = try await validateResponse(for: request)

        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            ZSLogger.error("Decoding failed: \(error)", category: .network)
            throw HTTPError.decodingFailed(error)
        }
    }

    // MARK: - Shared Validation

    @discardableResult
    private func validateResponse(for request: URLRequest) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw HTTPError.networkError(error)
        }

        guard let httpResponse = response as? HTTPURLResponse else {
            throw HTTPError.invalidResponse
        }

        guard (200...299).contains(httpResponse.statusCode) else {
            logAPIError(statusCode: httpResponse.statusCode, url: request.url, requestBody: request.httpBody, data: data)
            throw HTTPError.httpError(statusCode: httpResponse.statusCode, body: data)
        }

        return data
    }

    // MARK: - Error Logging

    /// Parse and log API error responses with debug info for developers.
    private func logAPIError(statusCode: Int, url: URL?, requestBody: Data?, data: Data) {
        // Redacted: URL query and fragment carry user_id, original_transaction_id,
        // client_secret etc. Path alone is enough to identify which endpoint
        // failed for triage purposes.
        let urlString = url?.redactedForLogs ?? "unknown"

        // Extract product identifier from request body if present
        let productContext: String
        if let body = requestBody,
           let bodyJSON = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
           let productId = bodyJSON["product_id"] as? String ?? bodyJSON["productId"] as? String {
            productContext = ", product: \(productId)"
        } else {
            productContext = ""
        }

        // Try to parse JSON error response
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            ZSLogger.error("[ZeroSettle] HTTP \(statusCode) from \(urlString)\(productContext)", category: .network)
            return
        }

        let errorMessage = json["error"] as? String ?? "Unknown error"
        let errorCode = json["code"] as? String ?? "unknown"

        // Log the main error
        ZSLogger.error(
            "[ZeroSettle] API Error: \(errorMessage) (code: \(errorCode), status: \(statusCode), url: \(urlString)\(productContext))",
            category: .network
        )

        // Log debug info if present - this helps developers troubleshoot
        if let debug = json["debug"] as? [String: Any] {
            ZSLogger.error("[ZeroSettle] Debug Info:", category: .network)

            if let reason = debug["reason"] as? String {
                ZSLogger.error("  → Reason: \(reason)", category: .network)
            }
            if let action = debug["action"] as? String {
                ZSLogger.error("  → Action: \(action)", category: .network)
            }
            if let docs = debug["docs"] as? String {
                ZSLogger.error("  → Docs: \(docs)", category: .network)
            }
            if let stripeError = debug["stripe_error"] as? String {
                ZSLogger.error("  → Stripe Error: \(stripeError)", category: .network)
            }
            if let stripeCode = debug["stripe_error_code"] as? String {
                ZSLogger.error("  → Stripe Code: \(stripeCode)", category: .network)
            }
            if let capabilities = debug["capabilities"] as? [String: Any] {
                let capsStr = capabilities.map { "\($0.key): \($0.value)" }.joined(separator: ", ")
                ZSLogger.error("  → Capabilities: \(capsStr)", category: .network)
            }
        }
    }

    /// Execute request expecting empty response (204 No Content, etc.)
    public func executeVoid(_ request: URLRequest) async throws {
        try await validateResponse(for: request)
    }
}
