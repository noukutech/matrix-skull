import QuartzCore
import ScreenSaver
import os

/// The bundle's principal class. The explicit Objective-C name must match NSPrincipalClass in Info.plist.
@objc(MatrixRainView)
final class MatrixRainView: ScreenSaverView {
    private static let fullScreenFrameRate = 60.0
    private static let previewFrameRate = 30.0
    /// How long to wait before trying Metal again after it failed.
    private static let metalRetryDelay = 30.0
    /// Attempts without a new Metal frame before Core Text takes over, and before Metal is given up for a while.
    private static let attemptsBeforeFallback = 15
    private static let attemptsBeforeGivingUp = 120
    /// An unproven or stalled Metal layer must not cover the Core Text picture, so it is all but invisible.
    /// Not fully, because the display confirms no frames of an invisible layer.
    private static let unprovenOpacity: Float = 0.01
    private static let log = Logger(subsystem: "local.hobby.MatrixRain", category: "View")

    private static let views = NSHashTable<MatrixRainView>.weakObjects()
    /// A fixed seed lets the tests compare pictures.
    private static let testSeed = ProcessInfo.processInfo.environment["MATRIXRAIN_SEED"].flatMap(UInt64.init)

    private static func newShow() -> Show { Show(styleSeed: testSeed ?? .random(in: .min ... .max)) }

    private let glyphSet = GlyphSet.standard
    private var show = newShow()
    /// When this view was started, and when anybody could last see it since then.
    private var started = -Double.infinity
    private var lastSeen = -Double.infinity
    /// Whether Core Text's last picture is still there.
    private var hasPicture = false
    private var captions: CaptionPainter
    private var options: RainOptions
    /// macOS may lose the announcement of a change, so look now and then.
    private var nextOptionsCheck = 0.0
    private var panel: OptionsPanel?
    /// Whether the displays are asleep, and since when they seem to be awake although nobody said so.
    private var isAsleep = false
    private var awakeSince: TimeInterval?
    private var asleepSince = -Double.infinity
    private var scene: RainScene
    private var metal: MetalRainRenderer?
    /// Whether the picture on screen comes from Metal; until its first frame arrives it comes from Core Text.
    private var showsMetal = false
    private var isSettingUpMetal = false
    private var framesSeen = 0
    private var attemptsSinceFrame = 0
    // Totals for the test host.
    private var fallbackFrames = 0
    private var earlierFrames = 0
    private var earlierGPUSeconds = 0.0
    private var picturesTaken = 0
    private var paints = 0
    /// What was last written to the log about the renderer, and when that stopped being true.
    private var loggedRenderer: String?
    private var rendererChange: TimeInterval?
    private var nextMetalAttempt = 0.0
    private var limiter = FrameLimiter()
    private var lastFrame: TimeInterval?
    private var isStopped = false
    private var stopCount = 0
    private var resumesWhenAttached = false

    /// What the bundle brings along. A damaged bundle only loses the skull or the special fonts.
    private static func makeScene(_ options: RainOptions, styleSeed: UInt64) -> (RainScene, CaptionPainter) {
        let resources = Bundle(for: MatrixRainView.self).resourceURL
        let skull = resources.flatMap { SkullMap(contentsOf: $0.appendingPathComponent("skull.map")) }
        if skull == nil { log.error("The skull map is missing or damaged") }
        var settings = options.settings
        let fonts = CaptionFonts(directory: resources?.appendingPathComponent("Fonts"), text: settings.skull.caption)
        settings.skull.caption = fonts.text
        let scene = RainScene(
            settings: settings, glyphCount: GlyphSet.standard.count, seed: testSeed ?? .random(in: .min ... .max),
            styleSeed: styleSeed, skull: skull, captionShapes: fonts.shapes)
        return (scene, CaptionPainter(fonts: fonts))
    }

