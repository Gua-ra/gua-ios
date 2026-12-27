//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
//

import Combine
@testable import ElementX
import MatrixRustSDK
import SwiftUI
import Testing
import WysiwygComposer

@MainActor
final class StickerGlyphTextTests {
    private let cat = StickerGlyph(imageContent: Data([1]), contentIdentifier: "cat", contentDescription: "Cat")
    private let dog = StickerGlyph(imageContent: Data([2]), contentIdentifier: "dog", contentDescription: "Dog")
    private var cancellables = Set<AnyCancellable>()
    
    @Test
    func textWithoutGlyphsIsLeftAlone() {
        #expect(StickerGlyphText.classify([]) == .none)
        #expect(StickerGlyphText.classify([.text("Olá")]) == .none)
        #expect(StickerGlyphText.segments(of: NSAttributedString(string: "Olá")) == [.text("Olá")])
    }
    
    @Test
    func aLoneGlyphIsSentAtOnce() {
        #expect(StickerGlyphText.classify([.glyph(cat)]) == .single(cat))
        #expect(StickerGlyphText.classify([.text(" "), .glyph(cat), .text("\n")]) == .single(cat))
    }
    
    @Test
    func glyphsAmongTextFollowTheTextInOrder() {
        #expect(StickerGlyphText.classify([.text("Bom "), .glyph(cat), .text("dia"), .glyph(dog)]) == .mixed(text: "Bom dia", glyphs: [cat, dog]))
        #expect(StickerGlyphText.classify([.glyph(cat), .glyph(dog)]) == .mixed(text: "", glyphs: [cat, dog]))
    }
    
    @Test
    func pastedStickersLeaveTheComposerAsStickers() async throws {
        let viewModel = makeComposer()
        var actions: [ComposerToolbarViewModelAction] = []
        viewModel.actions.sink { actions.append($0) }.store(in: &cancellables)
        let data = Data([0x89, 0x50, 0x4E, 0x47])
        
        viewModel.process(viewAction: .handlePasteOrDrop(providers: [NSItemProvider(item: data as NSData, typeIdentifier: "com.apple.png-sticker")]))
        try await waitUntil { pastedSticker(in: actions) != nil }
        
        #expect(pastedSticker(in: actions) == data)
        #expect(!containsPaste(actions))
    }
    
    @Test
    func aPastedStickerThatCannotBeReadIsReported() async throws {
        let viewModel = makeComposer()
        var actions: [ComposerToolbarViewModelAction] = []
        viewModel.actions.sink { actions.append($0) }.store(in: &cancellables)
        
        viewModel.process(viewAction: .handlePasteOrDrop(providers: [NSItemProvider(item: "Cat" as NSString, typeIdentifier: "com.apple.sticker")]))
        
        try await waitUntil {
            actions.contains {
                if case .sendPastedSticker(nil) = $0 {
                    true
                } else {
                    false
                }
            }
        }
    }
    
    @Test
    func otherPastesKeepTheirBehaviour() {
        let viewModel = makeComposer()
        var actions: [ComposerToolbarViewModelAction] = []
        viewModel.actions.sink { actions.append($0) }.store(in: &cancellables)
        
        viewModel.process(viewAction: .handlePasteOrDrop(providers: [NSItemProvider(item: "Hello" as NSString, typeIdentifier: "public.plain-text")]))
        
        #expect(containsPaste(actions))
    }
    
    @Test(arguments: [EncryptionState.encrypted, .notEncrypted, .unknown])
    func onlyAKnownStateCountsAsUnencrypted(state: EncryptionState) {
        #expect(RoomInfoProxy(roomInfo: roomInfo(encryptionState: state)).isKnownToBeUnencrypted == (state == .notEncrypted))
    }
    
