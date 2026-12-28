//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// Requests carry no user or Matrix identifier, keep no cookies or cache on disk and only go, or get redirected, to allowed URLs.
final nonisolated class GifHTTPClient: Sendable {
    static let userAgent = "Mozilla/5.0"
    
    private let session: URLSession
    private let isAllowed: @Sendable (URL) -> Bool
    
    init(proxy: GifProxyEndpoint? = nil, sessionConfiguration: URLSessionConfiguration, isAllowed: @escaping @Sendable (URL) -> Bool) {
        sessionConfiguration.httpCookieAcceptPolicy = .never
        sessionConfiguration.httpShouldSetCookies = false
        sessionConfiguration.httpAdditionalHeaders = ["User-Agent": Self.userAgent]
        if let proxy {
            sessionConfiguration.connectionProxyDictionary = proxy.connectionProxyDictionary
        }
        session = URLSession(configuration: sessionConfiguration, delegate: GifSessionDelegate(isAllowed: isAllowed), delegateQueue: nil)
        self.isAllowed = isAllowed
    }
    
    deinit {
        session.invalidateAndCancel()
    }
    
    /// Reads byte by byte, so that an answer over the limit is stopped there instead of filling the memory first.
    /// It has to stay off every actor: the loop would then switch threads for each byte, which takes a minute instead of a fraction of a second.
    @concurrent func data(for request: URLRequest) async -> Result<Data, GifProviderError> {
        guard let url = request.url, isAllowed(url) else { return .failure(.disallowedURL) }
        
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let response = response as? HTTPURLResponse else { return .failure(.server(status: -1)) }
            guard (200..<300).contains(response.statusCode) else {
                // Without the address, which holds the key.
                MXLog.error("The GIF provider answered \(response.statusCode)")
                return .failure(.server(status: response.statusCode))
            }
            guard response.expectedContentLength <= GifSender.maxDownloadSize else { return .failure(.tooLarge) }
            
            var data = [UInt8]()
            for try await byte in bytes {
                guard data.count < GifSender.maxDownloadSize else { return .failure(.tooLarge) }
                data.append(byte)
            }
            return .success(Data(data))
        } catch let error as URLError {
            return .failure(error.code == .cancelled ? .cancelled : .network(error))
        } catch {
            return .failure(.cancelled)
        }
    }
}

final nonisolated class GifSessionDelegate: NSObject, URLSessionTaskDelegate {
    private let isAllowed: @Sendable (URL) -> Bool
    
    init(isAllowed: @escaping @Sendable (URL) -> Bool) {
        self.isAllowed = isAllowed
    }
    
    // The async variant of this method crashes the Swift 6.3 compiler.
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let url = request.url, isAllowed(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
