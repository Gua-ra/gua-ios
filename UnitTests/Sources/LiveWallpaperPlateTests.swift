//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Metal
import MetalKit
import SwiftUI
import Testing

@Suite(.enabled(if: LiveWallpaperShader.device != nil, "The simulator has no Metal device, so the live wallpapers can't be drawn."))
final class LiveWallpaperPlateTests {
    private static let files = (light: "plate-test-light.webp", dark: "plate-test-dark.webp")
    
    private let clock = ManualClock()
    private let conditions: LiveWallpaperConditions
    private let decoder = PausedDecoder()
    private let windows = TestWindows()
    
    init() {
        conditions = LiveWallpaperConditions(thermalState: .nominal, clock: clock)
    }
    
    @Test
    func theRequestFollowsTheAppearanceAndTheLongerSide() async throws {
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 637, height: 1381))
        plate.load(isDark: false, size: CGSize(width: 637, height: 1381))
        plate.load(isDark: true, size: CGSize(width: 637, height: 1381))
        plate.load(isDark: true, size: .zero)
        
        try await waitUntil { decoder.requests.count == 2 }
        #expect(decoder.requests == [.init(file: "plate-test-light.webp", maxPixelSize: 1381), .init(file: "plate-test-dark.webp", maxPixelSize: 1381)])
    }
    
    @Test
    func anotherSizeKeepsThePictureUntilTheNewOneIsReady() async throws {
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 10, height: 20))
        let small = try await decoder.finish(0)
        try await waitUntil { plate.texture === small }
        
        plate.load(isDark: false, size: CGSize(width: 20, height: 40))
        #expect(plate.texture === small)
        let large = try await decoder.finish(1)
        try await waitUntil { plate.texture === large }
    }
    
    @Test
    func theOtherAppearancesPictureNeverShows() async throws {
        let plate = makePlate()
        let size = CGSize(width: 10, height: 20)
        plate.load(isDark: false, size: size)
        try await decoder.finish(0)
        try await waitUntil { plate.texture != nil }
        
        plate.load(isDark: true, size: size)
        #expect(plate.texture == nil)
        
        // Switched back before the dark picture was ready, which then arrives last.
        plate.load(isDark: false, size: size)
        let light = try await decoder.finish(2)
        try await waitUntil { plate.texture === light }
        try await decoder.finish(1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(plate.texture === light)
    }
    
    @Test
    func aReleasedPlateHoldsNothingWhenItsPictureArrives() async throws {
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 10, height: 20))
        try await waitUntil { decoder.requests.count == 1 }
        plate.release()
        try await decoder.finish(0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(plate.texture == nil)
    }
    
    @Test
    func replacedAndReleasedRequestsEndWithoutDecodingOrFailing() async throws {
        var decodedSizes: [Int] = []
        var endedCount = 0
        let plate = LiveWallpaperPlate(artwork: .silk, files: Self.files, conditions: conditions) { request in
            defer { endedCount += 1 }
            let texture = try await makeTestPlate(request.file, maxPixelSize: request.maxPixelSize)
            decodedSizes.append(request.maxPixelSize)
            return texture
        }
        
        for height in 20...25 {
            plate.load(isDark: false, size: CGSize(width: 10, height: height))
        }
        try await waitUntil { endedCount == 6 && plate.texture != nil }
        #expect(decodedSizes == [25])
        #expect(plate.texture?.height == 25)
        
        plate.load(isDark: true, size: CGSize(width: 10, height: 25))
        plate.release()
        try await waitUntil { endedCount == 7 }
        #expect(decodedSizes == [25])
        #expect(conditions.unavailableArtworks.isEmpty)
    }
    
    @Test
    func aPlateThatFailsKeepsItsArtworkStillInTheChatAndTheGallery() async throws {
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        thumbnails.policy = WallpaperMotionPolicy()
        #expect(thumbnails.canAnimate(.silk))
        
        let plate = makePlate()
        plate.load(isDark: false, size: CGSize(width: 10, height: 20))
        try await decoder.fail(0)
        
        try await waitUntil { conditions.unavailableArtworks == [.silk] }
        #expect(plate.texture == nil)
        #expect(conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false).motion == .still)
        #expect(!thumbnails.canAnimate(.silk))
        #expect(thumbnails.canAnimate(.ipe))
    }
    
    @Test
    func theChatShowsTheStillUntilThePlateIsReady() async throws {
        let chat = try showChat()
        let stillTime = try #require(ChatArtwork.ipe.stillTime.map(Float.init))
        
        try await waitUntil { decoder.requests.count == 1 }
        try await Task.sleep(for: .milliseconds(300))
        #expect(!chat.hasDrawnFrame)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame && chat.clock.time(at: CACurrentMediaTime()) > stillTime }
        
        chat.isDark = true
        #expect(!chat.hasDrawnFrame)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!chat.hasDrawnFrame)
        #expect(chat.clock.time(at: CACurrentMediaTime()) == stillTime)
        try await decoder.finish(1)
        try await waitUntil { chat.hasDrawnFrame }
        
        chat.frame.size = CGSize(width: 300, height: 600)
        try await waitUntil { decoder.requests.count == 3 }
        #expect(chat.hasDrawnFrame)
    }
    
    @Test
    func theChatKeepsItsFrameAndClockWhileTheSystemPicturesBothAppearances() async throws {
        let chat = try showChat()
        let metalView = try #require(chat.subviews.first)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        let scene = chat.window?.windowScene
        
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
        NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)
        let held = chat.clock.time(at: CACurrentMediaTime())
        chat.isDark = true
        #expect(metalView.isHidden)
        chat.frame.size = CGSize(width: 300, height: 600)
        chat.layoutIfNeeded()
        chat.isDark = false
        #expect(!metalView.isHidden && metalView.alpha == 1)
        #expect(chat.clock.time(at: CACurrentMediaTime()) == held)
        
        NotificationCenter.default.post(name: UIScene.willEnterForegroundNotification, object: scene)
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        try await waitUntil { decoder.requests.count == 2 && chat.clock.time(at: CACurrentMediaTime()) > held }
        #expect(decoder.requests.map(\.file) == [Self.files.light, Self.files.light])
        #expect(chat.hasDrawnFrame)
    }
    
    @Test
    func theChatKeepsItsFrameAndClockWhileTheSystemPicturesBothAppearancesWithoutAPlate() async throws {
        let chat = try await showLiveChat()
        let metalView = try #require(chat.subviews.first)
        try await waitUntil { chat.hasDrawnFrame }
        let scene = chat.window?.windowScene
        
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
        NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)
        let held = chat.clock.time(at: CACurrentMediaTime())
        let heldFrame = chat.drawnFrame
        chat.isDark = true
        #expect(metalView.isHidden && chat.hasDrawnFrame)
        chat.frame.size = CGSize(width: 300, height: 600)
        chat.layoutIfNeeded()
        chat.isDark = false
        #expect(!metalView.isHidden && metalView.alpha == 1 && chat.hasDrawnFrame)
        #expect(chat.clock.time(at: CACurrentMediaTime()) == held)
        #expect(chat.drawnFrame == heldFrame)
        
        // An appearance that stays changed shows only with a frame drawn in it at the held time, once the GPU may be used.
        chat.isDark = true
        NotificationCenter.default.post(name: UIScene.willEnterForegroundNotification, object: scene)
        #expect(!metalView.isHidden && chat.hasDrawnFrame)
        #expect(chat.drawnFrame?.isDark == true && chat.drawnFrame?.time == held)
        
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        try await waitUntil { chat.clock.time(at: CACurrentMediaTime()) > held }
        #expect(chat.hasDrawnFrame && metalView.alpha == 1)
    }
    
    @Test
    func theChatKeepsItsFrameAndClockOutOfItsWindowWithoutAPlate() async throws {
        let chat = try await showLiveChat()
        let metalView = try #require(chat.subviews.first)
        let container = try #require(chat.superview)
        try await waitUntil { chat.hasDrawnFrame }
        
        // As under a screen pushed over the chat.
        chat.removeFromSuperview()
        let held = chat.clock.time(at: CACurrentMediaTime())
        chat.isDark = true
        #expect(metalView.isHidden && chat.hasDrawnFrame)
        
        container.addSubview(chat)
        #expect(!metalView.isHidden && metalView.alpha == 1 && chat.hasDrawnFrame)
        #expect(chat.drawnFrame?.isDark == true && chat.drawnFrame?.time == held)
    }
    
    @Test
    func theWholeDrawableIsDrawnWhileTheSizeChanges() async throws {
        let chat = try await showLiveChat()
        let metalView = try #require(chat.subviews.first)
        try await waitUntil { chat.hasDrawnFrame && chat.drawnFrame?.scissor != nil }
        
        let landscape = CGSize(width: 400, height: 200)
        chat.resizeDuration = 60
        chat.frame.size = landscape
        chat.layoutIfNeeded()
        // The portrait frame holds all that landscape shows.
        #expect(chat.hasDrawnFrame && metalView.alpha == 1)
        try await waitUntil { chat.drawnFrame?.layout.viewSize == landscape }
        #expect(chat.drawnFrame?.scissor == nil)
        
        chat.resizeDuration = 0
        chat.frame.size = CGSize(width: 200, height: 400)
        chat.layoutIfNeeded()
        #expect(chat.hasDrawnFrame && metalView.alpha == 1)
        try await waitUntil { chat.drawnFrame?.scissor != nil }
    }
    
    @Test
    func aFrameWithoutWhatTheNewSizeShowsIsReplacedTogetherWithTheSizeChange() async throws {
        let chat = try await showLiveChat(size: CGSize(width: 400, height: 200))
        let metalView = try #require(chat.subviews.first as? MTKView)
        try await waitUntil { chat.hasDrawnFrame && chat.drawnFrame?.scissor != nil }
        
        let portrait = CGSize(width: 200, height: 400)
        chat.frame.size = portrait
        chat.layoutIfNeeded()
        #expect(chat.hasDrawnFrame && metalView.alpha == 1 && !metalView.presentsWithTransaction)
        #expect(chat.drawnFrame?.layout.viewSize == portrait && chat.drawnFrame?.scissor == nil)
    }
    
    @Test
    func aFrameThatCantBeReplacedGivesWayToTheStillAtOnce() async throws {
        let chat = try await showLiveChat(size: CGSize(width: 400, height: 200))
        let metalView = try #require(chat.subviews.first)
        try await waitUntil { chat.hasDrawnFrame && chat.drawnFrame?.scissor != nil }
        let scene = chat.window?.windowScene
        
        // Nothing can be drawn in the background.
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
        NotificationCenter.default.post(name: UIScene.didEnterBackgroundNotification, object: scene)
        let portrait = CGSize(width: 200, height: 400)
        UIView.animate(withDuration: 1) {
            chat.frame.size = portrait
            chat.layoutIfNeeded()
        }
        #expect(!chat.hasDrawnFrame && metalView.alpha == 0)
        #expect(metalView.layer.animation(forKey: "opacity") == nil)
        
        NotificationCenter.default.post(name: UIScene.willEnterForegroundNotification, object: scene)
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        try await waitUntil { chat.hasDrawnFrame && metalView.alpha == 1 }
        #expect(chat.drawnFrame?.layout.viewSize == portrait)
    }
    
    @Test
    func theClockStartsWithTheFirstFrameThatIsDrawn() async throws {
        _ = try #require(await LiveWallpaperPipelines.shared.pipeline(for: .rainOnGlass))
        let stillTime = try #require(ChatArtwork.rainOnGlass.stillTime.map(Float.init))
        let chat = ChatLiveWallpaperUIView(artwork: .rainOnGlass, parallax: nil, plate: nil, conditions: conditions)
        let metalView = try #require(chat.subviews.first as? MTKView)
        // Only the test asks for frames.
        metalView.delegate = nil
        chat.policy = WallpaperMotionPolicy()
        try show(chat, size: CGSize(width: 200, height: 400))
        try await waitUntil { !metalView.isPaused }
        
        // A view without a device has no drawable to draw into.
        chat.draw(in: MTKView())
        #expect(chat.drawnFrame == nil)
        #expect(chat.clock.time(at: CACurrentMediaTime() + 1) == stillTime)
        
        metalView.delegate = chat
        try await waitUntil { chat.hasDrawnFrame && chat.clock.time(at: CACurrentMediaTime()) > stillTime }
    }
    
    @Test
    func theChatHoldsItsLastFrameWhenItsFramesAreTooSlow() async throws {
        let chat = try await showLiveChat()
        let metalView = try #require(chat.subviews.first as? MTKView)
        try await waitUntil { chat.hasDrawnFrame }
        
        chat.watchdog = WallpaperFrameWatchdog(limit: 0)
        try await waitUntil { conditions.hasSlowFrames }
        #expect(chat.hasDrawnFrame && metalView.alpha == 1 && metalView.isPaused)
        let held = chat.clock.time(at: CACurrentMediaTime())
        try await Task.sleep(for: .milliseconds(100))
        #expect(chat.clock.time(at: CACurrentMediaTime()) == held)
    }
    
    @Test
    func theChatFadesFromItsLastFrameToTheStillWhenTheDeviceGetsHot() async throws {
        let window = try await showLiveChatScreen()
        try await waitUntil { window.liveChats.first?.hasDrawnFrame == true }
        let chat = try #require(window.liveChats.first)
        let metalView = try #require(chat.subviews.first as? MTKView)
        
        conditions.updateThermalState(.serious)
        try await waitUntil { metalView.isPaused }
        #expect(window.liveChats.first === chat && chat.hasDrawnFrame && metalView.alpha == 1)
        try await waitUntil { window.liveChats.isEmpty }
    }
    
    @Test
    func aChatTheDeviceStopsHoldsItsFrameAndLeavesTheTiltUntilMotionComesBack() async throws {
        let chat = try await showLiveChat(parallax: WallpaperParallax())
        let metalView = try #require(chat.subviews.first as? MTKView)
        try await waitUntil { chat.hasDrawnFrame }
        #expect(chat.isTilting)
        
        // SwiftUI passes no policy to a view it fades out.
        conditions.updateThermalState(.serious)
        try await waitUntil { metalView.isPaused }
        #expect(!chat.isTilting && chat.hasDrawnFrame && metalView.alpha == 1)
        let held = chat.clock.time(at: CACurrentMediaTime())
        try await Task.sleep(for: .milliseconds(100))
        #expect(chat.clock.time(at: CACurrentMediaTime()) == held)
        
        conditions.updateThermalState(.fair)
        await clock.waitForScheduledSleep()
        clock.advance(by: LiveWallpaperConditions.thermalCoolDown)
        try await waitUntil { !metalView.isPaused && chat.clock.time(at: CACurrentMediaTime()) > held }
        #expect(chat.isTilting)
        #expect(chat.clock.time(at: CACurrentMediaTime()) < held + 1)
    }
    
    @Test
    func theChatMovesAgainWhenMotionComesBackDuringTheFade() async throws {
        let window = try await showLiveChatScreen()
        try await waitUntil { window.liveChats.first?.hasDrawnFrame == true }
        let chat = try #require(window.liveChats.first)
        let metalView = try #require(chat.subviews.first as? MTKView)
        
        conditions.updateThermalState(.serious)
        try await waitUntil { metalView.isPaused }
        conditions.updateThermalState(.fair)
        await clock.waitForScheduledSleep()
        clock.advance(by: LiveWallpaperConditions.thermalCoolDown)
        
        try await waitUntil { window.liveChats.count == 1 && window.liveChats.allSatisfy(\.isMoving) }
    }
    
    @Test
    func aCoveredChatMovesAgainWhenMotionCameBackWhileItWasCovered() async throws {
        let window = try await showLiveChatScreen()
        try await waitUntil { window.liveChats.first?.hasDrawnFrame == true }
        let chat = try #require(window.liveChats.first)
        let metalView = try #require(chat.subviews.first as? MTKView)
        let screen = try #require(window.rootViewController)
        
        window.rootViewController = UIViewController()
        conditions.updateThermalState(.serious)
        try await waitUntil { metalView.isPaused }
        conditions.updateThermalState(.fair)
        await clock.waitForScheduledSleep()
        clock.advance(by: LiveWallpaperConditions.thermalCoolDown)
        try await waitUntil { conditions.thermalState == .fair }
        try await Task.sleep(for: .milliseconds(100))
        
        window.rootViewController = screen
        try await waitUntil { window.liveChats.count == 1 && window.liveChats.allSatisfy(\.isMoving) }
    }
    
    @Test
    func aRunningChatDrawsItsFirstFrameInTheNewAppearanceWithTheChange() async throws {
        let chat = try await showLiveChat()
        let metalView = try #require(chat.subviews.first as? MTKView)
        try await waitUntil { chat.isMoving }
        
        for isDark in [true, false] {
            chat.isDark = isDark
            #expect(chat.drawnFrame?.isDark == isDark && chat.drawnFrame?.isShownWithTransaction == true)
            #expect(chat.hasDrawnFrame && metalView.alpha == 1 && !metalView.isHidden && !metalView.presentsWithTransaction)
        }
    }
    
    @Test
    func aPausedChatDrawsItsFrameInTheNewAppearanceWithTheChange() async throws {
        let chat = try await showLiveChat()
        let metalView = try #require(chat.subviews.first as? MTKView)
        try await waitUntil { chat.hasDrawnFrame }
        chat.policy = WallpaperMotionPolicy(isOnScreen: false)
        try await waitUntil { metalView.isPaused }
        let held = chat.clock.time(at: CACurrentMediaTime())
        
        chat.isDark = true
        #expect(chat.drawnFrame?.isDark == true && chat.drawnFrame?.isShownWithTransaction == true)
        #expect(chat.drawnFrame?.time == held && metalView.isPaused)
    }
    
    @Test
    func theSystemsAppearanceChangeHoldsTheFramesTheChatPresentsOnItsOwn() async throws {
        let chat = try await showLiveChat(windowStyle: .light)
        let window = try #require(chat.window)
        try await waitUntil { chat.isMoving }
        chat.appearanceHold = 2
        
        try changeAppearance(of: window)
        chat.isDark = true
        let changed = try #require(chat.drawnFrame)
        #expect(changed.isDark && changed.isShownWithTransaction)
        try await Task.sleep(for: .milliseconds(300))
        #expect(chat.drawnFrame == changed)
        try await waitUntil { chat.drawnFrame.map { $0.time > changed.time && !$0.isShownWithTransaction } == true }
    }
    
    @Test
    func thePreviewsAppearanceChangeHoldsNoFrame() async throws {
        let chat = try await showLiveChat()
        try await waitUntil { chat.isMoving }
        chat.appearanceHold = 60
        
        chat.isDark = true
        let changed = try #require(chat.drawnFrame)
        #expect(changed.isDark && changed.isShownWithTransaction)
        try await waitUntil { chat.drawnFrame.map { $0.time > changed.time } == true }
    }
    
    @Test
    func aChatThatCantDrawInTheNewAppearanceGivesWayToTheStillWithTheChange() async throws {
        let chat = try await showLiveChat()
        let metalView = try #require(chat.subviews.first as? MTKView)
        try await waitUntil { chat.hasDrawnFrame }
        conditions.updateThermalState(.serious)
        try await waitUntil { metalView.isPaused }
        #expect(chat.hasDrawnFrame && metalView.alpha == 1)
        
        chat.isDark = true
        #expect(chat.drawnFrame?.isDark == false && !chat.hasDrawnFrame && metalView.alpha == 0)
    }
    
    @Test
    func aPlateFrameGivesWayWithTheSystemsAppearanceChangeAndStaysAwayWhileItIsHeld() async throws {
        let chat = try showChat(windowStyle: .light)
        let window = try #require(chat.window)
        let metalView = try #require(chat.subviews.first as? MTKView)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        chat.appearanceHold = 2
        
        try changeAppearance(of: window)
        UIView.animate(withDuration: 1) {
            chat.isDark = true
        }
        #expect(!chat.hasDrawnFrame && metalView.alpha == 0 && metalView.layer.animation(forKey: "opacity") == nil)
        try await decoder.finish(1)
        try await Task.sleep(for: .milliseconds(300))
        #expect(chat.drawnFrame?.isDark == false && !chat.hasDrawnFrame)
        try await waitUntil { chat.hasDrawnFrame && chat.drawnFrame?.isDark == true }
    }
    
    @Test
    func aChangeTheSceneAppliesOnceActiveAgainHoldsNoFrame() async throws {
        let chat = try showChat(windowStyle: .light)
        let window = try #require(chat.window)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        chat.appearanceHold = 60
        let scene = window.windowScene
        
        // Control Center over the app, where the system fades before the scene is active again.
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
        try changeAppearance(of: window)
        chat.isDark = true
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
        try await decoder.finish(1)
        try await waitUntil { chat.hasDrawnFrame && chat.drawnFrame?.isDark == true }
    }
    
    @Test
    func reduceMotionCutsFromTheLiveFrameToTheStill() async throws {
        _ = try #require(await LiveWallpaperPipelines.shared.pipeline(for: .rainOnGlass))
        let composer = ChatWallpaperComposer()
        let controller = UIHostingController(rootView: liveChatScreen(composer: composer, reducesMotion: false))
        let window = try windows.show(controller)
        try await waitUntil { window.liveChats.first?.hasDrawnFrame == true }
        
        controller.rootView = liveChatScreen(composer: composer, reducesMotion: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(window.liveChats.isEmpty)
    }
    
    @Test
    func theChatTakesAnAppearanceChangedInTheBackgroundOnceItIsBack() async throws {
        let chat = try showChat()
        let stillTime = try #require(ChatArtwork.ipe.stillTime.map(Float.init))
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame && chat.clock.time(at: CACurrentMediaTime()) > stillTime }
        
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: chat.window?.windowScene)
        chat.isDark = true
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: chat.window?.windowScene)
        #expect(!chat.hasDrawnFrame)
        #expect(chat.clock.time(at: CACurrentMediaTime()) == stillTime)
        
        try await decoder.finish(1)
        #expect(decoder.requests.map(\.file) == [Self.files.light, Self.files.dark])
        try await waitUntil { chat.hasDrawnFrame && chat.subviews.first?.isHidden == false }
    }
    
    @Test
    func theStillTakesOverTheTiltOfAFrameHiddenInTheBackground() async throws {
        let parallax = WallpaperParallax()
        let chat = try showChat(parallax: parallax)
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        parallax.apply(SIMD2(0.5, -0.5), movesStill: false)
        
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: chat.window?.windowScene)
        #expect(parallax.tilt == .zero)
        chat.isDark = true
        #expect(parallax.tilt == SIMD2(0.5, -0.5))
    }
    
    @Test
    func theChatFadesThroughTheStillWhereItsTimeRestarts() async throws {
        let parallax = WallpaperParallax()
        let chat = try showChat(parallax: parallax)
        let metalView = try #require(chat.subviews.first)
        chat.clock = LiveWallpaperClock(stillTime: LiveWallpaperClock.period - 0.9)
        try await decoder.finish(0)
        
        try await waitUntil { chat.hasDrawnFrame && metalView.alpha < 1 }
        // Only once the frame shows, so nothing but the fade can move the still.
        parallax.apply(SIMD2(0.5, -0.5), movesStill: false)
        #expect(parallax.tilt == .zero)
        try await waitUntil { parallax.tilt == SIMD2(0.5, -0.5) }
        try await waitUntil { metalView.alpha == 1 }
        #expect(chat.clock.time(at: CACurrentMediaTime()) < 60)
    }
    
    @Test
    func theChatShowsTheStillWhenAPlateFailsAfterTheFirstFrame() async throws {
        let chat = try showChat()
        try await decoder.finish(0)
        try await waitUntil { chat.hasDrawnFrame }
        
        chat.frame.size = CGSize(width: 300, height: 600)
        try await decoder.fail(1)
        try await waitUntil { !conditions.unavailableArtworks.isEmpty }
        chat.policy = conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false)
        #expect(!chat.hasDrawnFrame && chat.subviews.first?.alpha == 0)
        // A frame that was still being drawn must not bring it back.
        try await Task.sleep(for: .milliseconds(100))
        #expect(!chat.hasDrawnFrame)
    }
    
    @Test
    func aTileDecodesItsPlateAtItsOwnSizeAndDropsItWhenStopped() async throws {
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        thumbnails.policy = WallpaperMotionPolicy()
        let plate = makePlate()
        let tile = LiveThumbnailUIView(artwork: .silk, thumbnails: thumbnails, plate: plate, pipelines: makePipelines())
        try show(tile, size: CGSize(width: 84, height: 149))
        
        try await waitUntil { decoder.requests.count == 1 }
        let layout = LiveWallpaperLayout(artwork: .silk, viewSize: tile.bounds.size, displayScale: tile.traitCollection.displayScale, resolution: 1)
        #expect(decoder.requests[0].maxPixelSize == Int(layout.drawableSize.height))
        try await Task.sleep(for: .milliseconds(200))
        #expect(tile.isStarting && tile.surface?.alpha == 0)
        
        try await decoder.finish(0)
        try await waitUntil { tile.surface?.alpha == 1 }
        
        tile.removeFromSuperview()
        #expect(plate.texture == nil)
    }
    
    @Test
    func aPausedTileResizedInTheOtherAppearanceKeepsItsOwnPlate() async throws {
        let thumbnails = LiveThumbnails(isEnabled: true, conditions: conditions)
        thumbnails.policy = WallpaperMotionPolicy()
        let tile = LiveThumbnailUIView(artwork: .silk, thumbnails: thumbnails, plate: makePlate(), pipelines: makePipelines())
        try show(tile, size: CGSize(width: 84, height: 149))
        try await decoder.finish(0)
        try await waitUntil { tile.surface?.alpha == 1 }
        
        thumbnails.policy = WallpaperMotionPolicy(isCovered: true)
        tile.isDark = true
        tile.frame.size = CGSize(width: 96, height: 170)
        tile.layoutIfNeeded()
        tile.isDark = false
        try await waitUntil { decoder.requests.count == 2 }
        #expect(decoder.requests.map(\.file) == [Self.files.light, Self.files.light])
        #expect(tile.isReady)
    }
    
    private func makePlate() -> LiveWallpaperPlate {
        LiveWallpaperPlate(artwork: .silk, files: Self.files, conditions: conditions, decode: decoder.decode)
    }
    
    private func makePipelines() -> LiveWallpaperPipelines {
        LiveWallpaperPipelines(conditions: conditions) { _ in try await makePlateTestPipeline() }
    }
    
    private func showChat(parallax: WallpaperParallax? = nil, windowStyle: UIUserInterfaceStyle = .unspecified) throws -> ChatLiveWallpaperUIView {
        let chat = ChatLiveWallpaperUIView(artwork: .ipe, parallax: parallax, plate: makePlate(), pipelines: makePipelines())
        chat.policy = WallpaperMotionPolicy()
        try show(chat, size: CGSize(width: 200, height: 400), windowStyle: windowStyle)
        return chat
    }
    
    /// Rain on Glass draws everything with its own shader, without a plate.
    private func showLiveChat(size: CGSize = CGSize(width: 200, height: 400),
                              parallax: WallpaperParallax? = nil,
                              windowStyle: UIUserInterfaceStyle = .unspecified) async throws -> ChatLiveWallpaperUIView {
        _ = try #require(await LiveWallpaperPipelines.shared.pipeline(for: .rainOnGlass))
        let chat = ChatLiveWallpaperUIView(artwork: .rainOnGlass, parallax: parallax, plate: nil, conditions: conditions)
        chat.policy = WallpaperMotionPolicy()
        try show(chat, size: size, windowStyle: windowStyle)
        return chat
    }
    
    private func showLiveChatScreen() async throws -> UIWindow {
        _ = try #require(await LiveWallpaperPipelines.shared.pipeline(for: .rainOnGlass))
        return try windows.show(UIHostingController(rootView: liveChatScreen(composer: ChatWallpaperComposer(), reducesMotion: false)))
    }
    
    /// The public `accessibilityReduceMotion` can't be set.
    private func liveChatScreen(composer: ChatWallpaperComposer, reducesMotion: Bool) -> some View {
        ChatLiveWallpaperView(artwork: .rainOnGlass, composer: composer, conditions: conditions)
            .environment(\._accessibilityReduceMotion, reducesMotion)
    }
    
    private func show(_ view: UIView, size: CGSize, windowStyle: UIUserInterfaceStyle = .unspecified) throws {
        let controller = UIViewController()
        view.frame = CGRect(origin: CGPoint(x: 20, y: 100), size: size)
        controller.view.addSubview(view)
        try windows.show(controller, style: windowStyle)
    }
    
    /// As the system does, the window's own appearance changes before SwiftUI passes it on.
    private func changeAppearance(of window: UIWindow) throws {
        window.overrideUserInterfaceStyle = .dark
        window.updateTraitsIfNeeded()
        try #require(window.traitCollection.userInterfaceStyle == .dark)
    }
}

