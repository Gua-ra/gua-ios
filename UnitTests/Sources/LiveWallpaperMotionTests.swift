//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import SwiftUI
import Testing

final class LiveWallpaperMotionTests {
    @Test
    func animatesWhenNothingStopsIt() {
        #expect(WallpaperMotionPolicy().motion == .animating)
    }
    
    @Test
    func pausesWhenTheChatIsNotOnScreen() {
        #expect(WallpaperMotionPolicy(isOnScreen: false).motion == .paused)
    }
    
    @Test
    func pausesInTheBackgroundAndWithTheScreenOff() {
        #expect(WallpaperMotionPolicy(isAppActive: false).motion == .paused)
    }
    
    @Test
    func pausesUnderASheetOrTheMessageMenu() {
        #expect(WallpaperMotionPolicy(isCovered: true).motion == .paused)
    }
    
    @Test
    func staysStillWithReduceMotion() {
        #expect(WallpaperMotionPolicy(reducesMotion: true).motion == .still)
    }
    
    @Test
    func staysStillInLowPowerMode() {
        #expect(WallpaperMotionPolicy(isLowPowerModeEnabled: true).motion == .still)
    }
    
    @Test(arguments: [(ProcessInfo.ThermalState.nominal, true), (.fair, true), (.serious, false), (.critical, false)])
    func staysStillWhenTheDeviceIsHot(thermalState: ProcessInfo.ThermalState, animates: Bool) {
        #expect(WallpaperMotionPolicy(thermalState: thermalState).motion == (animates ? .animating : .still))
    }
    
    @Test
    func staysStillAfterSlowFrames() {
        #expect(WallpaperMotionPolicy(hasSlowFrames: true).motion == .still)
    }
    
    @Test
    func staysStillWithoutARenderer() {
        #expect(WallpaperMotionPolicy(isRendererAvailable: false).motion == .still)
    }
    
    @Test
    func tiltFollowsThePolicyWithoutNeedingAShader() {
        #expect(WallpaperMotionPolicy().tiltMotion == .animating)
        #expect(WallpaperMotionPolicy(isRendererAvailable: false).tiltMotion == .animating)
        #expect(WallpaperMotionPolicy(isCovered: true).tiltMotion == .paused)
        #expect(WallpaperMotionPolicy(isAppActive: false).tiltMotion == .paused)
        #expect(WallpaperMotionPolicy(reducesMotion: true).tiltMotion == .still)
        #expect(WallpaperMotionPolicy(isLowPowerModeEnabled: true).tiltMotion == .still)
        #expect(WallpaperMotionPolicy(thermalState: .serious).tiltMotion == .still)
        #expect(WallpaperMotionPolicy(hasSlowFrames: true).tiltMotion == .still)
    }
    
    @Test
    func stillWinsOverPaused() {
        #expect(WallpaperMotionPolicy(isOnScreen: false, isAppActive: false, isCovered: true, reducesMotion: true).motion == .still)
    }
    
    @Test
    func theViewAddsWhatOnlyItCanSee() {
        let policy = WallpaperMotionPolicy()
        #expect(policy.including(isInWindow: true, isSceneActive: true, isCovered: false).motion == .animating)
        #expect(policy.including(isInWindow: false, isSceneActive: true, isCovered: false).motion == .paused)
        #expect(policy.including(isInWindow: true, isSceneActive: false, isCovered: false).motion == .paused)
        #expect(policy.including(isInWindow: true, isSceneActive: true, isCovered: true).motion == .paused)
    }
    
    @Test
    func theViewNeverClearsWhatSwiftUISaw() {
        let fullScreenCall = WallpaperMotionPolicy(isCovered: true)
        #expect(fullScreenCall.including(isInWindow: true, isSceneActive: true, isCovered: false).motion == .paused)
        
        let offScreen = WallpaperMotionPolicy(isOnScreen: false)
        #expect(offScreen.including(isInWindow: true, isSceneActive: true, isCovered: false).motion == .paused)
        
        let reducedMotion = WallpaperMotionPolicy(reducesMotion: true)
        #expect(reducedMotion.including(isInWindow: true, isSceneActive: true, isCovered: false).motion == .still)
    }
    
