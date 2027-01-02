//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Combine
@testable import ElementX
import Foundation
import MatrixRustSDK
import Testing
import UIKit

@MainActor
final class ChatThemeScreenViewModelTests {
    private let ocean = ChatTheme(wallpaper: .preset(.ocean), bubble: .teal)
    private let aurora = ChatTheme(wallpaper: .preset(.aurora), bubble: .green)
    private let glassDrops = ChatTheme(wallpaper: .art(.glassDrops), bubble: .purple, bubbleDark: .pink)
    private let peytoLake = ChatTheme(wallpaper: .art(.photoPeytoLake), bubbles: ChatArtwork.photoPeytoLake.bubbles)
    
    private var roomProxy: JoinedRoomProxyMock!
    private var clientProxy: ClientProxyMock!
    private var service: ChatBackgroundServiceMock!
    private var viewModel: ChatThemeScreenViewModel!
    
    private var context: ChatThemeScreenViewModel.Context {
        viewModel.context
    }
    
    @Test
    func chatModeShowsTheChatsThemeAndTheDefaultTile() {
        setUpViewModel(theme: ocean, defaultTheme: aurora)
        
        #expect(context.viewState.mode == .chat)
        #expect(context.viewState.current == ocean)
        #expect(context.viewState.firstTileTheme == aurora)
        #expect(context.viewState.firstTileName == UntranslatedL10n.guaChatBackgroundValueDefault)
        #expect(context.viewState.setThemeTitle == UntranslatedL10n.guaChatThemeActionSetTheme)
        #expect(context.viewState.note == UntranslatedL10n.guaChatThemeSharedNote)
        #expect(!context.viewState.current.isStock)
        #expect(context.viewState.sections.map(\.id) == [.featured, .live, .nature, .photos, .patterns, .minimal, .gradients])
    }
    
    @Test
    func defaultModeShowsTheDefaultAndTheClassicTile() {
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        
        #expect(context.viewState.mode == .defaultTheme)
        #expect(context.viewState.current == aurora)
        #expect(context.viewState.firstTileTheme == .stock)
        #expect(context.viewState.firstTileName == UntranslatedL10n.guaChatThemeClassic)
        #expect(context.viewState.setThemeTitle == UntranslatedL10n.guaChatThemeActionSetDefault)
        #expect(context.viewState.note == UntranslatedL10n.guaChatThemeDefaultNote)
        #expect(context.viewState.canChange)
    }
    
    @Test
    func choosingATileOpensThePreviewAndSavesNothing() {
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .selectTheme(aurora))
        
        #expect(context.viewState.bindings.themePreview?.theme == aurora)
        #expect(context.viewState.bindings.themePreview?.shownTheme == aurora)
        #expect(context.viewState.canSave(aurora))
        #expect(!service.setRoomProxyCalled)
        
        context.send(viewAction: .cancelPreview)
        