    override init?(frame: NSRect, isPreview: Bool) {
        options = OptionsStore.load()
        (scene, captions) = Self.makeScene(options, styleSeed: show.styleSeed)
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    required init?(coder: NSCoder) {
        options = OptionsStore.load()
        (scene, captions) = Self.makeScene(options, styleSeed: show.styleSeed)
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        Self.views.add(self)
        wantsLayer = true
        animationTimeInterval = 1 / Self.fullScreenFrameRate
        // legacyScreenSaver may dismiss the saver without calling stopAnimation, leaving this view
        // animating unseen, so also listen for the system's own announcement.
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(screenSaverWillStop),
            name: Notification.Name("com.apple.screensaver.willstop"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
        // The panel may run in another process than the view that should show the change.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(optionsChanged), name: OptionsStore.changed, object: nil,
            suspensionBehavior: .deliverImmediately)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(displaysSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(displaysWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    // MARK: - Options

    override var hasConfigureSheet: Bool { true }

    override var configureSheet: NSWindow? {
        let panel = OptionsPanel(options: OptionsStore.load())
        self.panel = panel
        return panel.window
    }

    /// A view that nobody sees reads the options when it starts again or wakes.
    @objc private func optionsChanged(_ notification: Notification) { if !isStopped, !isAsleep { applyOptions() } }

    /// Starts the show again if the options are not the ones it was made with.
    private func applyOptions() {
        nextOptionsCheck = ProcessInfo.processInfo.systemUptime + 10
        let stored = OptionsStore.load()
        guard stored != options else { return }
        options = stored
        joinShow()
        (scene, captions) = Self.makeScene(stored, styleSeed: show.styleSeed)
        // The renderer keeps drawings of the old caption.
        tearDownMetal()
        needsDisplay = true
    }

    // MARK: - Sleep

    /// Nobody sees anything now, so draw nothing. The show goes on where it was.
    @objc private func displaysSleep(_ notification: Notification) {
        isAsleep = true
        asleepSince = ProcessInfo.processInfo.systemUptime
        awakeSince = nil
        show.pause()
    }

    @objc private func displaysWake(_ notification: Notification) {
        guard isAsleep else { return }
        isAsleep = false
        lastFrame = nil
        if !isStopped { applyOptions() }
        // A stopped view gets its still picture when Metal is freed.
        if !isStopped || (metal == nil && !hasPicture) { needsDisplay = true }
        distrustMetal()
    }

    /// Whether the display sleeps. Goes on by itself if the displays are awake but the announcement never came.
    private func staysAsleep(now: TimeInterval) -> Bool {
        guard isAsleep || displaySleeps else { return false }
        if !isAsleep { displaysSleep(Notification(name: NSWorkspace.screensDidSleepNotification)) }
        guard !displaySleeps else {
            awakeSince = nil
            return true
        }
        let since = awakeSince ?? now
        awakeSince = since
        if now - since > 3 { displaysWake(Notification(name: NSWorkspace.screensDidWakeNotification)) }
        return isAsleep
    }

    /// Asks the display. Right after the announcement of sleep it may still seem awake.
    private func updateSleep() {
        if displaySleeps { isAsleep = true } else if ProcessInfo.processInfo.systemUptime - asleepSince > 3 { isAsleep = false }
    }

    // MARK: - Starting and stopping

    override func startAnimation() {
        applyOptions()
        // The host may use a view again. Only a view that was just moved goes on where it was.
        if isStopped || scene.time == 0 {
            let earlier = show
            joinShow(orKeep: resumesWhenAttached)
            if show !== earlier { scene.restartShow(styleSeed: show.styleSeed) }
        }
        isStopped = false
        updateSleep()
        (awakeSince, lastSeen, started) = (nil, -.infinity, ProcessInfo.processInfo.systemUptime)
        resumesWhenAttached = false
        lastFrame = nil
        limiter = FrameLimiter()
        distrustMetal()
        super.startAnimation()
    }

    /// Takes part in the show that another display runs or has just begun, or else starts a new one.
    private func joinShow(orKeep keeps: Bool = false) {
        let others = isSmallerThanScreen ? [] : Self.views.allObjects.filter { belongsTogether(with: $0) }
        show = others.max { $0.started < $1.started }?.show ?? (keeps ? show : Self.newShow())
    }

    /// Whether another full-size view shows the same on another display.
    private func belongsTogether(with other: MatrixRainView) -> Bool {
        guard other !== self, other.isAnimating, !other.isStopped, !other.isSmallerThanScreen, other.options == options
        else { return false }
        if let display = displayID, display == other.displayID { return false }
        // The host may keep old views running that nobody sees any more. Of those never seen, macOS may just not say so.
        return other.isVisible || other.lastSeen < other.started
    }

    /// Views may only belong together later, when they get their size, another display, or can be seen again.
    /// Then the younger show ends.
    private func joinOlderShow() {
        let older = Self.views.allObjects.filter {
            $0.show !== show && $0.show.time >= show.time && belongsTogether(with: $0)
        }
        guard let oldest = older.max(by: { $0.show.time < $1.show.time }) else { return }
        show = oldest.show
        scene.restartShow(styleSeed: show.styleSeed)
    }

    /// Not known before the window is on a display.
    private var displayID: CGDirectDisplayID? { testDisplay?.uint32Value ?? Displays.number(under: window) }

    private var displaySleeps: Bool { testDisplaySleeps?.boolValue ?? Displays.sleeps(Displays.number(under: window)) }

    override func stopAnimation() {
        isStopped = true
        resumesWhenAttached = false
        super.stopAnimation()
        // The host may keep a stopped view for good, and a full-screen one holds a lot of video memory.
        // Wait until it has faded out, so that its last picture does not change on screen.
        stopCount += 1
        let thisStop = stopCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.isStopped, self.stopCount == thisStop else { return }
            self.tearDownMetal()
        }
    }

    /// The host may also drop a running view without stopping it, for example when it makes a new one.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default, change = NSWindow.didChangeOcclusionStateNotification
        center.removeObserver(self, name: change, object: nil)
        if let window { center.addObserver(self, selector: #selector(distrustMetal), name: change, object: window) }
        distrustMetal()
        if window == nil {
            let wasAnimating = isAnimating
            stopAnimation()
            resumesWhenAttached = wasAnimating
        } else if resumesWhenAttached {
            startAnimation()
        }
    }

    @objc private func screenSaverWillStop(_ notification: Notification) {
        // The preview in System Settings also hears this when the full-screen saver ends; it must keep going.
        if !isSmallerThanScreen { stopAnimation() }
    }

    /// Tells a preview from the real saver by its current size, because isPreview can be wrong.
    private var isSmallerThanScreen: Bool {
        guard !isAlwaysFullScreen else { return false }
        let screens = (window?.screen.map { [$0] } ?? NSScreen.screens).map(\.frame.size)
        return !screens.isEmpty && screens.allSatisfy {
            bounds.width < $0.width / 2 && bounds.height < $0.height / 2
        }
    }

    // MARK: - Drawing

    override func animateOneFrame() {
        guard !isStopped else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard !staysAsleep(now: now) else { return }
        guard !isLongHidden(now: now) else { return }
        if now >= nextOptionsCheck { applyOptions() }
        let isSmall = isSmallerThanScreen
        let frameRate = isSmall ? Self.previewFrameRate : Self.fullScreenFrameRate
        guard limiter.allowsFrame(at: now, framesPerSecond: frameRate) else { return }
        if !isSmall { joinOlderShow() }
        scene.showsSkull = !isSmall
        scene.resize(width: bounds.width, height: bounds.height)
        show.advance(to: now)
        if let lastFrame { scene.step(by: now - lastFrame, to: show.time) }
        lastFrame = now

        if metal == nil, !isSettingUpMetal, now >= nextMetalAttempt { setUpMetal() }
        drawWithMetal(now: now)
        if !showsMetal {
            fallbackFrames += 1
            needsDisplay = true
        }
        logRenderer(now: now)
    }

    private var isVisible: Bool { window?.occlusionState.contains(.visible) == true }

    /// The host may dismiss a view without stopping it. One that could be seen before then rests and frees its video memory.
    private func isLongHidden(now: TimeInterval) -> Bool {
        if isVisible { lastSeen = now }
        guard lastSeen > -.infinity, now - lastSeen > 5 else { return false }
        if metal != nil { tearDownMetal() }
        lastFrame = nil
        return true
    }

    private func drawWithMetal(now: TimeInterval) {
        guard let metal, !scene.layers.isEmpty else { return }
        let scale = window?.backingScaleFactor ?? 1
        let drawableSize = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())

        // Judge Metal by the frames that arrive, whatever the reason when they do not.
        let statistics = metal.statistics.withLock { $0 }
        // In a visible window only frames that reached the display count. A hidden one never gets that confirmation.
        let frames = isVisible ? statistics.recentlyOnScreen : statistics.recentlyPresented
        attemptsSinceFrame = frames > framesSeen ? 0 : attemptsSinceFrame + 1
        framesSeen = frames
        guard attemptsSinceFrame < Self.attemptsBeforeGivingUp else {
            tearDownMetal()
            nextMetalAttempt = now + Self.metalRetryDelay
            return
        }
        let showedMetal = showsMetal
        showsMetal = frames > 0 && attemptsSinceFrame < Self.attemptsBeforeFallback
        if showedMetal, !showsMetal { drawFallbackNow() }
        let opacity = showsMetal ? 1 : Self.unprovenOpacity
        let layer = metal.layer
        if layer.frame != bounds || layer.contentsScale != scale || layer.drawableSize != drawableSize
            || layer.opacity != opacity {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.frame = bounds
            layer.contentsScale = scale
            layer.drawableSize = drawableSize
            layer.opacity = opacity
            CATransaction.commit()
        }
        // Nobody sees the picture behind Metal, and it takes as much memory as the whole screen.
        if showsMetal, self.layer?.contents != nil {
            self.layer?.contents = nil
            hasPicture = false
        }
        metal.draw(scene, scale: scale)
    }

    /// Brings the picture behind Metal back. It has to be there before Metal fades, or the screen would flash black.
    private func drawFallbackNow() {
        guard !isAsleep else { return }
        needsDisplay = true
        displayIfNeeded()
    }

    /// Notes which renderer draws and whether macOS calls the window visible, whenever that changes for more than a moment.
    private func logRenderer(now: TimeInterval) {
        let renderer = "\(showsMetal ? "Metal" : "Core Text"), window visible \(isVisible)"
        guard renderer != loggedRenderer else {
            rendererChange = nil
            return
        }
        let change = rendererChange ?? now
        rendererChange = change
        // Core Text always fills in for the first few frames, which is not worth a line.
        guard showsMetal || now - change > 1 else { return }
        loggedRenderer = renderer
        let counts = metal?.statistics.withLock { ($0.framesPresented, $0.framesOnScreen) } ?? (0, 0)
        Self.log.notice("""
            Drawing with \(renderer, privacy: .public), size \(Int(self.bounds.width))x\(Int(self.bounds.height)), \
            Metal frames handed over \(counts.0), confirmed by the display \(counts.1), Metal running \(self.metal != nil)
            """)
    }

    /// Shows Core Text until Metal delivers a new frame. Needed whenever the view starts, moves to another window,
    /// or becomes visible, because earlier frames prove nothing after that.
    @objc private func distrustMetal() {
        metal?.forgetEarlierFrames()
        framesSeen = 0
        attemptsSinceFrame = 0
        showsMetal = false
        guard let metal, !isStopped, !isAsleep else { return }
        drawFallbackNow()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.layer.opacity = Self.unprovenOpacity
        CATransaction.commit()
    }

    private func setUpMetal() {
        isSettingUpMetal = true
        MetalRainRenderer.makeParts { [weak self] parts in
            guard let self else { return }
            self.isSettingUpMetal = false
            guard !self.isStopped else { return }
            guard let parts, let layer = self.layer else {
                self.nextMetalAttempt = ProcessInfo.processInfo.systemUptime + Self.metalRetryDelay
                return
            }
            let renderer = MetalRainRenderer(parts: parts, glyphSet: self.glyphSet, captions: self.captions)
            layer.addSublayer(renderer.layer)
            self.metal = renderer
            self.distrustMetal()
        }
    }

    private func tearDownMetal() {
        if let statistics = metal?.statistics.withLock({ $0 }) {
            earlierFrames += statistics.framesPresented
            earlierGPUSeconds += statistics.gpuSeconds
        }
        // If Core Text was showing, its picture is still there.
        if metal != nil, !hasPicture { drawFallbackNow() }
        metal?.layer.removeFromSuperlayer()
        metal = nil
        showsMetal = false
    }

    /// Draws the picture behind the Metal layer, which is what shows whenever Metal is not delivering frames.
    /// It must not use the GPU, because waiting for a stuck one would stop everything else too.
    override func draw(_ rect: NSRect) {
        // A stopped view has no other moment to notice that the display woke up.
        if isStopped { updateSleep() }
        if !isAsleep, displaySleeps { displaysSleep(Notification(name: NSWorkspace.screensDidSleepNotification)) }
        // Without drawing, what AppKit shows is empty.
        hasPicture = false
        guard !isAsleep, let context = NSGraphicsContext.current?.cgContext else { return }
        hasPicture = true
        paints += 1
        scene.resize(width: bounds.width, height: bounds.height)
        RainRenderer(glyphSet: glyphSet, captions: captions).draw(scene, in: context, bounds: bounds)
    }

    // MARK: - For the test host

    /// Lets the test host measure a full-screen view of a fixed size on a screen that is much larger.
    @objc var isAlwaysFullScreen = false
    /// Pretends that the view is on another display.
    @objc var testDisplay: NSNumber?
    /// Pretends that its display sleeps or is awake.
    @objc var testDisplaySleeps: NSNumber?

    /// The current frame as Metal draws it, or nil if Metal is not running.
    @objc(metalPictureWithScale:) func metalPicture(scale: NSNumber) -> NSBitmapImageRep? {
        picturesTaken += 1
        return metal?.image(of: scene, scale: scale.doubleValue).map { NSBitmapImageRep(cgImage: $0) }
    }

    /// Lets the show run ahead without drawing it.
    @objc(skipToTime:) func skip(to time: NSNumber) {
        scene.showsSkull = !isSmallerThanScreen
        scene.resize(width: bounds.width, height: bounds.height)
        while scene.time < time.doubleValue { scene.step(by: 1.0 / 30) }
        // Alone, so that other views of the test do not run ahead as well.
        show = Show(styleSeed: show.styleSeed, time: scene.time)
    }

    @objc var captionText: String { captions.fonts.text }
    @objc func removeCaption() { scene.removeCaption() }
    @objc func removeRain() { scene.removeRain() }

    /// Which renderer is running and what it has done.
    @objc var renderStatistics: [String: Double] {
        var result = [
            "usesMetal": 0, "showsMetal": showsMetal ? 1 : 0, "fallbackFrames": Double(fallbackFrames),
            "frames": Double(earlierFrames), "gpuSeconds": earlierGPUSeconds, "pictures": Double(picturesTaken), "paints": Double(paints),
            "time": scene.time, "display": Double(displayID ?? 0), "showsSkull": scene.skull == nil ? 0 : 1,
            "bundledFonts": Double(captions.fonts.bundledCount),
        ]
        if let skull = scene.skull {
            result["style"] = Double(skull.style.rawValue)
            result["skullCellPoints"] = skull.place.cellHeight
            result["skullX"] = skull.place.areaX
            result["skullY"] = skull.place.areaY
        }
        if let caption = scene.caption { result["font"] = Double(caption.font) }
        result["captionLetters"] = Double(scene.caption?.slots.count ?? 0)
        if let metal {
            let statistics = metal.statistics.withLock { $0 }
            result["usesMetal"] = 1
            result["frames"] = Double(earlierFrames + statistics.framesPresented)
            result["framesOnScreen"] = Double(statistics.framesOnScreen)
            result["gpuSeconds"] = earlierGPUSeconds + statistics.gpuSeconds
            result["pixelsWide"] = Double(metal.drawnPixelsWide)
            result["cellPixels"] = metal.drawnCellPixels
        }
        return result
    }
}