private extension UIView {
    var liveChats: [ChatLiveWallpaperUIView] {
        subviews.flatMap { ($0 as? ChatLiveWallpaperUIView).map { [$0] } ?? $0.liveChats }
    }
}

private extension ChatLiveWallpaperUIView {
    var isMoving: Bool {
        hasDrawnFrame && (subviews.first as? MTKView)?.isPaused == false
    }
}

/// Decodes the real test plates, each only once the test asks for it.
private final class PausedDecoder {
    private(set) var requests: [LiveWallpaperPlate.Request] = []
    private var gates: [CheckedContinuation<Void, Error>] = []
    private var textures: [Int: MTLTexture] = [:]
    
    func decode(_ request: LiveWallpaperPlate.Request) async throws -> MTLTexture {
        let index = requests.count
        requests.append(request)
        try await withCheckedThrowingContinuation { gates.append($0) }
        // In its own task, as a decode that is already running doesn't end with its request.
        try await Task { textures[index] = try await makeTestPlate(request.file, maxPixelSize: request.maxPixelSize) }.value
        return try #require(textures[index])
    }
    
    @discardableResult
    func finish(_ index: Int) async throws -> MTLTexture? {
        try await waitUntil { self.gates.count > index }
        gates[index].resume()
        try await waitUntil { self.textures[index] != nil }
        return textures[index]
    }
    
    func fail(_ index: Int) async throws {
        try await waitUntil { self.gates.count > index }
        gates[index].resume(throwing: CancellationError())
    }
}