    @Test
    func slowFramesKeepEveryWallpaperStillForTheSession() {
        let conditions = LiveWallpaperConditions()
        let policy = conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false)
        #expect(policy.isLowPowerModeEnabled == ProcessInfo.processInfo.isLowPowerModeEnabled)
        #expect(policy.thermalState == ProcessInfo.processInfo.thermalState)
        #expect(!policy.hasSlowFrames)
        
        conditions.reportSlowFrames()
        
        #expect(conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false).motion == .still)
        #expect(conditions.policy(for: .ipe, isOnScreen: false, reducesMotion: false).motion == .still)
    }
    
    @Test
    func aHotDeviceStaysStillUntilItHasStayedCoolerForAWhile() async throws {
        let clock = ManualClock()
        let conditions = LiveWallpaperConditions(thermalState: .nominal, clock: clock)
        let motion = { conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false).motion }
        conditions.updateThermalState(.fair)
        #expect(motion() == .animating)
        
        conditions.updateThermalState(.serious)
        #expect(motion() == .still)
        conditions.updateThermalState(.fair)
        #expect(await clock.waitForScheduledSleep() == LiveWallpaperConditions.thermalCoolDown)
        clock.advance(by: .seconds(59))
        
        // Heat again starts the cool-down over.
        conditions.updateThermalState(.critical)
        conditions.updateThermalState(.fair)
        #expect(await clock.waitForScheduledSleep() == LiveWallpaperConditions.thermalCoolDown)
        clock.advance(by: .seconds(59))
        
        // A cooler reading doesn't.
        conditions.updateThermalState(.nominal)
        try #require(clock.hasPendingSleep)
        #expect(await clock.waitForScheduledSleep() == .seconds(1))
        #expect(motion() == .still)
        clock.advance(by: .seconds(1))
        try await waitUntil { motion() == .animating }
        #expect(conditions.thermalState == .nominal)
    }
    
    @Test
    func aShaderThatFailsKeepsOnlyItsArtworkStill() {
        let conditions = LiveWallpaperConditions()
        #expect(conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false).isRendererAvailable)
        
        conditions.reportUnavailable(.silk)
        
        #expect(conditions.policy(for: .silk, isOnScreen: true, reducesMotion: false).motion == .still)
        #expect(conditions.policy(for: .ipe, isOnScreen: true, reducesMotion: false).isRendererAvailable)
    }
    
    @Test
    func aFullScreenCallCoversTheChat() {
        let conditions = LiveWallpaperConditions()
        let policy = conditions.policy(for: .silk, isOnScreen: true, isCovered: true, reducesMotion: false)
        #expect(policy.isCovered)
        #expect(policy.motion != .animating)
    }
    
    @Test
    func onlyMotionThatStopsFades() {
        #expect(ChatLiveWallpaperView.overlayAnimation(isShown: false, reducesMotion: false) == .easeInOut(duration: LiveWallpaperClock.restartFade))
        #expect(ChatLiveWallpaperView.overlayAnimation(isShown: true, reducesMotion: false) == nil)
        #expect(ChatLiveWallpaperView.overlayAnimation(isShown: false, reducesMotion: true) == nil)
    }
    
    @Test
    func snapshotsAndPreviewsShowTheStill() {
        #expect(!ChatLiveWallpaperView.isEnabled)
        #expect(!WallpaperTiltSensor.shared.isSupported)
        #expect(!ChatLiveWallpaperView.isShown(for: .glassDrops, composer: ChatWallpaperComposer()))
        #expect(!ChatLiveWallpaperView.isShown(for: .palmCoast, composer: ChatWallpaperComposer()))
    }
    
    @Test
    func onlyTheChatAndThePreviewGetTheRenderer() {
        #expect(ChatLiveWallpaperView.isShown(for: .glassDrops, composer: ChatWallpaperComposer(), isEnabled: true))
        #expect(!ChatLiveWallpaperView.isShown(for: .glassDrops, composer: nil, isEnabled: true))
        #expect(!ChatLiveWallpaperView.isShown(for: .palmCoast, composer: ChatWallpaperComposer(), isEnabled: true, isTiltSupported: false))
    }
    
    @Test
    func staticArtworksGetTheViewWhereTheyTilt() {
        #expect(ChatLiveWallpaperView.isShown(for: .palmCoast, composer: ChatWallpaperComposer(), isEnabled: true, isTiltSupported: true))
        #expect(!ChatLiveWallpaperView.isShown(for: .palmCoast, composer: nil, isEnabled: true, isTiltSupported: true))
    }
    
    @Test(arguments: [(UIInterfaceOrientation.portrait, WallpaperScreenRotation.upright),
                      (.landscapeRight, .quarterTurn),
                      (.portraitUpsideDown, .halfTurn),
                      (.landscapeLeft, .threeQuarterTurn),
                      (.unknown, .upright)])
    func theTiltTurnsWithTheInterface(orientation: UIInterfaceOrientation, rotation: WallpaperScreenRotation) {
        #expect(WallpaperScreenRotation(orientation) == rotation)
    }
    
    @Test
    func aTiltChangeBelowTheDeadBandIsSkipped() {
        let parallax = WallpaperParallax()
        #expect(!parallax.apply(SIMD2(0.0004, 0.0003)))
        #expect(parallax.tilt == .zero && parallax.appliedTilt == .zero)
        
        #expect(parallax.apply(SIMD2(0.0008, 0.0008)))
        #expect(parallax.tilt == SIMD2(0.0008, 0.0008))
    }
    
    @Test
    func gyroscopeNoiseOnAPhoneAtRestRarelyMovesTheStill() {
        let parallax = WallpaperParallax()
        var tracker = WallpaperTiltTracker()
        var previousTilt = tracker.tilt
        var (changes, applied) = (0, 0)
        
        for sample in 0..<600 {
            let rate = SIMD3(restingNoise(3 * sample), restingNoise(3 * sample + 1), restingNoise(3 * sample + 2)) * 0.003
            let tilt = tracker.sample(rate: rate, at: Double(sample) / 60)
            if tilt != previousTilt {
                changes += 1
            }
            previousTilt = tilt
            if parallax.apply(tilt) {
                applied += 1
            }
        }
        
        #expect(changes > 590)
        #expect(applied < 30)
    }
    
    @Test
    func aLiveFrameHoldsTheTiltWhileItCoversTheStill() {
        let parallax = WallpaperParallax()
        #expect(parallax.apply(SIMD2(0.2, -0.1), movesStill: false))
        #expect(parallax.tilt == .zero)
        #expect(parallax.appliedTilt == SIMD2(0.2, -0.1))
        
        parallax.moveStillToAppliedTilt()
        #expect(parallax.tilt == SIMD2(0.2, -0.1))
        
        parallax.forgetAppliedTilt()
        #expect(parallax.appliedTilt == .zero)
        #expect(!parallax.apply(SIMD2(0.0005, 0)))
    }
    
    @Test
    func watchdogAcceptsSteadyFrames() {
        var watchdog = WallpaperFrameWatchdog()
        let tripped = drawFrames(into: &watchdog, every: 1.0 / 30, taking: 0.008, from: 0, for: 10)
        #expect(!tripped)
    }
    
    @Test
    func watchdogLimitIsFiftyFourMilliseconds() {
        #expect(abs(WallpaperFrameWatchdog.limit - 0.054) < 1e-9)
    }
    
    @Test
    func watchdogJudgesOnceTheWindowHoldsTenFrames() {
        var watchdog = WallpaperFrameWatchdog()
        let trippedEarly = drawFrames(into: &watchdog, count: 9, every: 0.06, taking: 0.06, from: 0)
        let tripped = watchdog.recordFrame(duration: 0.06, endingAt: 0.6)
        #expect(!trippedEarly)
        #expect(tripped)
        #expect(watchdog.hasTripped)
    }
    
    @Test(arguments: [(0.053999, false), (0.054, false), (0.054001, true)])
    func watchdogTripsOnlyOverTheLimit(gpuTime: TimeInterval, trips: Bool) {
        var watchdog = WallpaperFrameWatchdog()
        let tripped = drawFrames(into: &watchdog, count: 120, every: gpuTime, taking: gpuTime, from: 0)
        #expect(tripped == trips)
    }
    
    @Test
    func watchdogForgetsFramesOlderThanTwoSeconds() {
        var watchdog = WallpaperFrameWatchdog()
        let trippedBySlowFrames = drawFrames(into: &watchdog, count: 9, every: 0.06, taking: 0.06, from: 0)
        let trippedLater = drawFrames(into: &watchdog, count: 60, every: 1.0 / 30, taking: 0.008, from: 2.6)
        #expect(!trippedBySlowFrames)
        #expect(!trippedLater)
    }
    
    @Test
    func watchdogIgnoresAFewHitches() {
        var watchdog = WallpaperFrameWatchdog()
        var time = 0.0
        var tripped = false
        for frame in 0..<400 {
            let duration = frame % 20 == 19 ? 0.4 : 0.01
            time += max(duration, 1.0 / 30)
            tripped = watchdog.recordFrame(duration: duration, endingAt: time) || tripped
        }
        #expect(!tripped)
    }
    
    @Test
    func watchdogTripsWhenOneFrameInSevenIsSlow() {
        var watchdog = WallpaperFrameWatchdog()
        var time = 0.0
        var tripped = false
        for frame in 0..<200 {
            let duration = frame % 7 == 6 ? 0.07 : 0.01
            time += max(duration, 1.0 / 30)
            tripped = watchdog.recordFrame(duration: duration, endingAt: time) || tripped
        }
        #expect(tripped)
    }
    
    @Test
    func watchdogIgnoresAStallBetweenFrames() {
        var watchdog = WallpaperFrameWatchdog()
        let trippedBefore = drawFrames(into: &watchdog, every: 1.0 / 30, taking: 0.008, from: 0, for: 5)
        let trippedAfter = drawFrames(into: &watchdog, every: 1.0 / 30, taking: 0.008, from: 6.8, for: 5)
        #expect(!trippedBefore)
        #expect(!trippedAfter)
    }
    
    @Test
    func watchdogIgnoresOneStrayFrame() {
        var watchdog = WallpaperFrameWatchdog()
        var tripped = drawFrames(into: &watchdog, every: 1.0 / 30, taking: 0.008, from: 0, for: 5)
        tripped = watchdog.recordFrame(duration: 1.8, endingAt: 6.8) || tripped
        tripped = drawFrames(into: &watchdog, every: 1.0 / 30, taking: 0.008, from: 6.83, for: 5) || tripped
        #expect(!tripped)
    }
    
    @Test
    func watchdogStartsOverAfterAPause() {
        var watchdog = WallpaperFrameWatchdog()
        let trippedBefore = drawFrames(into: &watchdog, count: 9, every: 0.06, taking: 0.06, from: 0)
        
        watchdog.restart()
        let trippedAfter = drawFrames(into: &watchdog, count: 9, every: 0.06, taking: 0.06, from: 0.6)
        let trippedLater = watchdog.recordFrame(duration: 0.06, endingAt: 1.2)
        #expect(!trippedBefore)
        #expect(!trippedAfter)
        #expect(trippedLater)
    }
    
    @Test
    func watchdogStaysTripped() {
        var watchdog = WallpaperFrameWatchdog()
        let tripped = drawFrames(into: &watchdog, every: 0.1, taking: 0.1, from: 0, for: 3)
        let trippedByAFastFrame = watchdog.recordFrame(duration: 0.001, endingAt: 10)
        watchdog.restart()
        let trippedAfterARestart = drawFrames(into: &watchdog, every: 1.0 / 30, taking: 0.008, from: 20, for: 1)
        #expect(tripped)
        #expect(trippedByAFastFrame)
        #expect(trippedAfterARestart)
    }
    
    @Test
    func aPhoneChatDrawsTheWholeStillAtHalfItsPixels() throws {
        let viewSize = CGSize(width: 402, height: 758)
        let layout = LiveWallpaperLayout(artwork: .glassDrops, viewSize: viewSize, displayScale: 3)
        
        #expect(abs(layout.rect.width / layout.rect.height - ChatArtwork.pixelSize.width / ChatArtwork.pixelSize.height) < 0.001)
        #expect(layout.rect.width == viewSize.width)
        #expect(layout.drawableSize == CGSize(width: (layout.rect.width * 1.5).rounded(), height: (layout.rect.height * 1.5).rounded()))
        
        let scissor = try #require(layout.scissor)
        #expect(scissor.width >= viewSize.width * 1.5 && scissor.height >= viewSize.height * 1.5)
        #expect(scissor.minX >= 0 && scissor.minY >= 0)
        #expect(scissor.maxX <= layout.drawableSize.width && scissor.maxY <= layout.drawableSize.height)
    }
    
    @Test
    func aWideChatGetsAFewerPixelDrawable() {
        let viewSize = CGSize(width: 874, height: 340)
        let layout = LiveWallpaperLayout(artwork: .silk, viewSize: viewSize, displayScale: 3)
        let visiblePixels = viewSize.width * viewSize.height * 1.5 * 1.5
        
        #expect(layout.rect.width == viewSize.width)
        #expect(layout.drawableSize.width * layout.drawableSize.height <= LiveWallpaperLayout.maximumAreaRatio * visiblePixels * 1.01)
        #expect(abs(layout.drawableSize.width / layout.drawableSize.height - layout.rect.width / layout.rect.height) < 0.01)
    }
    
    @Test(arguments: [CGSize(width: 402, height: 758), CGSize(width: 874, height: 340), CGSize(width: 1024, height: 1366)])
    func aTiltingLiveFrameIsTheStillAtRest(viewSize: CGSize) {
        let still = WallpaperStillLayout(viewSize: viewSize)
        
        for artwork in ChatArtwork.allCases where artwork.isLive {
            let layout = LiveWallpaperLayout(artwork: artwork, viewSize: viewSize, displayScale: 3, tilts: true)
            #expect(layout.rect == still.imageRect(anchor: artwork.anchor, at: .zero), "\(artwork.id)")
            #expect(layout.rect.minX <= -still.shift + 1e-9 && layout.rect.maxX >= viewSize.width + still.shift - 1e-9, "\(artwork.id)")
            #expect(layout.rect.minY <= -still.shift + 1e-9 && layout.rect.maxY >= viewSize.height + still.shift - 1e-9, "\(artwork.id)")
        }
    }
    
    @Test
    func aFrameStretchedToAnotherSizeShowsOnlyPixelsItDrew() {
        let portrait = LiveWallpaperLayout(artwork: .rainOnGlass, viewSize: CGSize(width: 402, height: 758), displayScale: 3)
        let largerPortrait = LiveWallpaperLayout(artwork: .rainOnGlass, viewSize: CGSize(width: 603, height: 1137), displayScale: 3)
        let landscape = LiveWallpaperLayout(artwork: .rainOnGlass, viewSize: CGSize(width: 758, height: 402), displayScale: 3)
        
        #expect(frame(of: portrait).showsOnlyDrawnPixels(in: portrait))
        #expect(frame(of: portrait).showsOnlyDrawnPixels(in: largerPortrait))
        #expect(frame(of: portrait).showsOnlyDrawnPixels(in: landscape))
        // Landscape draws a band, only part of what portrait shows.
        #expect(!frame(of: landscape).showsOnlyDrawnPixels(in: portrait))
        #expect(frame(of: landscape, isWhole: true).showsOnlyDrawnPixels(in: portrait))
    }
    
    @Test(arguments: [SIMD2(1.0, 1.0), SIMD2(-1.0, -1.0), SIMD2(1.0, -1.0), SIMD2(-0.5, 0.25)])
    func aTiltedStillNeverShowsItsEdges(tilt: SIMD2<Double>) {
        let viewSize = CGSize(width: 402, height: 758)
        let canvas = WallpaperStillLayout(viewSize: viewSize).canvasRect(at: tilt)
        #expect(canvas.minX <= 1e-9 && canvas.minY <= 1e-9)
        #expect(canvas.maxX >= viewSize.width - 1e-9 && canvas.maxY >= viewSize.height - 1e-9)
    }
    
    // A 402 by 758 point chat behind a 34-point home indicator, a 64-point composer and a 336-point keyboard;
    // the composer tops below are what those leave.
    
    @Test(arguments: [(776, 660), (474, 358), (60, -56), (930, 814)] as [(CGFloat, CGFloat)])
    func theComposerIsMeasuredFromTheCanvasTop(composerGlobalTop: CGFloat, visibleBottom: CGFloat) {
        let chat = visibleChat(composerGlobalTop: composerGlobalTop)
        #expect(chat.top == 0)
        #expect(chat.bottom == visibleBottom)
    }
    
    @Test(arguments: [(776, true), (120, true), (119, false), (116, false), (60, false)] as [(CGFloat, Bool)])
    func aComposerUpAtTheTopBarLeavesNoChatToAnimate(composerGlobalTop: CGFloat, showsChat: Bool) {
        let chat = visibleChat(composerGlobalTop: composerGlobalTop)
        #expect(LiveWallpaperLayout.showsChat(visibleTop: chat.top, visibleBottom: chat.bottom) == showsChat)
    }
    
    @Test
    func aCanvasUnderTheTopBarStartsTheChatBelowIt() {
        let chat = LiveWallpaperLayout.visibleChat(canvasHeight: 874,
                                                   canvasGlobalTop: 0,
                                                   composerGlobalTop: 776,
                                                   topInset: 116,
                                                   bottomInset: 34,
                                                   windowBottomInset: 34)
        #expect(chat.top == 116)
        #expect(chat.bottom == 776)
    }
    
    @Test
    func withoutAComposerTheChatEndsAboveTheHomeIndicator() {
        #expect(visibleChat(canvasGlobalTop: nil, composerGlobalTop: nil).bottom == 724)
        #expect(visibleChat(canvasGlobalTop: nil, composerGlobalTop: 776).bottom == 724)
        #expect(visibleChat(composerGlobalTop: nil).bottom == 724)
        #expect(visibleChat(composerGlobalTop: nil, bottomInset: 370).bottom == 724)
        #expect(visibleChat(composerGlobalTop: nil, bottomInset: 0).bottom == 758)
        #expect(visibleChat(composerGlobalTop: nil, windowBottomInset: nil).bottom == 758)
        #expect(visibleChat(composerGlobalTop: nil).top == 0)
    }
    
    @Test
    func theRoomScreenReportsItsComposerTop() async throws {
        let room = makeRoom()
        let roomScreen = RoomScreenViewModel.mock(roomProxyMock: JoinedRoomProxyMock(.init(id: room.viewModel.context.viewState.roomID, name: "Live wallpaper")))
        let composer = ComposerToolbarViewModel.mock()
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: ElementNavigationStack {
            RoomScreen(context: roomScreen.context, timelineContext: room.viewModel.context, composerToolbar: ComposerToolbar(context: composer.context))
        })
        window.isHidden = false
        defer { window.isHidden = true }
        
        var waits = 0
        while room.composer.top == nil, waits < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waits += 1
        }
        
        let composerTop = try #require(room.composer.top)
        #expect(composerTop > window.bounds.height / 2)
        #expect(composerTop < window.bounds.height - window.safeAreaInsets.bottom)
    }
    
    @Test
    func uniformsComeFromTheLayoutAndTheMotion() {
        let layout = LiveWallpaperLayout(artwork: .ipe, viewSize: CGSize(width: 402, height: 758), displayScale: 3)
        let origin = SIMD2<Float>(500, 120)
        
        let animating = LiveWallpaperUniforms.frame(in: layout, origin: origin, tilt: SIMD2(0.5, -0.25), isDark: true, time: 25.5, pulse: 0.6, animates: true)
        #expect(animating.res == SIMD2(Float(layout.drawableSize.width), Float(layout.drawableSize.height)))
        #expect(animating.origin == origin)
        #expect(animating.tilt == SIMD2(0.5, -0.25))
        #expect(animating.time == 25.5)
        #expect(animating.dark == 1)
        #expect(animating.pulse == 0.6)
        
        let held = LiveWallpaperUniforms.frame(in: layout, origin: origin, tilt: SIMD2(0.5, -0.25), isDark: false, time: 25.5, pulse: 0.6, animates: false)
        #expect(held.dark == 0)
        #expect(held.pulse == 0)
        #expect(held.time == 25.5)
        #expect(held.tilt == SIMD2(0.5, -0.25))
    }
    
    @Test
    func timeStartsAtTheStill() {
        let clock = LiveWallpaperClock(stillTime: 24)
        #expect(clock.time(at: 1000) == 24)
    }
    
    @Test
    func timeAdvancesWhileRunning() {
        var clock = LiveWallpaperClock(stillTime: 24)
        clock.advance(to: 100)
        #expect(clock.time(at: 100) == 24)
        drawFrames(of: &clock, from: 100, through: 101.5)
        #expect(clock.time(at: 101.5) == 25.5)
        
        clock.advance(to: 101)
        drawFrames(of: &clock, from: 101.5, through: 103)
        #expect(clock.time(at: 103) == 27)
    }
    
    @Test
    func pauseAndResumeKeepTheTime() {
        var clock = LiveWallpaperClock(stillTime: 14)
        drawFrames(of: &clock, from: 100, through: 103)
        clock.pause(at: 103)
        #expect(clock.time(at: 103) == 17)
        #expect(clock.time(at: 500) == 17)
        
        clock.pause(at: 600)
        #expect(clock.time(at: 600) == 17)
        
        clock.advance(to: 700)
        #expect(clock.time(at: 700) == 17)
        drawFrames(of: &clock, from: 700, through: 702)
        #expect(clock.time(at: 702) == 19)
    }
    
    @Test
    func aStallMovesTheTimeByOneStep() {
        var clock = LiveWallpaperClock(stillTime: 24)
        drawFrames(of: &clock, from: 100, through: 101)
        #expect(abs(clock.time(at: 101.5) - Float(25 + clock.maximumStep)) < 0.0001)
        
        clock.advance(to: 101.5)
        drawFrames(of: &clock, from: 101.5, through: 102.5)
        #expect(abs(clock.time(at: 102.5) - Float(26 + clock.maximumStep)) < 0.0001)
    }
    
    @Test
    func aPauseAfterAStallCountsOneStep() {
        var clock = LiveWallpaperClock(stillTime: 14)
        drawFrames(of: &clock, from: 100, through: 101)
        clock.pause(at: 103)
        #expect(abs(clock.time(at: 103) - Float(15 + clock.maximumStep)) < 0.0001)
    }
    
    @Test
    func droppedFramesKeepTheSpeed() {
        var clock = LiveWallpaperClock(stillTime: 24)
        // Every third frame at 32 fps, just inside the step.
        for time in stride(from: 100.0, through: 103, by: 3.0 / 32) {
            clock.advance(to: time)
        }
        #expect(clock.time(at: 103) == 27)
    }
    
    @Test
    func timeWrapsEveryHalfHour() {
        var clock = LiveWallpaperClock(stillTime: 48)
        drawFrames(of: &clock, from: 0, through: 1751)
        #expect(clock.time(at: 1751) == 1799)
        drawFrames(of: &clock, from: 1751, through: 1752)
        #expect(clock.time(at: 1752) == 0)
        drawFrames(of: &clock, from: 1752, through: 1760)
        #expect(clock.time(at: 1760) == 8)
        
        // As after a week of frames.
        var week = LiveWallpaperClock(stillTime: 48 + 7 * 86400)
        drawFrames(of: &week, from: 0, through: 0.25)
        #expect(abs(week.time(at: 0.25) - 48.25) < 0.001)
    }
    
    @Test
    func theWallpaperFadesThroughTheStillWhereItsTimeWraps() {
        var clock = LiveWallpaperClock(stillTime: 0)
        var lastTime: TimeInterval = 0
        for (time, opacity) in [(0, 1), (1799, 1), (1799.75, 0.25), (1800, 0), (1800.5, 0.5), (1801, 1), (3599.5, 0.5)] as [(TimeInterval, Double)] {
            drawFrames(of: &clock, from: lastTime, through: time)
            lastTime = time
            #expect(clock.restartOpacity(at: time) == opacity, "at \(time) s")
        }
        
        var later = LiveWallpaperClock(stillTime: 48)
        later.advance(to: 0)
        #expect(later.restartOpacity(at: 0) == 1)
        drawFrames(of: &later, from: 0, through: 1752)
        #expect(later.restartOpacity(at: 1752) == 0)
    }
    
    @Test
    func eachRoomHasItsOwnComposer() {
        let room = ChatWallpaperComposer.forRoom("!live-wallpaper-a:example.com")
        #expect(ChatWallpaperComposer.forRoom("!live-wallpaper-a:example.com") === room)
        #expect(ChatWallpaperComposer.forRoom("!live-wallpaper-b:example.com") !== room)
    }
    
    /// Deterministic noise in -1...1, from SplitMix64.
    private func restingNoise(_ index: Int) -> Double {
        var bits = UInt64(index) &+ 0x9E37_79B9_7F4A_7C15
        bits = (bits ^ (bits >> 30)) &* 0xBF58_476D_1CE4_E5B9
        bits = (bits ^ (bits >> 27)) &* 0x94D0_49BB_1331_11EB
        bits ^= bits >> 31
        return Double(bits >> 11) / Double(UInt64(1) << 53) * 2 - 1
    }
    
    /// The visible chat of a 758-point canvas 116 points down SwiftUI's global space, over a 34-point home indicator.
    private func visibleChat(canvasGlobalTop: CGFloat? = 116,
                             composerGlobalTop: CGFloat?,
                             bottomInset: CGFloat = 34,
                             windowBottomInset: CGFloat? = 34) -> (top: CGFloat, bottom: CGFloat) {
        LiveWallpaperLayout.visibleChat(canvasHeight: 758,
                                        canvasGlobalTop: canvasGlobalTop,
                                        composerGlobalTop: composerGlobalTop,
                                        topInset: 0,
                                        bottomInset: bottomInset,
                                        windowBottomInset: windowBottomInset)
    }
    
    private func frame(of layout: LiveWallpaperLayout, isWhole: Bool = false) -> LiveWallpaperFrame {
        LiveWallpaperFrame(layout: layout, scissor: isWhole ? nil : layout.scissor, isDark: false, time: 0)
    }
    
    /// A frame every 1/32 s, a step binary floating point holds exactly.
    private func drawFrames(of clock: inout LiveWallpaperClock, from start: TimeInterval, through end: TimeInterval) {
        for time in stride(from: start, through: end, by: 1.0 / 32) {
            clock.advance(to: time)
        }
    }
    
    private func drawFrames(into watchdog: inout WallpaperFrameWatchdog,
                            count: Int,
                            every interval: TimeInterval,
                            taking gpuTime: TimeInterval,
                            from start: TimeInterval) -> Bool {
        var tripped = false
        for frame in 0..<count {
            tripped = watchdog.recordFrame(duration: gpuTime, endingAt: start + Double(frame) * interval) || tripped
        }
        return tripped
    }
    
    private func drawFrames(into watchdog: inout WallpaperFrameWatchdog,
                            every interval: TimeInterval,
                            taking gpuTime: TimeInterval,
                            from start: TimeInterval,
                            for duration: TimeInterval) -> Bool {
        var tripped = false
        for time in stride(from: start, through: start + duration, by: interval) {
            tripped = watchdog.recordFrame(duration: gpuTime, endingAt: time) || tripped
        }
        return tripped
    }
    
    private struct Room {
        let viewModel: TimelineViewModel
        let timelineController: TimelineControllerMock
        
        var composer: ChatWallpaperComposer {
            .forRoom(viewModel.context.viewState.roomID)
        }
    }
    
    /// A fresh room by default, since composer tops are shared per room across tests.
    private func makeRoom(id: String = UUID().uuidString, timelineKind: TimelineKind = .live) -> Room {
        let timelineController = TimelineControllerMock(.init(timelineKind: timelineKind, timelineItems: []))
        let viewModel = TimelineViewModel(roomProxy: JoinedRoomProxyMock(.init(id: id, name: "Live wallpaper")),
                                          focussedEventID: nil,
                                          timelineController: timelineController,
                                          userSession: UserSessionMock(.init(clientProxy: ClientProxyMock(.init()))),
                                          mediaPlayerProvider: MediaPlayerProviderMock(),
                                          userIndicatorController: UserIndicatorControllerMock(),
                                          appMediator: AppMediatorMock(.init()),
                                          analyticsService: AnalyticsServiceMock(.init()),
                                          emojiProvider: EmojiProvider(userSettings: .mock()),
                                          linkMetadataProvider: LinkMetadataProvider(),
                                          timelineControllerFactory: TimelineControllerFactoryMock(.init()))
        return Room(viewModel: viewModel, timelineController: timelineController)
    }
}
