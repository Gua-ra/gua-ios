//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation

// sourcery: AutoMockable
protocol GifProvidersProtocol {
    /// In the order they are offered, and empty while GIF search is off.
    var providersPublisher: CurrentValuePublisher<[GifProvider], Never> { get }
    
    /// Asks the homeserver again when it could not be reached the last time.
    func retryIfNeeded()
}

/// The one place that decides which GIF providers there are: the homeserver's own, then the one built into the app.
final class GifProviders: GifProvidersProtocol {
    private let serverName: () -> String?
    private let discovery: GifServiceDiscoveryProtocol
    private let builtInProvider: GifProvider?
    private let subject = CurrentValueSubject<[GifProvider], Never>([])
    
    private var isEnabled = false
    private var needsRetry = false
    private var discoveryTask: Task<Void, Never>?
    private var cancellable: AnyCancellable?
    
    var providersPublisher: CurrentValuePublisher<[GifProvider], Never> {
        subject.asCurrentValuePublisher()
    }
    
    init(appSettings: AppSettings,
         serverName: @escaping () -> String?,
         discovery: GifServiceDiscoveryProtocol = GifServiceDiscovery(),
         builtInProvider: GifProvider? = KlipyGifProvider(configuration: .bundled)) {
        self.serverName = serverName
        self.discovery = discovery
        self.builtInProvider = builtInProvider
        
        cancellable = appSettings.guaStickersAndGifsEnabledPublisher
            .combineLatest(appSettings.guaGifSearchEnabledPublisher) { $0 && $1 }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.setEnabled($0) }
    }
    
    func retryIfNeeded() {
        guard needsRetry, isEnabled else { return }
        discover()
    }
    
    private func setEnabled(_ isEnabled: Bool) {
        self.isEnabled = isEnabled
        discoveryTask?.cancel()
        if isEnabled {
            discover()
        } else {
            subject.send([])
        }
    }
    
    /// Nothing is offered before the homeserver answers or fails, so that no other provider is asked in its place meanwhile.
    private func discover() {
        needsRetry = false
        discoveryTask = Task { [weak self, discovery, serverName] in
            let result: Result<GifProvider?, GifProviderError> = if let serverName = serverName() {
                await discovery.provider(serverName: serverName)
            } else {
                .success(nil)
            }
            guard let self, !Task.isCancelled else { return }
            
            var homeserverProvider: GifProvider?
            switch result {
            case .success(let provider):
                homeserverProvider = provider
            case .failure(let error):
                MXLog.warning("Failed reading the homeserver's GIF service: \(error)")
                needsRetry = true
            }
            subject.send([homeserverProvider, builtInProvider].compactMap { $0 })
        }
    }
}