        #expect(context.viewState.bindings.themePreview == nil)
        #expect(!service.setRoomProxyCalled)
        #expect(context.viewState.current == ocean)
    }
    
    @Test
    func savingThePreviewSetsTheChatTheme() async throws {
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .selectTheme(aurora))
        context.send(viewAction: .setPreviewColorScheme(.dark))
        #expect(context.viewState.bindings.themePreview?.previewColorScheme == .dark)
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .theme(aurora))
        #expect(context.viewState.current == aurora)
        #expect(!service.setDefaultThemeCalled)
    }
    
    @Test
    func theCurrentThemeCannotBeSetAgain() {
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .selectTheme(ocean))
        
        #expect(!context.viewState.canSave(ocean))
    }
    
    @Test
    func defaultTilePreviewsTheDefaultAndRemovesTheChatTheme() async throws {
        setUpViewModel(theme: ocean, defaultTheme: aurora)
        
        context.send(viewAction: .selectFirstTile)
        #expect(context.viewState.bindings.themePreview?.shownTheme == aurora)
        #expect(context.viewState.bindings.themePreview?.theme == .stock)
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .remove)
        #expect(context.viewState.current.contentJSON == "{}")
        #expect(context.viewState.current.isStock)
    }
    
    @Test
    func classicTileClearsTheDefault() async throws {
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        
        context.send(viewAction: .selectFirstTile)
        #expect(context.viewState.bindings.themePreview?.shownTheme == .stock)
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setDefaultThemeReceivedEdit == .remove)
        #expect(!service.setRoomProxyCalled)
    }
    
    @Test
    func defaultModeSavesToTheDefault() async throws {
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        
        context.send(viewAction: .selectTheme(ocean))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setDefaultThemeReceivedEdit == .theme(ocean))
        #expect(context.viewState.current == ocean)
        #expect(!service.setRoomProxyCalled)
    }
    
    @Test
    func bubblePickerKeepsTheWallpaper() async throws {
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .presentBubblePicker)
        #expect(context.viewState.bindings.bubbleChoice == ChatBubblePair(.teal))
        #expect(!context.viewState.canSave(ChatTheme(wallpaper: ocean.wallpaper, bubble: .teal)))
        
        context.send(viewAction: .chooseBubble(.purple))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .bubbles(ChatBubblePair(.purple)))
        #expect(context.viewState.current == ChatTheme(wallpaper: .preset(.ocean), bubble: .purple))
    }
    
    @Test
    func anArtworkTileIsSelectedOnlyWithItsBubblePair() throws {
        setUpViewModel(theme: glassDrops)
        
        let tiles = context.viewState.sections.flatMap(\.themes)
        #expect(tiles.filter(context.viewState.isSelected).count == 2)
        #expect(try #require(context.viewState.sections.first { $0.id == .live }).themes.contains(glassDrops))
        
        setUpViewModel(theme: ChatTheme(wallpaper: .art(.glassDrops), bubble: .purple))
        #expect(!context.viewState.sections.flatMap(\.themes).contains(where: context.viewState.isSelected))
    }
    
    @Test
    func choosingAnArtworkTileSavesItsBubblePair() async throws {
        setUpViewModel(theme: ocean)
        
        let tile = try #require(context.viewState.sections.first { $0.id == .featured }?.themes.first { $0.wallpaper == .art(.glassDrops) })
        #expect(tile == glassDrops)
        context.send(viewAction: .selectTheme(tile))
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .theme(glassDrops))
        #expect(context.viewState.current.contentJSON == #"{"art":"glass-drops","bubble":"purple","bubble_dark":"pink","fallback_preset":"blush","kind":"art","v":1}"#)
    }
    
    @Test
    func bubblePickerClearsTheDarkBubble() async throws {
        setUpViewModel(theme: glassDrops)
        
        context.send(viewAction: .presentBubblePicker)
        #expect(context.viewState.bindings.bubbleChoice == ChatBubblePair(.purple, dark: .pink))
        #expect(!(context.viewState.canSavePickerChoice(glassDrops)))
        context.send(viewAction: .setBubble)
        #expect(!service.setRoomProxyCalled)
        
        context.send(viewAction: .chooseBubble(.purple))
        #expect(context.viewState.bindings.bubbleChoice == ChatBubblePair(.purple))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .bubbles(ChatBubblePair(.purple)))
        let theme = context.viewState.current
        #expect(theme == ChatTheme(wallpaper: .art(.glassDrops), bubble: .purple))
        #expect(theme.bubbleDark == nil)
        #expect(theme.contentJSON == #"{"art":"glass-drops","bubble":"purple","fallback_preset":"blush","kind":"art","v":1}"#)
    }
    
    @Test
    func wallpaperPickerKeepsTheBubblePair() async throws {
        setUpViewModel(theme: glassDrops)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.art(.paperCut)))
        #expect(context.viewState.bindings.wallpaperPreview?.theme == ChatTheme(wallpaper: .art(.paperCut), bubble: .purple, bubbleDark: .pink))
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.isWallpaperPickerPresented)) { !$0 }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .wallpaper(.art(.paperCut)))
        #expect(context.viewState.current == ChatTheme(wallpaper: .art(.paperCut), bubble: .purple, bubbleDark: .pink))
    }
    
    @Test
    func aChatFollowingADefaultArtworkStartsFromItsPair() {
        setUpViewModel(theme: .stock, defaultTheme: glassDrops)
        
        #expect(context.viewState.baseTheme == glassDrops)
        #expect(context.viewState.shownWallpaper == .art(.glassDrops))
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.preset(.night)))
        #expect(context.viewState.bindings.wallpaperPreview?.theme == ChatTheme(wallpaper: .preset(.night), bubble: .purple, bubbleDark: .pink))
    }
    
    @Test
    func anArtworkInAPublicChatThatHidesMediaStillShows() {
        setUpViewModel(theme: glassDrops, joinRule: .public, timelineMediaVisibility: .never)
        
        #expect(context.viewState.isPhotoHidden)
        #expect(context.viewState.shownWallpaper == .art(.glassDrops))
        #expect(context.viewState.shownTheme(saving: glassDrops) == glassDrops)
    }
    
    @Test
    func aPhotoThemeShowsItsCreditToMembersWhoCannotChangeIt() throws {
        setUpViewModel(theme: peytoLake, canChange: false)
        
        #expect(!context.viewState.canChange)
        let credit = try #require(context.viewState.photoCredit)
        #expect(credit == ChatArtwork.photoPeytoLake.credit)
        #expect(credit.author == "Ezra Jeffrey-Comeau")
    }
    
    @Test
    func aChatFollowingADefaultPhotoShowsItsCredit() {
        setUpViewModel(theme: .stock, defaultTheme: peytoLake)
        
        #expect(context.viewState.shownWallpaper == .art(.photoPeytoLake))
        #expect(context.viewState.photoCredit == ChatArtwork.photoPeytoLake.credit)
    }
    
    @Test
    func onlyPhotosHaveACredit() {
        setUpViewModel(theme: glassDrops)
        #expect(context.viewState.photoCredit == nil)
        
        setUpViewModel(theme: ocean)
        #expect(context.viewState.photoCredit == nil)
        
        setUpViewModel(mode: .defaultTheme, defaultTheme: peytoLake)
        #expect(context.viewState.photoCredit == ChatArtwork.photoPeytoLake.credit)
    }
    
    @Test
    func aChatWithAnUnavailablePhotoKeepsItsThemeButShowsNoCreditOrName() {
        let smilingWolf = ChatTheme(wallpaper: .art(.photoManedWolfSmiling), bubbles: ChatArtwork.photoManedWolfSmiling.bubbles)
        setUpViewModel(theme: smilingWolf, canChange: false)
        
        #expect(context.viewState.current == smilingWolf)
        #expect(context.viewState.shownWallpaper == .art(.photoManedWolfSmiling))
        #expect(context.viewState.photoCredit == nil)
        #expect(context.viewState.baseTheme.wallpaper.displayName == ChatBackgroundPreset.mint.name)
    }
    
    @Test
    func changingTheBubbleOfAnUnavailablePhotoKeepsThePhoto() async throws {
        setUpViewModel(theme: ChatTheme(wallpaper: .art(.photoManedWolfSmiling), bubbles: ChatArtwork.photoManedWolfSmiling.bubbles))
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.green))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .bubbles(ChatBubblePair(.green)))
        #expect(context.viewState.current == ChatTheme(wallpaper: .art(.photoManedWolfSmiling), bubble: .green))
    }
    
    @Test
    func standardBubbleWithoutAWallpaperRemovesTheTheme() async throws {
        setUpViewModel(theme: ChatTheme(wallpaper: .none, bubble: .yellow))
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.standard))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .bubbles(.standard))
        #expect(context.viewState.current.contentJSON == "{}")
    }
    
    @Test
    func wallpaperPickerKeepsTheBubble() async throws {
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.preset(.dawn)))
        #expect(context.viewState.bindings.wallpaperPreview?.theme == ChatTheme(wallpaper: .preset(.dawn), bubble: .teal))
        #expect(!service.setRoomProxyCalled)
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.isWallpaperPickerPresented)) { !$0 }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .wallpaper(.preset(.dawn)))
        #expect(context.viewState.current == ChatTheme(wallpaper: .preset(.dawn), bubble: .teal))
        #expect(context.viewState.bindings.wallpaperPreview == nil)
    }
    
    @Test
    func noWallpaperKeepsTheBubble() async throws {
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.none))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.isWallpaperPickerPresented)) { !$0 }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .wallpaper(.none))
        #expect(context.viewState.current.contentJSON == #"{"bubble":"teal","kind":"none","v":1}"#)
    }
    
    @Test
    func aChatFollowingTheDefaultStartsThePickersFromIt() async throws {
        setUpViewModel(theme: .stock, defaultTheme: aurora)
        
        #expect(context.viewState.baseTheme == aurora)
        #expect(context.viewState.shownWallpaper == aurora.wallpaper)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.preset(.dawn)))
        #expect(context.viewState.bindings.wallpaperPreview?.theme == ChatTheme(wallpaper: .preset(.dawn), bubble: .green))
        context.send(viewAction: .cancelPreview)
        context.send(viewAction: .presentBubblePicker)
        #expect(context.viewState.bindings.bubbleChoice == ChatBubblePair(.green))
        #expect(!context.viewState.canSavePickerChoice(aurora))
        context.send(viewAction: .setBubble)
        #expect(!service.setRoomProxyCalled)
        
        context.send(viewAction: .chooseBubble(.blue))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .bubbles(ChatBubblePair(.blue)))
        #expect(context.viewState.current == ChatTheme(wallpaper: .preset(.aurora), bubble: .blue))
    }
    
    @Test
    func keepingWhatAPickerStartsFromSendsNothing() throws {
        setUpViewModel(theme: .stock, defaultTheme: aurora)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.preset(.aurora)))
        let draft = try #require(context.viewState.bindings.wallpaperPreview)
        #expect(draft.theme == aurora)
        #expect(!context.viewState.canSave(draft))
        context.send(viewAction: .savePreview)
        
        context.send(viewAction: .selectTheme(aurora))
        #expect(try context.viewState.canSave(#require(context.viewState.bindings.themePreview)))
        
        #expect(!service.setRoomProxyCalled)
    }
    
    @Test
    func standardBubbleOnAChatWithoutAThemeSendsNothing() {
        setUpViewModel(theme: .stock, defaultTheme: ChatTheme(wallpaper: .photo(.mock), bubble: .blue))
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.standard))
        #expect(!context.viewState.canSavePickerChoice(.stock))
        context.send(viewAction: .setBubble)
        
        #expect(!service.setRoomProxyCalled)
        #expect(context.viewState.bindings.bubbleChoice == .standard)
    }
    
    @Test
    func theDefaultPhotoNeverGoesIntoAChat() async throws {
        setUpViewModel(theme: .stock, defaultTheme: ChatTheme(wallpaper: .photo(.mock), bubble: .pink))
        
        #expect(context.viewState.baseTheme == ChatTheme(wallpaper: .none, bubble: .pink))
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.blue))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .bubbles(ChatBubblePair(.blue)))
        #expect(context.viewState.current.contentJSON == #"{"bubble":"blue","kind":"none","v":1}"#)
    }
    
    @Test
    func noWallpaperThatRemovesTheThemePreviewsTheDefault() {
        let dusk = ChatTheme(wallpaper: .preset(.dusk), bubble: .orange)
        setUpViewModel(theme: ChatTheme(wallpaper: .preset(.aurora)), defaultTheme: dusk)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.none))
        
        #expect(context.viewState.bindings.wallpaperPreview?.theme == .stock)
        #expect(context.viewState.bindings.wallpaperPreview?.shownTheme == dusk)
    }
    
    @Test
    func standardBubbleThatRemovesTheThemePreviewsTheDefault() {
        let dusk = ChatTheme(wallpaper: .preset(.dusk), bubble: .orange)
        setUpViewModel(theme: ChatTheme(wallpaper: .none, bubble: .yellow), defaultTheme: dusk)
        
        #expect(context.viewState.shownTheme(saving: ChatTheme(wallpaper: .none, bubble: .standard)) == dusk)
        #expect(context.viewState.shownTheme(saving: ChatTheme(wallpaper: .none, bubble: .blue)) == ChatTheme(wallpaper: .none, bubble: .blue))
        
        setUpViewModel(mode: .defaultTheme, defaultTheme: ChatTheme(wallpaper: .none, bubble: .yellow))
        #expect(context.viewState.shownTheme(saving: .stock) == .stock)
    }
    
    @Test
    func cancellingTheWallpaperPreviewReturnsToThePicker() {
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.preset(.citrus)))
        context.send(viewAction: .cancelPreview)
        
        #expect(context.viewState.bindings.wallpaperPreview == nil)
        #expect(context.viewState.bindings.isWallpaperPickerPresented)
        #expect(!service.setRoomProxyCalled)
    }
    
    @Test
    func withoutPermissionNothingCanBeSaved() {
        setUpViewModel(theme: ocean, canChange: false)
        
        #expect(!context.viewState.canChange)
        #expect(!context.viewState.canSave(aurora))
    }
    
    @Test
    func aChatPhotoIsHiddenOnlyWhereTheChatHidesIt() {
        setUpViewModel(theme: ChatTheme(wallpaper: .photo(.mock)), joinRule: .public, timelineMediaVisibility: .privateOnly)
        #expect(context.viewState.isPhotoHidden)
        #expect(context.viewState.shownWallpaper == .none)
        
        setUpViewModel(theme: ChatTheme(wallpaper: .photo(.mock)), joinRule: .invite, timelineMediaVisibility: .never)
        #expect(!context.viewState.isPhotoHidden)
        #expect(context.viewState.shownWallpaper == .photo(.mock))
        
        setUpViewModel(mode: .defaultTheme, defaultTheme: ChatTheme(wallpaper: .photo(.mock)), timelineMediaVisibility: .never)
        #expect(!context.viewState.isPhotoHidden)
    }
    
    @Test
    func photoIsPreparedUploadedAndSetWithTheBubble() async throws {
        setUpViewModel(theme: ocean)
        context.send(viewAction: .presentWallpaperPicker)
        
        let prepared = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await prepared.fulfill()
        
        let draft = try #require(context.viewState.bindings.photoDraft)
        #expect(draft.dim == ChatBackground.Photo.defaultDim)
        #expect(draft.upload.width == 2048)
        
        context.send(viewAction: .setPreviewColorScheme(.light))
        #expect(context.viewState.bindings.photoDraft?.previewColorScheme == .light)
        context.send(viewAction: .setPhotoDim(0.6))
        #expect(context.viewState.bindings.photoDraft?.dim == 0.6)
        #expect(context.viewState.bindings.photoDraft?.previewColorScheme == .dark)
        context.send(viewAction: .movePhoto(alignX: -1, alignY: 0.25))
        #expect(context.viewState.bindings.photoDraft?.alignX == 0)
        #expect(context.viewState.bindings.photoDraft?.alignY == 0.25)
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.isWallpaperPickerPresented)) { !$0 }
        context.send(viewAction: .setPhoto)
        try await closed.fulfill()
        
        #expect(clientProxy.uploadMediaDataMimeTypeReceivedArguments?.mimeType == "image/jpeg")
        #expect(clientProxy.uploadMediaDataMimeTypeReceivedArguments?.data == draft.upload.data)
        guard case .wallpaper(.photo(let photo)) = service.setRoomProxyReceivedArguments?.edit else {
            Issue.record("The photo should be sent as a wallpaper edit")
            return
        }
        #expect(context.viewState.current.bubble == .teal)
        #expect(photo.url == "mxc://gua.global/uploaded")
        #expect(photo.mimetype == "image/jpeg")
        #expect(photo.width == 2048)
        #expect(photo.height == 1536)
        #expect(photo.size == draft.upload.data.count)
        #expect(photo.blurhash == draft.upload.blurhash)
        #expect(photo.dim == 0.6)
        #expect(photo.alignX == 0)
        #expect(photo.alignY == 0.25)
        #expect(context.viewState.bindings.photoDraft == nil)
    }
    
    @Test
    func defaultPhotoIsKeptOnThisDeviceWithoutAnUpload() async throws {
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        
        let prepared = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await prepared.fulfill()
        let draft = try #require(context.viewState.bindings.photoDraft)
        context.send(viewAction: .setPhotoDim(0.4))
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 == nil }
        context.send(viewAction: .setPhoto)
        try await closed.fulfill()
        
        let arguments = try #require(service.setLocalDefaultPhotoDimAlignXAlignYReceivedArguments)
        #expect(arguments.upload.data == draft.upload.data)
        #expect(arguments.dim == 0.4)
        #expect(!clientProxy.uploadMediaDataMimeTypeCalled)
        #expect(!service.setDefaultThemeCalled)
        #expect(!service.setRoomProxyCalled)
        #expect(context.viewState.current.wallpaper.photo?.url.hasPrefix("file://") == true)
        #expect(context.viewState.current.bubble == .green)
    }
    
    @Test
    func defaultPhotoIsNotHeldToTheUploadLimit() async throws {
        setUpViewModel(mode: .defaultTheme, maxUploadSize: 1000)
        
        let prepared = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await prepared.fulfill()
        
        #expect(context.viewState.bindings.alertInfo == nil)
        #expect(!clientProxy.maxMediaUploadSizeCalled)
    }
    
    @Test
    func failedLocalDefaultPhotoShowsTheErrorAndKeepsThePhoto() async throws {
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        service.setLocalDefaultPhotoDimAlignXAlignYClosure = { _, _, _, _ in .failure(.failedStoring) }
        
        let prepared = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await prepared.fulfill()
        
        let alert = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        context.send(viewAction: .setPhoto)
        try await alert.fulfill()
        
        #expect(context.viewState.bindings.alertInfo?.id == .failed)
        #expect(context.viewState.bindings.photoDraft != nil)
        #expect(context.viewState.current == aurora)
    }
    
    @Test
    func photoNotesFollowTheMode() {
        setUpViewModel(theme: ocean, defaultTheme: ChatTheme(wallpaper: .photo(.mock)))
        #expect(context.viewState.photoNote == UntranslatedL10n.guaChatBackgroundPhotoNote)
        #expect(context.viewState.photoPrivacyNote == UntranslatedL10n.guaChatBackgroundPhotoPrivacyNote)
        #expect(context.viewState.uploadedPhotoNote == nil)
        
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        #expect(context.viewState.photoNote == UntranslatedL10n.guaChatThemeDefaultPhotoLocalNote)
        #expect(context.viewState.photoPrivacyNote == nil)
        #expect(context.viewState.uploadedPhotoNote == nil)
        
        setUpViewModel(mode: .defaultTheme, defaultTheme: ChatTheme(wallpaper: .photo(.mock)))
        #expect(context.viewState.uploadedPhotoNote == UntranslatedL10n.guaChatThemeDefaultPhotoUploadedNote)
    }
    
    @Test
    func aThemeThisBuildCannotShowIsReplacedEvenByOneThatDrawsTheSame() async throws {
        let shown = ChatTheme(wallpaper: .preset(.night), bubble: .blue)
        setUpViewModel(theme: shown, isThemeUnderstood: false)
        #expect(!context.viewState.isCurrentUnderstood)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.preset(.night)))
        #expect(try context.viewState.canSave(#require(context.viewState.bindings.wallpaperPreview)))
        context.send(viewAction: .cancelPreview)
        
        context.send(viewAction: .selectTheme(shown))
        #expect(try context.viewState.canSave(#require(context.viewState.bindings.themePreview)))
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setRoomProxyReceivedArguments?.edit == .theme(shown))
    }
    
    @Test
    func aDefaultThisBuildCannotShowIsReplacedEvenByTheClassicTileThatDrawsTheSame() async throws {
        setUpViewModel(mode: .defaultTheme, defaultTheme: .stock, isDefaultThemeUnderstood: false)
        
        context.send(viewAction: .selectFirstTile)
        #expect(!context.viewState.isCurrentUnderstood)
        #expect(try context.viewState.canSave(#require(context.viewState.bindings.themePreview)))
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(service.setDefaultThemeReceivedEdit == .remove)
    }
    
    @Test
    func aDefaultThisBuildCannotShowIsReplacedByAWallpaperThatDrawsTheSameButNotByTheSameBubble() async throws {
        let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sessionDirectory) }
        setUpViewModel(mode: .defaultTheme,
                       defaultContent: #"{"art":"future-artwork","bubble":"blue","fallback_preset":"night","kind":"art","v":1}"#,
                       sessionDirectory: sessionDirectory)
        #expect(context.viewState.current == ChatTheme(wallpaper: .preset(.night), bubble: .blue))
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.blue))
        let bubbleSaved = deferFailure(context.observe(\.viewState.bindings.bubbleChoice), timeout: .seconds(1)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await bubbleSaved.fulfill()
        #expect(!clientProxy.setAccountDataTypeContentCalled)
        
        context.send(viewAction: .presentWallpaperPicker)
        
        context.send(viewAction: .selectWallpaper(.preset(.night)))
        #expect(!context.viewState.isCurrentUnderstood)
        let closed = deferFulfillment(context.observe(\.viewState.bindings.wallpaperPreview)) { $0 == nil }
        context.send(viewAction: .savePreview)
        try await closed.fulfill()
        
        #expect(clientProxy.setAccountDataTypeContentReceivedArguments?.content == #"{"bubble":"blue","kind":"preset","preset":"night","v":1}"#)
    }
    
    @Test
    func aThemeThisBuildCannotShowStillNeedsPermission() throws {
        setUpViewModel(theme: ocean, canChange: false, isThemeUnderstood: false)
        
        context.send(viewAction: .selectTheme(ocean))
        
        #expect(try !context.viewState.canSave(#require(context.viewState.bindings.themePreview)))
    }
    
    @Test
    func bubbleChangeKeepsAnArtworkThisBuildDoesNotKnow() async throws {
        let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sessionDirectory) }
        setUpViewModel(roomContent: #"{"art":"future-artwork","bubble":"blue","fallback_preset":"night","kind":"art","v":1}"#,
                       sessionDirectory: sessionDirectory)
        #expect(context.viewState.current == ChatTheme(wallpaper: .preset(.night), bubble: .blue))
        #expect(!context.viewState.isCurrentUnderstood)
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.green))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        let sent = #"{"art":"future-artwork","bubble":"green","fallback_preset":"night","kind":"art","v":1}"#
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == sent)
    }
    
    @Test
    func aChatWhoseOwnThemeThisBuildShowsAsNoThemeStartsThePickersFromIt() async throws {
        let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sessionDirectory) }
        setUpViewModel(roomContent: #"{"kind":"hologram","v":1}"#,
                       defaultContent: #"{"bubble":"purple","kind":"preset","preset":"sky","v":1}"#,
                       sessionDirectory: sessionDirectory)
        #expect(context.viewState.current == .stock)
        #expect(context.viewState.defaultTheme == ChatTheme(wallpaper: .preset(.sky), bubble: .purple))
        #expect(context.viewState.baseTheme == .stock)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.preset(.mint)))
        #expect(context.viewState.bindings.wallpaperPreview?.shownTheme == ChatTheme(wallpaper: .preset(.mint)))
        context.send(viewAction: .cancelPreview)
        
        context.send(viewAction: .presentBubblePicker)
        #expect(context.viewState.bindings.bubbleChoice == .standard)
        #expect(context.viewState.canSavePickerChoice(ChatTheme(wallpaper: .none, bubble: .purple)))
        
        context.send(viewAction: .chooseBubble(.green))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == #"{"bubble":"green","kind":"hologram","v":1}"#)
        #expect(context.viewState.current == ChatTheme(wallpaper: .none, bubble: .green))
    }
    
    @Test
    func aDefaultPhotoThisBuildCannotShowNeverGoesIntoAChat() async throws {
        let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sessionDirectory) }
        setUpViewModel(roomContent: "{}",
                       defaultContent: #"{"fallback_preset":"night","kind":"photo","photo":{"url":"mxc://gua.global/photo"},"v":2}"#,
                       sessionDirectory: sessionDirectory)
        #expect(context.viewState.defaultTheme == ChatTheme(wallpaper: .preset(.night)))
        #expect(context.viewState.baseTheme == .stock)
        #expect(context.viewState.shownWallpaper == .none)
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.blue))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == #"{"bubble":"blue","kind":"none","v":1}"#)
        #expect(context.viewState.current == ChatTheme(wallpaper: .none, bubble: .blue))
    }
    
    @Test
    func discardingThePhotoKeepsTheTheme() async throws {
        setUpViewModel(theme: ocean)
        
        let prepared = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await prepared.fulfill()
        context.send(viewAction: .discardPhoto)
        
        #expect(context.viewState.bindings.photoDraft == nil)
        #expect(!clientProxy.uploadMediaDataMimeTypeCalled)
        #expect(!service.setRoomProxyCalled)
    }
    
    @Test
    func photoOverTheUploadLimitIsRefused() async throws {
        setUpViewModel(theme: .stock, maxUploadSize: 1000)
        
        let alert = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await alert.fulfill()
        
        #expect(context.viewState.bindings.alertInfo?.id == .photoTooLarge)
        #expect(context.viewState.bindings.photoDraft == nil)
    }
    
    @Test
    func unreadablePhotoShowsTheError() async throws {
        setUpViewModel(theme: .stock)
        
        let alert = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        context.send(viewAction: .photoPicked { Data("not a photo".utf8) })
        try await alert.fulfill()
        
        #expect(context.viewState.bindings.alertInfo?.id == .failed)
    }
    
    @Test
    func uploadFailureShowsTheErrorAndKeepsThePhoto() async throws {
        setUpViewModel(theme: .stock)
        clientProxy.uploadMediaDataMimeTypeReturnValue = .failure(.sdkError(ClientProxyMockError.generic))
        
        let prepared = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await prepared.fulfill()
        
        let alert = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        context.send(viewAction: .setPhoto)
        try await alert.fulfill()
        
        #expect(context.viewState.bindings.alertInfo?.id == .failed)
        #expect(!service.setRoomProxyCalled)
        #expect(context.viewState.bindings.photoDraft != nil)
    }
    
    @Test
    func refusedChangeKeepsThePreviewAndRereadsPermissions() async throws {
        setUpViewModel(theme: .stock)
        service.setRoomProxyClosure = { _, _ in .failure(.sdkError(RoomProxyMockError.generic)) }
        (roomProxy.infoPublisher.value.powerLevels as? RoomPowerLevelsProxyMock)?.canOwnUserSendStateEventClosure = { _ in false }
        
        context.send(viewAction: .selectTheme(aurora))
        let permissions = deferFulfillment(context.observe(\.viewState.canChange)) { $0 == false }
        context.send(viewAction: .savePreview)
        try await permissions.fulfill()
        
        #expect(context.viewState.bindings.alertInfo?.id == .failed)
        #expect(context.viewState.bindings.themePreview != nil)
        #expect(context.viewState.current == .stock)
    }
    
    @Test
    func failedDefaultWriteShowsTheError() async throws {
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        service.setDefaultThemeClosure = { _ in .failure(.forbiddenAccess) }
        
        context.send(viewAction: .selectTheme(ocean))
        let alert = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        context.send(viewAction: .savePreview)
        try await alert.fulfill()
        
        #expect(context.viewState.bindings.alertInfo?.id == .failed)
        #expect(context.viewState.canChange)
    }
    
    private func setUpViewModel(mode: ChatThemeScreenViewState.Mode = .chat,
                                theme: ChatTheme = .stock,
                                defaultTheme: ChatTheme = .stock,
                                canChange: Bool = true,
                                joinRule: ElementX.JoinRule = .invite,
                                maxUploadSize: UInt = 100 * 1024 * 1024,
                                timelineMediaVisibility: TimelineMediaVisibility = .always,
                                isThemeUnderstood: Bool = true,
                                isDefaultThemeUnderstood: Bool = true) {
        roomProxy = JoinedRoomProxyMock(.init(id: "!room:gua.global", members: [canChange ? .mockMeAdmin : .mockMe, .mockAlice], joinRule: joinRule))
        clientProxy = ClientProxyMock(.init(timelineMediaVisibility: timelineMediaVisibility, maxMediaUploadSize: maxUploadSize))
        clientProxy.uploadMediaDataMimeTypeReturnValue = .success("mxc://gua.global/uploaded")
        service = ChatBackgroundServiceMock(.init(theme: theme,
                                                  defaultTheme: defaultTheme,
                                                  isThemeUnderstood: isThemeUnderstood,
                                                  isDefaultThemeUnderstood: isDefaultThemeUnderstood))
        viewModel = ChatThemeScreenViewModel(mode: mode == .chat ? .chat(roomProxy) : .defaultTheme,
                                             clientProxy: clientProxy,
                                             chatBackgroundService: service,
                                             userIndicatorController: UserIndicatorControllerMock(),
                                             mediaProvider: nil)
    }
    
    private func setUpViewModel(mode: ChatThemeScreenViewState.Mode = .chat,
                                roomContent: String? = nil,
                                defaultContent: String? = nil,
                                sessionDirectory: URL) {
        setUpViewModel(mode: mode)
        roomProxy.sendStateEventTypeStateKeyContentReturnValue = .success("$sent")
        let cache = InMemoryChatBackgroundCache()
        cache.defaultTheme = defaultContent
        if let roomContent {
            cache.values[roomProxy.id] = ChatBackgroundStoredValue(contentJSON: roomContent, eventID: "$current", timestamp: 1000)
        }
        let defaultThemeSetting = DefaultChatThemeSetting(clientProxy: clientProxy,
                                                          cache: cache,
                                                          localPhotoStore: ChatBackgroundLocalPhotoStore(sessionDataDirectory: sessionDirectory))
        viewModel = ChatThemeScreenViewModel(mode: mode == .chat ? .chat(roomProxy) : .defaultTheme,
                                             clientProxy: clientProxy,
                                             chatBackgroundService: ChatBackgroundService(roomStateClient: RoomStateClientMock(),
                                                                                          cache: cache,
                                                                                          defaultThemeSetting: defaultThemeSetting),
                                             userIndicatorController: UserIndicatorControllerMock(),
                                             mediaProvider: nil)
    }
    
    private nonisolated static func photoData() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000), format: format)
        return renderer.jpegData(withCompressionQuality: 0.8) { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
            UIColor.systemOrange.setFill()
            context.fill(CGRect(x: 1000, y: 1000, width: 1500, height: 800))
        }
    }
}