    @Test(arguments: [EncryptionState.encrypted, .unknown])
    func pastedStickersLeaveAsPicturesWhereMessagesCanBeEncrypted(state: EncryptionState) async throws {
        let viewModel = makeComposer(encryptionState: state)
        var actions: [ComposerToolbarViewModelAction] = []
        viewModel.actions.sink { actions.append($0) }.store(in: &cancellables)
        
        viewModel.process(viewAction: .handlePasteOrDrop(providers: [NSItemProvider(item: Data([1]) as NSData, typeIdentifier: "com.apple.png-sticker")]))
        try await Task.sleep(for: .milliseconds(50))
        
        #expect(!viewModel.context.viewState.supportsStickerGlyphs)
        #expect(containsPaste(actions))
        #expect(pastedSticker(in: actions) == nil)
    }
    
    @Test
    func theComposerFollowsTheChatWhenItBecomesEncrypted() async throws {
        let roomInfoSubject = CurrentValueSubject<RoomInfoProxyProtocol, Never>(RoomInfoProxy(roomInfo: roomInfo(encryptionState: .notEncrypted)))
        let viewModel = makeComposer(roomInfoPublisher: roomInfoSubject.asCurrentValuePublisher())
        #expect(viewModel.context.viewState.supportsStickerGlyphs)
        
        roomInfoSubject.send(RoomInfoProxy(roomInfo: roomInfo(encryptionState: .encrypted)))
        
        try await waitUntil { !viewModel.context.viewState.supportsStickerGlyphs }
    }
    
    @Test
    func aTypedGlyphIsAStickerWhereMessagesAreUnencrypted() {
        let viewModel = makeComposer()
        var actions: [ComposerToolbarViewModelAction] = []
        viewModel.actions.sink { actions.append($0) }.store(in: &cancellables)
        
        viewModel.context.plainComposerText = textWithGlyph("")
        viewModel.process(viewAction: .plainComposerTextChanged)
        #expect(sentGlyphs(in: actions) == [["genmoji-test"]])
        #expect(viewModel.context.plainComposerText.string.isEmpty)
        
        viewModel.context.plainComposerText = textWithGlyph("Hello ")
        viewModel.process(viewAction: .plainComposerTextChanged)
        viewModel.process(viewAction: .sendMessage)
        #expect(sentGlyphs(in: actions) == [["genmoji-test"], ["genmoji-test"]])
        #expect(sentText(in: actions) == ["Hello "])
        #expect(!containsPaste(actions))
    }
    
    /// The text field takes no glyph in an encrypted chat, but one can be left from before encryption was turned on.
    @Test(arguments: ["", "Hello "])
    func aTypedGlyphLeavesAsAPictureOnceTheChatIsEncrypted(text: String) async throws {
        let viewModel = makeComposer(encryptionState: .encrypted)
        var actions: [ComposerToolbarViewModelAction] = []
        viewModel.actions.sink { actions.append($0) }.store(in: &cancellables)
        
        viewModel.context.plainComposerText = textWithGlyph(text)
        viewModel.process(viewAction: .plainComposerTextChanged)
        #expect(sentGlyphs(in: actions).isEmpty)
        viewModel.process(viewAction: .sendMessage)
        
        #expect(sentGlyphs(in: actions).isEmpty)
        #expect(sentText(in: actions).isEmpty)
        #expect(viewModel.context.plainComposerText.string == text)
        nonisolated(unsafe) let provider = try #require(pastedProviders(in: actions).first)
        let storedURL = try #require(await provider.storeData())
        #expect(storedURL.pathExtension == "png")
    }
    
    // MARK: - Helpers
    
