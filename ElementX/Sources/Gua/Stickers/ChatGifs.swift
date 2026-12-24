//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
import Foundation

/// The GIFs the user has seen in their own chats. The list stays in the session's folder: it is never synced, logged or counted.
final class ChatGifs {
    struct Page {
        var gifs: [ChatGif] = []
        /// The entries that are still to be read.
        var rest: [ChatGifEntry] = []
        var isUnavailable = false
    }
    
    static let maxEntries = 300
    static let pageSize = 30
    
    private struct Contents: Codable, Equatable {
        /// Newest first.
        var entries: [ChatGifEntry] = []
        var hiddenRoomIDs: Set<String> = []
    }
    
    private let file: SessionFile
    private let clientProxy: ClientProxyProtocol
    private let gifProviders: GifProvidersProtocol
    private var onScreen: [ChatGifEntry] = []
    
    private var contents: Contents {
        didSet {
            guard contents != oldValue, let data = try? JSONEncoder().encode(contents) else { return }
            file.write(data)
        }
    }
    
    var entries: [ChatGifEntry] {
        contents.entries
    }
    
    var hiddenRoomsCount: Int {
        contents.hiddenRoomIDs.count
    }
    
    /// Without a GIF tab there is no place to see or clear the list, so nothing is remembered either.
    private var isAvailable: Bool {
        !gifProviders.providersPublisher.value.isEmpty
    }
    
    /// The setting that decides which entries are shown has changed.
    var mediaVisibilityChanges: AnyPublisher<Void, Never> {
        clientProxy.timelineMediaVisibilityPublisher
            .removeDuplicates()
            .dropFirst()
            .map { _ in }
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }
    
    init(directory: URL, clientProxy: ClientProxyProtocol, gifProviders: GifProvidersProtocol) {
        file = SessionFile(url: directory.appending(path: "gua-chat-gifs.json"))
        self.clientProxy = clientProxy
        self.gifProviders = gifProviders
        contents = file.read().flatMap { try? JSONDecoder().decode(Contents.self, from: $0) } ?? Contents()
    }
    
    /// Takes all the GIFs that are on the screen of an open chat now, the newest first, and remembers the ones that were not
    /// there before: clearing the list holds while the same GIFs stay on screen and the timeline updates.
    func didShow(_ entries: [ChatGifEntry]) {
        guard isAvailable else {
            onScreen = []
            return
        }
        let entries = entries.filter { !contents.hiddenRoomIDs.contains($0.roomID) }
        let newEntries = entries.filter { entry in !onScreen.contains { $0.id == entry.id } }
        onScreen = entries
        let newIDs = Set(newEntries.map(\.id))
        contents.entries = Array((newEntries + contents.entries.filter { !newIDs.contains($0.id) }).prefix(Self.maxEntries))
    }
    
    func hideRoom(id: String) {
        onScreen.removeAll { $0.roomID == id }
        contents = Contents(entries: contents.entries.filter { $0.roomID != id }, hiddenRoomIDs: contents.hiddenRoomIDs.union([id]))
    }
    
    func showHiddenRooms() {
        contents.hiddenRoomIDs = []
    }
    
    func clear() {
        contents.entries = []
    }
    
    /// Reads the messages again, forgets the ones that are gone, and leaves out the pictures that are already shown.
    func page(of entries: [ChatGifEntry], after shown: [ChatGif]) async -> Page {
        var page = Page(rest: entries)
        var pictures = Set(shown.flatMap(\.pictures))
        
        while page.gifs.count < Self.pageSize, !page.isUnavailable, !page.rest.isEmpty {
            let readings = await read(Array(page.rest.prefix(Self.pageSize)))
            guard !Task.isCancelled else { break }
            page.rest.removeFirst(readings.count)
            
            // A chat may have been hidden, or the list cleared, while the messages were being read.
            let kept = Set(contents.entries.map(\.id))
            let countBefore = page.gifs.count
            var gone: Set<String> = []
            var hasFailed = false
            for (entry, reading) in readings where kept.contains(entry.id) {
                switch reading {
                case .gif(let gif) where pictures.isDisjoint(with: gif.pictures):
                    pictures.formUnion(gif.pictures)
                    page.gifs.append(gif)
                case .gone:
                    gone.insert(entry.id)
                case .unavailable:
                    hasFailed = true
                case .gif, .hidden:
                    break
                }
            }
            contents.entries.removeAll { gone.contains($0.id) }
            page.isUnavailable = hasFailed && page.gifs.count == countBefore
        }
        return page
    }
    
    /// Its message may have been deleted, or its chat left, since it was shown.
    func isStillThere(_ gif: ChatGif) async -> Bool {
        await !page(of: [gif.entry], after: []).gifs.isEmpty
    }
    
    private func read(_ entries: [ChatGifEntry]) async -> [(entry: ChatGifEntry, reading: ChatGifReading)] {
        let readings = await withTaskGroup(of: (String, ChatGifReading).self) { group in
            for entry in entries {
                group.addTask {
                    await (entry.id, self.read(entry))
                }
            }
            
            var readings: [String: ChatGifReading] = [:]
            for await (id, reading) in group {
                readings[id] = reading
            }
            return readings
        }
        return entries.map { ($0, readings[$0.id] ?? .unavailable) }
    }
    
    /// The client proxy isn't Sendable, so it must not leave the main actor when the messages are read in parallel.
    private func read(_ entry: ChatGifEntry) async -> ChatGifReading {
        await clientProxy.readChatGif(entry)
    }
}
