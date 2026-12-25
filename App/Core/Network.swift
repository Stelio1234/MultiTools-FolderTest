import CryptoKit
import Foundation

enum Network {
    static let userAgent = "Stelio1234/ModDock/\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") (themultitools.xyz)"

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }()

    static func request(_ url: URL, body: Data? = nil) throws -> URLRequest {
        guard url.scheme == "https" else { throw AppError("Blocked a link that isn't secure.") }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func data(_ url: URL, body: Data? = nil) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request(url, body: body))
        try check(response, url)
        return data
    }

    static func json<T: Decodable>(_ type: T.Type, _ url: URL, body: Data? = nil) async throws -> T {
        let raw = try await data(url, body: body)
        do { return try decoder.decode(type, from: raw) }
        catch { throw AppError("\(url.host ?? "The server") sent something unexpected.") }
    }

    /// Downloads a file and keeps it only if its checksum matches.
    static func download(_ file: RemoteFile, to destination: URL) async throws {
        guard let url = URL(string: file.url) else { throw AppError("A download link is broken.") }
        let (temporary, response) = try await URLSession.shared.download(for: request(url))
        defer { try? FileManager.default.removeItem(at: temporary) }
        try check(response, url)
        guard try sha512(of: temporary) == file.sha512.lowercased() else {
            throw AppError("\((file.path as NSString).lastPathComponent) was damaged while downloading. Try again.")
        }
        let files = FileManager.default
        try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
        try files.moveItem(at: temporary, to: destination)
    }

    static func sha512(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA512()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func check(_ response: URLResponse, _ url: URL) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return
        case 429: throw AppError("Too many requests. Wait a minute and try again.")
        case 404: throw AppError("That wasn't found on \(url.host ?? "the server").")
        default: throw AppError("\(url.host ?? "The server") answered with error \(status).")
        }
    }
}
