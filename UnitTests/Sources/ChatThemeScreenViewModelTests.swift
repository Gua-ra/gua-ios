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
        #expect(context.viewState.title == UntranslatedL10n.guaChatThemeTitle)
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
        #expect(context.viewState.title == UntranslatedL10n.guaChatThemeSettingsTitle)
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
        #expect(tiles.filter(context.viewState.isSelected).count == 1)
        #expect(try #require(context.viewState.sections.first { $0.id == .live }).themes.contains(glassDrops))
        
        setUpViewModel(theme: ChatTheme(wallpaper: .art(.glassDrops), bubble: .purple))
        #expect(!context.viewState.sections.flatMap(\.themes).contains(where: context.viewState.isSelected))
    }
    
    @Test
    func choosingAnArtworkTileSavesItsBubblePair() async throws {
        setUpViewModel(theme: ocean)
        
        let tile = try #require(context.viewState.sections.first { $0.id == .live }?.themes.first { $0.wallpaper == .art(.glassDrops) })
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
    func onlyAPreviewOfAPhotoHasACredit() {
        setUpViewModel(theme: ocean, defaultTheme: peytoLake)
        
        context.send(viewAction: .selectFirstTile)
        #expect(context.viewState.bindings.themePreview?.photoCredit(appColorScheme: .light) == ChatArtwork.photoPeytoLake.credit)
        
        for theme in [glassDrops, ocean] {
            context.send(viewAction: .selectTheme(theme))
            #expect(context.viewState.bindings.themePreview?.theme == theme)
            #expect(context.viewState.bindings.themePreview?.photoCredit(appColorScheme: .light) == nil)
        }
    }
    
    @Test
    func tileLabelsNameThePhotoWithoutItsCredit() {
        defer { Bundle.overrideLocalizations = nil }
        for language in ["en", "pt-BR", "es", "fr"] {
            Bundle.overrideLocalizations = [language]
            for photo in ChatArtwork.allCases.filter(\.isPhoto) {
                let background = ChatBackground.art(photo)
                #expect(background.tileLabel() == background.displayName, "\(photo.id) \(language)")
                #expect(background.tileLabel(name: "Default") == (photo.isAvailable ? "Default, \(photo.name)" : "Default"), "\(photo.id) \(language)")
            }
            #expect(ChatBackground.art(.glassDrops).tileLabel() == "\(ChatArtwork.glassDrops.name), \(UntranslatedL10n.guaChatThemeLiveBadge)")
            #expect(ChatBackground.art(.glassDrops).tileLabel(name: "Default") == "Default, \(UntranslatedL10n.guaChatThemeLiveBadge)")
        }
    }
    
    @Test
    func thePreviewsCreditFollowsItsToggleElseTheApp() throws {
        let photo = ChatArtwork.photoLencoisLagoon
        setUpViewModel(theme: ocean)
        
        context.send(viewAction: .selectTheme(ChatTheme(wallpaper: .art(photo), bubbles: photo.bubbles)))
        let opened = try #require(context.viewState.bindings.themePreview)
        #expect(opened.photoCredit(appColorScheme: .light) == photo.credit)
        #expect(opened.photoCredit(appColorScheme: .dark) == photo.creditDark)
        
        context.send(viewAction: .setPreviewColorScheme(.dark))
        #expect(context.viewState.bindings.themePreview?.photoCredit(appColorScheme: .light) == photo.creditDark)
        
        context.send(viewAction: .setPreviewColorScheme(.light))
        #expect(context.viewState.bindings.themePreview?.photoCredit(appColorScheme: .dark) == photo.credit)
    }
    
    @Test(arguments: [ChatThemeScreenViewState.Mode.chat, .defaultTheme])
    func savingAPreviewWritesTheSameContentWhetherItShowedLightOrDark(mode: ChatThemeScreenViewState.Mode) async throws {
        let photo = ChatArtwork.photoLencoisLagoon
        let theme = ChatTheme(wallpaper: .art(photo), bubbles: photo.bubbles)
        var written = [String?]()
        
        for isDark in [false, true] {
            let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: sessionDirectory) }
            setUpViewModel(mode: mode, sessionDirectory: sessionDirectory)
            
            context.send(viewAction: .selectTheme(theme))
            context.send(viewAction: .setPreviewColorScheme(isDark ? .dark : .light))
            let closed = deferFulfillment(context.observe(\.viewState.bindings.themePreview)) { $0 == nil }
            context.send(viewAction: .savePreview)
            try await closed.fulfill()
            
            written.append(mode == .chat ? roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content : clientProxy.setAccountDataTypeContentReceivedArguments?.content)
        }
        
        #expect(written.first == #"{"art":"photo-lencois-lagoon","bubble":"teal","bubble_dark":"purple","fallback_preset":"sky","kind":"art","v":1}"#)
        #expect(written.last == written.first)
    }
    
    @Test
    func sharingAPhotoWritesTheSameContentWhetherTheEditorShowedLightOrDark() async throws {
        var written = [String?]()
        
        for isDark in [false, true] {
            let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: sessionDirectory) }
            setUpViewModel(sessionDirectory: sessionDirectory)
            try await preparePhoto()
            
            context.send(viewAction: .setPhotoDim(0.6))
            context.send(viewAction: .setPreviewColorScheme(isDark ? .dark : .light))
            let closed = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 == nil }
            context.send(viewAction: .setPhoto)
            context.send(viewAction: .sharePhoto)
            try await closed.fulfill()
            
            written.append(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content)
        }
        
        let content = try #require(written.first ?? nil)
        #expect(content.contains(#""kind":"photo""#) && content.contains(#""dim":60"#))
        #expect(written.last == written.first)
    }
    
    @Test
    func aChatWithAnUnavailablePhotoKeepsItsThemeButShowsNoCreditOrName() {
        let smilingWolf = ChatTheme(wallpaper: .art(.photoManedWolfSmiling), bubbles: ChatArtwork.photoManedWolfSmiling.bubbles)
        setUpViewModel(theme: smilingWolf, canChange: false)
        
        #expect(context.viewState.current == smilingWolf)
        #expect(context.viewState.shownWallpaper == .art(.photoManedWolfSmiling))
        #expect(context.viewState.baseTheme.wallpaper.displayName == ChatBackgroundPreset.mint.name)
        
        context.send(viewAction: .selectTheme(smilingWolf))
        #expect(context.viewState.bindings.themePreview?.theme == smilingWolf)
        #expect(context.viewState.bindings.themePreview?.photoCredit(appColorScheme: .light) == nil)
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
        
        let draft = try await preparePhoto()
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
        context.send(viewAction: .sharePhoto)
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
    func cancellingTheConfirmationSendsNothingAndKeepsTheEditorAsItWas() async throws {
        setUpViewModel(theme: ocean)
        try await preparePhoto()
        context.send(viewAction: .setPhotoDim(0.6))
        context.send(viewAction: .movePhoto(alignX: 0.1, alignY: 0.9))
        context.send(viewAction: .setPreviewColorScheme(.light))
        let draft = try #require(context.viewState.bindings.photoDraft)
        
        context.send(viewAction: .setPhoto)
        #expect(context.viewState.bindings.isPhotoShareConfirmationPresented)
        // Every way of closing the sheet sets its binding.
        context.isPhotoShareConfirmationPresented = false
        // A tap on Share wallpaper can still land while the sheet closes.
        context.send(viewAction: .sharePhoto)
        try await Task.sleep(for: .milliseconds(100))
        
        #expect(!clientProxy.uploadMediaDataMimeTypeCalled)
        #expect(!service.setRoomProxyCalled)
        #expect(context.viewState.bindings.photoDraft == draft)
        
        context.send(viewAction: .setPhoto)
        #expect(context.viewState.bindings.isPhotoShareConfirmationPresented)
    }
    
    @Test
    func sharingTwiceUploadsOnce() async throws {
        setUpViewModel(theme: ocean)
        try await preparePhoto()
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 == nil }
        context.send(viewAction: .setPhoto)
        context.send(viewAction: .sharePhoto)
        #expect(!context.viewState.bindings.isPhotoShareConfirmationPresented)
        context.send(viewAction: .sharePhoto)
        try await closed.fulfill()
        try await Task.sleep(for: .milliseconds(100))
        
        #expect(clientProxy.uploadMediaDataMimeTypeCallsCount == 1)
        #expect(service.setRoomProxyCallsCount == 1)
    }
    
    @Test
    func aPermissionLostBeforeSharingUploadsNothing() async throws {
        setUpViewModel(theme: ocean)
        try await preparePhoto()
        context.send(viewAction: .setPhoto)
        (roomProxy.infoPublisher.value.powerLevels as? RoomPowerLevelsProxyMock)?.canOwnUserSendStateEventClosure = { _ in false }
        
        let alert = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        context.send(viewAction: .sharePhoto)
        try await alert.fulfill()
        
        #expect(context.viewState.bindings.alertInfo?.id == .failed)
        #expect(!context.viewState.canChange)
        #expect(!clientProxy.uploadMediaDataMimeTypeCalled)
        #expect(!service.setRoomProxyCalled)
        #expect(context.viewState.bindings.photoDraft != nil)
    }
    
    @Test
    func aRetryAsksAgainAndReusesTheUploadedPhoto() async throws {
        setUpViewModel(theme: ocean)
        let setTheme = service.setRoomProxyClosure
        service.setRoomProxyClosure = { _, _ in .failure(.sdkError(RoomProxyMockError.generic)) }
        try await preparePhoto()
        
        let alert = deferFulfillment(context.observe(\.viewState.bindings.alertInfo)) { $0 != nil }
        context.send(viewAction: .setPhoto)
        context.send(viewAction: .sharePhoto)
        try await alert.fulfill()
        #expect(clientProxy.uploadMediaDataMimeTypeCallsCount == 1)
        
        service.setRoomProxyClosure = setTheme
        context.alertInfo = nil
        context.send(viewAction: .setPhotoDim(0.2))
        context.send(viewAction: .setPhoto)
        #expect(context.viewState.bindings.isPhotoShareConfirmationPresented)
        #expect(service.setRoomProxyCallsCount == 1)
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 == nil }
        context.send(viewAction: .sharePhoto)
        try await closed.fulfill()
        
        #expect(clientProxy.uploadMediaDataMimeTypeCallsCount == 1)
        #expect(context.viewState.current.wallpaper.photo?.url == "mxc://gua.global/uploaded")
        #expect(context.viewState.current.wallpaper.photo?.dim == 0.2)
        
        try await preparePhoto()
        let secondClosed = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 == nil }
        context.send(viewAction: .setPhoto)
        #expect(context.viewState.bindings.isPhotoShareConfirmationPresented)
        context.send(viewAction: .sharePhoto)
        try await secondClosed.fulfill()
        #expect(clientProxy.uploadMediaDataMimeTypeCallsCount == 2)
    }
    
    @Test
    func theEditorReturnsToTheScreenItWasOpenedFrom() async throws {
        setUpViewModel(theme: ocean)
        #expect(context.viewState.bindings.isScreenTopmost)
        
        try await preparePhoto()
        #expect(!context.viewState.bindings.isScreenTopmost)
        context.send(viewAction: .discardPhoto)
        #expect(context.viewState.bindings.isScreenTopmost)
        
        context.send(viewAction: .presentWallpaperPicker)
        try await preparePhoto()
        #expect(!context.viewState.bindings.isWallpaperPickerTopmost)
        context.send(viewAction: .discardPhoto)
        #expect(context.viewState.bindings.isWallpaperPickerPresented)
        #expect(context.viewState.bindings.isWallpaperPickerTopmost)
    }
    
    @Test
    func defaultPhotoIsKeptOnThisDeviceWithoutAnUpload() async throws {
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        
        let draft = try await preparePhoto()
        context.send(viewAction: .setPhotoDim(0.4))
        
        let closed = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 == nil }
        context.send(viewAction: .setPhoto)
        #expect(!context.viewState.bindings.isPhotoShareConfirmationPresented)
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
    func photoCaptionsAndNotesFollowTheMode() {
        setUpViewModel(theme: ocean, defaultTheme: ChatTheme(wallpaper: .photo(.mock)))
        #expect(context.viewState.photoCaption == UntranslatedL10n.guaChatThemePhotoCaptionChat)
        #expect(context.viewState.choosePhotoCaption == UntranslatedL10n.guaChatThemePhotoCaptionChat)
        #expect(context.viewState.photoEditorNote == nil)
        #expect(context.viewState.uploadedPhotoNote == nil)
        
        setUpViewModel(mode: .defaultTheme, defaultTheme: aurora)
        #expect(context.viewState.photoCaption == UntranslatedL10n.guaChatThemePhotoCaptionDefault)
        #expect(context.viewState.choosePhotoCaption == UntranslatedL10n.guaChatThemePhotoCaptionDefault)
        #expect(context.viewState.photoEditorNote == UntranslatedL10n.guaChatThemePhotoCaptionDefault)
        #expect(context.viewState.uploadedPhotoNote == nil)
    }
    
    @Test
    func anUploadedDefaultPhotoDropsTheCaptionOfChooseAPhoto() {
        setUpViewModel(mode: .defaultTheme, defaultTheme: ChatTheme(wallpaper: .photo(.mock)))
        
        #expect(context.viewState.uploadedPhotoNote == UntranslatedL10n.guaChatThemeDefaultPhotoUploadedNote)
        #expect(context.viewState.choosePhotoCaption == nil)
        #expect(context.viewState.photoCaption == UntranslatedL10n.guaChatThemePhotoCaptionDefault)
        #expect(context.viewState.photoEditorNote == UntranslatedL10n.guaChatThemePhotoCaptionDefault)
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
    func aRetiredArtworkCountsAsTheOneThatReplacedItAndItsIDIsKept() async throws {
        let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sessionDirectory) }
        setUpViewModel(roomContent: #"{"art":"photo-lencois-dunes","bubble":"teal","bubble_dark":"purple","fallback_preset":"graphite","kind":"art","v":1}"#,
                       sessionDirectory: sessionDirectory)
        let tile = ChatTheme(wallpaper: .art(.photoLencoisLagoon), bubbles: ChatArtwork.photoLencoisLagoon.bubbles)
        #expect(context.viewState.isCurrentUnderstood)
        #expect(context.viewState.sections.flatMap(\.themes).filter(context.viewState.isSelected) == [tile])
        #expect(context.viewState.current.displayName(in: .light) == "Lençóis Maranhenses")
        #expect(context.viewState.current.wallpaper.artwork?.credit(for: .dark) == ChatArtwork.photoLencoisLagoon.creditDark)
        
        context.send(viewAction: .selectTheme(tile))
        #expect(try !context.viewState.canSave(#require(context.viewState.bindings.themePreview)))
        context.send(viewAction: .cancelPreview)
        
        context.send(viewAction: .presentWallpaperPicker)
        context.send(viewAction: .selectWallpaper(.art(.photoLencoisLagoon)))
        #expect(try !context.viewState.canSave(#require(context.viewState.bindings.wallpaperPreview)))
        context.send(viewAction: .cancelPreview)
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.green))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        let sent = #"{"art":"photo-lencois-dunes","bubble":"green","fallback_preset":"graphite","kind":"art","v":1}"#
        #expect(roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content == sent)
        #expect(context.viewState.baseTheme.wallpaper == .art(.photoLencoisLagoon))
        #expect(!context.viewState.sections.flatMap(\.themes).contains(where: context.viewState.isSelected))
    }
    
    @Test(arguments: ChatArtwork.aliases.keys.sorted() + ["river-bends"], [ChatThemeScreenViewState.Mode.chat, .defaultTheme])
    func aRetiredIDOpensAsWhatReplacedItAndABubbleChangeKeepsIt(id: String, mode: ChatThemeScreenViewState.Mode) async throws {
        let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sessionDirectory) }
        func content(bubble: String) -> String {
            #"{"art":"\#(id)","bubble":"\#(bubble)","fallback_preset":"mint","kind":"art","v":1}"#
        }
        setUpViewModel(mode: mode, roomContent: mode == .chat ? content(bubble: "teal") : nil,
                       defaultContent: mode == .defaultTheme ? content(bubble: "teal") : nil, sessionDirectory: sessionDirectory)
        let wallpaper: ChatBackground = ChatArtwork.aliases[id].map { .art($0) } ?? .preset(.mint)
        #expect(context.viewState.baseTheme == ChatTheme(wallpaper: wallpaper, bubble: .teal))
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.green))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        let sent = mode == .chat ? roomProxy.sendStateEventTypeStateKeyContentReceivedArguments?.content : clientProxy.setAccountDataTypeContentReceivedArguments?.content
        #expect(sent == content(bubble: "green"))
        #expect(context.viewState.baseTheme == ChatTheme(wallpaper: wallpaper, bubble: .green))
    }
    
    @Test
    func aChatFollowingADefaultWithARetiredArtworkCopiesItsID() async throws {
        let sessionDirectory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: sessionDirectory) }
        setUpViewModel(defaultContent: #"{"art":"photo-yukon-sun","bubble":"orange","bubble_dark":"blue","fallback_preset":"sky","kind":"art","v":1}"#,
                       sessionDirectory: sessionDirectory)
        #expect(context.viewState.baseTheme == ChatTheme(wallpaper: .art(.photoYukonTrail), bubble: .orange, bubbleDark: .blue))
        
        context.send(viewAction: .presentBubblePicker)
        context.send(viewAction: .chooseBubble(.green))
        let closed = deferFulfillment(context.observe(\.viewState.bindings.bubbleChoice)) { $0 == nil }
        context.send(viewAction: .setBubble)
        try await closed.fulfill()
        
        let sent = #"{"art":"photo-yukon-sun","bubble":"green","fallback_preset":"sky","kind":"art","v":1}"#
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
        context.send(viewAction: .sharePhoto)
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
        let roomStateClient = RoomStateClientMock()
        roomStateClient.chatBackgroundRoomIDReturnValue = .notFound
        if let roomContent {
            let stored = ChatBackgroundStoredValue(contentJSON: roomContent, eventID: "$current", timestamp: 1000)
            cache.values[roomProxy.id] = stored
            roomStateClient.chatBackgroundRoomIDReturnValue = .found(stored)
        }
        let defaultThemeSetting = DefaultChatThemeSetting(clientProxy: clientProxy,
                                                          cache: cache,
                                                          localPhotoStore: ChatBackgroundLocalPhotoStore(sessionDataDirectory: sessionDirectory))
        viewModel = ChatThemeScreenViewModel(mode: mode == .chat ? .chat(roomProxy) : .defaultTheme,
                                             clientProxy: clientProxy,
                                             chatBackgroundService: ChatBackgroundService(clientProxy: clientProxy,
                                                                                          roomStateClient: roomStateClient,
                                                                                          cache: cache,
                                                                                          defaultThemeSetting: defaultThemeSetting),
                                             userIndicatorController: UserIndicatorControllerMock(),
                                             mediaProvider: nil)
    }
    
    @discardableResult
    private func preparePhoto() async throws -> ChatBackgroundPhotoDraft {
        let prepared = deferFulfillment(context.observe(\.viewState.bindings.photoDraft)) { $0 != nil }
        context.send(viewAction: .photoPicked { Self.photoData() })
        try await prepared.fulfill()
        return try #require(context.viewState.bindings.photoDraft)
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