    /// A picture in the format of the system's own Genmoji, with the identifier "genmoji-test".
    private static let glyphContent = Data(base64Encoded: """
    AAAAKGZ0eXBoZWljAAAAAG1pZjFNaUhFTWlQcm1pYWZNaUhCaGVpYwAAAvdtZXRhAAAAAAAAACFoZGxyAAAAAAAAAABwaWN0AAAAAAAAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAA\
    AAAAAQAAAAx1cmwgAAAAAQAAAA5waXRtAAAAAAABAAAAdmlpbmYAAAAAAAQAAAAVaW5mZQIAAAAAAQAAaHZjMQAAAAAVaW5mZQIAAAEAAgAAaHZjMQAAAAAVaW5mZQIAAAEAAwAARXhp\
    ZgAAAAApaW5mZQIAAAEABAAAbWltZQBhcHBsaWNhdGlvbi9yZGYreG1sAAAAADZpcmVmAAAAAAAAAA5hdXhsAAIAAQABAAAADmNkc2MAAwABAAEAAAAOY2RzYwAEAAEAAQAAAaRpcHJw\
    AAABe2lwY28AAAATY29scm5jbHgAAgACAAaAAAAADGNsbGkAywBAAAAAFGlzcGUAAAAAAAAAIAAAACAAAAAJaXJvdAAAAAAQcGl4aQAAAAADCAgIAAAADnBpeGkAAAAAAQgAAAA3YXV4\
    QwAAAAB1cm46bXBlZzpoZXZjOjIwMTU6YXV4aWQ6MQAAAAAMAAAACE4BpQQAAf5AAAAAcWh2Y0MBA3AAAACwAAAAAAAe8AD8/fj4AAALA6AAAQAXQAEMAf//A3AAAAMAsAAAAwAAAwAe\
    cCShAAEAI0IBAQNwAAADALAAAAMAAAMAHqAUIEHAgwjiHuRZVNwICBgCogABAAlEAcBhcshEU2QAAABxaHZjQwEECAAAAL/IAAAAAB7wAPz8+PgAAAsDoAABABdAAQwB//8ECAAAAwC/\
    yAAAAwAAHhcCQKEAAQAjQgEBBAgAAAMAv8gAAAMAAB7AUIEHAQMEOIF7kWVTcCAgIAiiAAEACUQBwGHSyERTZAAAACFpcG1hAAAAAAAAAAIAAQaBAgMFiIQAAgUDBoeJhAAAAEhpbG9j\
    AAAAAEQAAAQAAQAAAAEAAAUsAAAAQAACAAAAAQAABWwAAAAxAAMAAAABAAADLwAAAEgABAAAAAEAAAN3AAABtQAAAAFtZGF0AAAAAAAAAn4AAAAGRXhpZgAATU0AKgAAAAgAAgENAAIA\
    AAANAAAAJgEOAAIAAAAKAAAANAAAAABnZW5tb2ppLXRlc3QAAEhhcHB5IGNhdAA8eDp4bXBtZXRhIHhtbG5zOng9ImFkb2JlOm5zOm1ldGEvIiB4OnhtcHRrPSJYTVAgQ29yZSA2LjAu\
    MCI+CiAgIDxyZGY6UkRGIHhtbG5zOnJkZj0iaHR0cDovL3d3dy53My5vcmcvMTk5OS8wMi8yMi1yZGYtc3ludGF4LW5zIyI+CiAgICAgIDxyZGY6RGVzY3JpcHRpb24gcmRmOmFib3V0\
    PSIiCiAgICAgICAgICAgIHhtbG5zOmRjPSJodHRwOi8vcHVybC5vcmcvZGMvZWxlbWVudHMvMS4xLyI+CiAgICAgICAgIDxkYzpkZXNjcmlwdGlvbj4KICAgICAgICAgICAgPHJkZjpB\
    bHQ+CiAgICAgICAgICAgICAgIDxyZGY6bGkgeG1sOmxhbmc9IngtZGVmYXVsdCI+SGFwcHkgY2F0PC9yZGY6bGk+CiAgICAgICAgICAgIDwvcmRmOkFsdD4KICAgICAgICAgPC9kYzpk\
    ZXNjcmlwdGlvbj4KICAgICAgPC9yZGY6RGVzY3JpcHRpb24+CiAgIDwvcmRmOlJERj4KPC94OnhtcG1ldGE+CgAAADwoAa+jUxr4N//EJW3+14T5xv/9reQ1rYpsatkIlf8Di3jloqAE\
    eo97//D2KhhOuC1o3U/48ktc2st60usAAAAtKAGvRdw1va/9lPLcrw+vFRiLXY7swI4KPVAIB+3C37cqSyp/P5AOYNx3h0jA
    """)
    
    private func textWithGlyph(_ text: String) -> NSAttributedString {
        let string = NSMutableAttributedString(string: text)
        if let content = Self.glyphContent {
            string.append(NSAttributedString(string: "\u{FFFC}", attributes: [.adaptiveImageGlyph: NSAdaptiveImageGlyph(imageContent: content)]))
        }
        return string
    }
    
