// Copyright (c) Fox Council - MIT License - https://github.com/FoxCouncil/FoxIPTV

import Foundation

enum WebError: LocalizedError
{
    case status(Int)
    case address

    var errorDescription: String?
    {
        switch self
        {
            case .status(let code):
                return "Response status code does not indicate success: \(code)."

            case .address:
                return "An invalid request URI was provided. Either the request URI must be an absolute URI or BaseAddress must be set."
        }
    }
}

enum Web
{
    static let userAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36"

    private static let timeoutSeconds: TimeInterval = 90

    private static let session = makeSession()

    static let cachePath = makeCachePath()

    private static func makeSession() -> URLSession
    {
        let configuration = URLSessionConfiguration.ephemeral

        configuration.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept": "*/*", "Accept-Language": "en-US,en;q=0.9"]
        configuration.timeoutIntervalForRequest = timeoutSeconds
        configuration.timeoutIntervalForResource = timeoutSeconds

        return URLSession(configuration: configuration)
    }

    private static func makeCachePath() -> URL
    {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("FoxIPTV", isDirectory: true).appendingPathComponent("cache", isDirectory: true)

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        return folder
    }

    static func absolute(_ text: String?) -> URL?
    {
        guard let text = text?.trimmed, !text.isEmpty, let url = URL(string: text), let scheme = url.scheme, !scheme.isEmpty else
        {
            return nil
        }

        return url
    }

    private static func makeRequest(_ method: String, _ address: String, _ headers: [String: String]?) throws -> URLRequest
    {
        guard let url = absolute(address) else
        {
            throw WebError.address
        }

        var request = URLRequest(url: url)

        request.httpMethod = method

        for (name, value) in headers ?? [:]
        {
            request.setValue(value, forHTTPHeaderField: name)
        }

        return request
    }

    private static func send(_ request: URLRequest) async throws -> Data
    {
        let (data, response) = try await session.data(for: request)

        if let answer = response as? HTTPURLResponse, !(200 ... 299).contains(answer.statusCode)
        {
            throw WebError.status(answer.statusCode)
        }

        return data
    }

    static func postString(_ address: String, body: String, contentType: String = "application/json", headers: [String: String]? = nil) async throws -> String
    {
        var request = try makeRequest("POST", address, headers)

        request.httpBody = Data(body.utf8)
        request.setValue("\(contentType); charset=utf-8", forHTTPHeaderField: "Content-Type")

        return decode(try await send(request))
    }

    static func getBytes(_ address: String, headers: [String: String]? = nil) async throws -> Data
    {
        return try await send(try makeRequest("GET", address, headers))
    }

    static func getString(_ address: String, headers: [String: String]? = nil) async throws -> String
    {
        return decode(try await getBytes(address, headers: headers))
    }

    static func getStringCached(_ address: String, cacheKey: String, cacheHours: Double, headers: [String: String]? = nil) async throws -> String
    {
        if cacheHours <= 0 || cacheKey.isBlank
        {
            return try await getString(address, headers: headers)
        }

        let file = cachePath.appendingPathComponent(safeFilename(cacheKey))

        if let written = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date, Date().timeIntervalSince(written) < cacheHours * 3600, let held = try? String(contentsOf: file, encoding: .utf8)
        {
            Log.debug("[Web] Cache HIT \(cacheKey)")

            return held
        }

        Log.debug("[Web] Cache MISS \(cacheKey)")

        let contents = try await getString(address, headers: headers)

        do
        {
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }
        catch
        {
            Log.error("[Web] Unable to write cache entry \(cacheKey): \(error.localizedDescription)")
        }

        return contents
    }

    static func decode(_ bytes: Data) -> String
    {
        var data = bytes

        if Gzip.isGzip(data), let unpacked = try? Gzip.inflate(data)
        {
            data = unpacked
        }

        if data.starts(with: [0xEF, 0xBB, 0xBF])
        {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }

        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]), let text = String(data: data, encoding: .utf16)
        {
            return text
        }

        return String(decoding: data, as: UTF8.self)
    }

    static func safeFilename(_ value: String) -> String
    {
        let safe = String(value.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." ? $0 : "_" })

        return safe.count > 64 ? String(safe.prefix(32)) + value.md5 : safe
    }
}