    private func sentGlyphs(in actions: [ComposerToolbarViewModelAction]) -> [[String]] {
        actions.compactMap { action -> [String]? in
            if case .sendStickerGlyphs(let glyphs) = action {
                glyphs.map(\.contentIdentifier)
            } else {
                nil
            }
        }
    }
    
    private func sentText(in actions: [ComposerToolbarViewModelAction]) -> [String] {
        actions.compactMap { action -> String? in
            if case .sendMessage(let plain, _, _, _) = action {
                plain
            } else {
                nil
            }
        }
    }
    
    private func pastedProviders(in actions: [ComposerToolbarViewModelAction]) -> [NSItemProvider] {
        for case .handlePasteOrDrop(let providers) in actions {
            return providers
        }
        return []
    }
    
    private func pastedSticker(in actions: [ComposerToolbarViewModelAction]) -> Data? {
        for case .sendPastedSticker(let data) in actions {
            return data
        }
        return nil
    }
    
    private func containsPaste(_ actions: [ComposerToolbarViewModelAction]) -> Bool {
        for case .handlePasteOrDrop in actions {
            return true
        }
        return false
    }
    
    private func makeComposer(encryptionState: EncryptionState = .notEncrypted) -> ComposerToolbarViewModel {
        makeComposer(roomInfoPublisher: .init(RoomInfoProxy(roomInfo: roomInfo(encryptionState: encryptionState))))
    }
    
    private func makeComposer(roomInfoPublisher: CurrentValuePublisher<RoomInfoProxyProtocol, Never>) -> ComposerToolbarViewModel {
        let roomProxy = JoinedRoomProxyMock(.init())
        roomProxy.infoPublisher = roomInfoPublisher
        let appSettings = AppSettings.volatile()
        appSettings.guaStickersAndGifsEnabled = true
        let viewModel = ComposerToolbarViewModel(roomProxy: roomProxy,
                                                 wysiwygViewModel: WysiwygComposerViewModel(),
                                                 completionSuggestionService: CompletionSuggestionServiceMock(configuration: .init()),
                                                 mediaProvider: MediaProviderMock(.init()),
                                                 mentionDisplayHelper: ComposerMentionDisplayHelper.mock,
                                                 userSettings: appSettings.userSettings(for: "@me:matrix.org"),
                                                 analyticsService: AnalyticsServiceMock(.init()),
                                                 composerDraftService: ComposerDraftServiceMock(.init()))
        viewModel.context.composerFormattingEnabled = false
        return viewModel
    }
    
    private func roomInfo(encryptionState: EncryptionState) -> RoomInfo {
        RoomInfo(id: "!room:gua.test",
                 encryptionState: encryptionState,
                 creators: nil,
                 displayName: "Family",
                 rawName: nil,
                 topic: nil,
                 avatarUrl: nil,
                 isDirect: false,
                 isDm: false,
                 isPublic: false,
                 isSpace: false,
                 successorRoom: nil,
                 isFavourite: false,
                 isLowPriority: false,
                 canonicalAlias: nil,
                 alternativeAliases: [],
                 membership: .joined,
                 inviter: nil,
                 heroes: [],
                 activeMembersCount: 3,
                 invitedMembersCount: 0,
                 joinedMembersCount: 3,
                 activeServiceMembersCount: 0,
                 serviceMembers: [],
                 highlightCount: 0,
                 notificationCount: 0,
                 cachedUserDefinedNotificationMode: nil,
                 hasRoomCall: false,
                 activeRoomCallParticipants: [],
                 activeRoomCallConsensusIntent: .none,
                 isMarkedUnread: false,
                 numUnreadMessages: 0,
                 numUnreadNotifications: 0,
                 numUnreadMentions: 0,
                 fullyReadEventId: nil,
                 pinnedEventIds: [],
                 joinRule: nil,
                 historyVisibility: .shared,
                 powerLevels: nil,
                 roomVersion: nil,
                 privilegedCreatorsRole: false)
    }
    
    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(condition())
    }
}
