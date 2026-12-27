// Copyright (c) 2026 Nouku Technologies India Private Limited (NoukuTech)
// SPDX-License-Identifier: MIT

import AppKit

/// The sheet behind the Options button in System Settings.
@MainActor
final class OptionsPanel: NSObject {
    let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)

    private let speed = popUp("Speed", ["Slow", "Normal", "Fast"])
    private let density = popUp("Density", ["Light", "Normal", "Full"])
    private let characterSize = popUp("Character size", ["Small", "Normal", "Large", "Extra large"])
    private let color = popUp("Colour", ["Rotating", "Green", "Cyan", "Amber", "Red"])
    private let showsSkull = NSButton(checkboxWithTitle: "Show the skull", target: nil, action: nil)
    private let styles = ["Force field", "Hologram", "Swarm"].map { NSButton(checkboxWithTitle: $0, target: nil, action: nil) }
    private let firstSkull = popUp("First skull complete after", RainOptions.firstSkullChoices.map(duration))
    private let stay = popUp("Each skull stays for", RainOptions.stayChoices.map(duration))
    private let gap = popUp("Rain between skulls", RainOptions.gapChoices.map(duration))
    private let roundBreak = popUp("Rain after all styles", RainOptions.breakChoices.map(duration))
    private let showsCaption = NSButton(checkboxWithTitle: "Show a caption below the skull", target: nil, action: nil)
    private let caption = NSTextField(string: "")
    private let sparesScreen = NSButton(checkboxWithTitle: "Protect against burn-in", target: nil, action: nil)

    private let failure = NSTextField(labelWithString: "⚠️ Could not be saved")

    override init() {
        super.init()
        build()
    }

    /// Shows what is stored now. While the sheet is open it stays as it is, with what was changed in it.
    func prepare(_ options: @autoclosure () -> RainOptions) {
        guard !window.isVisible, window.sheetParent == nil else { return }
        show(options())
        failure.isHidden = true
        fitDisplay()
        window.makeFirstResponder(speed)
        speed.scrollToVisible(speed.bounds)
    }

    private nonisolated static func duration(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds) seconds" : seconds == 60 ? "1 minute" : "\(seconds / 60) minutes"
    }

    private static func popUp(_ label: String, _ titles: [String]) -> NSPopUpButton {
        let button = NSPopUpButton()
        button.addItems(withTitles: titles)
        button.setAccessibilityLabel(label)
        return button
    }

    // MARK: - Layout

    private func build() {
        func note(_ text: String) -> NSTextField {
            let note = NSTextField(wrappingLabelWithString: text)
            note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            note.textColor = .secondaryLabelColor
            note.preferredMaxLayoutWidth = 300
            return note
        }
        func row(_ label: String, _ view: NSView) -> [NSView] {
            [NSTextField(labelWithString: label.isEmpty ? "" : "\(label):"), view]
        }
        func row(_ button: NSPopUpButton) -> [NSView] { row(button.accessibilityLabel() ?? "", button) }
        let styleRow = NSStackView(views: styles)
        styleRow.spacing = 14
        caption.setAccessibilityLabel("Caption text")
        caption.placeholderString = "Your own words"
        caption.widthAnchor.constraint(equalToConstant: 300).isActive = true
        let grid = NSGridView(views: [
            row(speed), row(density), row(characterSize), row(color),
            row("Skull", showsSkull), row("Styles", styleRow), row(firstSkull), row(stay), row(gap), row(roundBreak),
            row("Caption", showsCaption), row("Text", caption),
            row("", note("Up to \(RainOptions.longestCaption) characters. Without text there is no caption.")),
            row("OLED screens", sparesScreen),
            row("", note("Moves everything very slowly by a few pixels and dims the caption once there was time to read it.")),
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        for index in [4, 10, 13] { grid.row(at: index).topPadding = 10 }

        let reset = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetToDefaults))
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        let done = NSButton(title: "OK", target: self, action: #selector(confirm))
        cancel.keyEquivalent = "\u{1b}"
        done.keyEquivalent = "\r"
        let space = NSView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [reset, failure, space, cancel, done])
        let scroll = scrolling(grid)
        let all = NSStackView(views: [scroll, buttons])
        all.orientation = .vertical
        all.alignment = .leading
        all.spacing = 20 - Self.ring
        all.edgeInsets = NSEdgeInsets(top: 20 - Self.ring, left: 20 - Self.ring, bottom: 20, right: 20 - Self.ring)
        buttons.edgeInsets = NSEdgeInsets(top: 0, left: Self.ring, bottom: 0, right: Self.ring)
        buttons.widthAnchor.constraint(equalTo: scroll.widthAnchor).isActive = true

        for button in styles + [showsSkull, showsCaption] {
            button.target = self
            button.action = #selector(updateControls)
        }
        failure.isHidden = true
        window.title = "Matrix Skull Options"
        window.isReleasedWhenClosed = false
        window.contentView = all
        window.initialFirstResponder = speed
        window.autorecalculatesKeyViewLoop = true
    }

    private func fitDisplay() {
        guard let size = window.contentView?.fittingSize else { return }
        // Leaves room for the title bar above the sheet.
        let room = max(300, (NSScreen.main?.visibleFrame.height ?? 800) - 60)
        window.setContentSize(NSSize(width: size.width, height: min(size.height, room)))
    }

    /// Space for the ring around the control that has the keyboard.
    private static let ring = 4.0

    private final class ClipView: NSClipView {
        override var isFlipped: Bool { true }
    }

    /// As high as the options if there is room for them. On a small display they scroll.
    private func scrolling(_ grid: NSView) -> NSScrollView {
        let scroll = NSScrollView(), document = NSStackView(views: [grid])
        document.edgeInsets = NSEdgeInsets(top: Self.ring, left: Self.ring, bottom: Self.ring, right: Self.ring)
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.contentView = ClipView()
        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let height = scroll.heightAnchor.constraint(equalTo: document.heightAnchor)
        height.priority = .init(490)
        NSLayoutConstraint.activate([
            height, scroll.widthAnchor.constraint(equalTo: document.widthAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        ])
        return scroll
    }

    // MARK: - Values

    private func show(_ options: RainOptions) {
        func select<T: Equatable>(_ button: NSPopUpButton, _ value: T, of choices: [T]) {
            button.selectItem(at: choices.firstIndex(of: value) ?? 0)
        }
        select(speed, options.speed, of: RainOptions.Speed.allCases)
        select(density, options.density, of: RainOptions.Density.allCases)
        select(characterSize, options.characterSize, of: RainOptions.CharacterSize.allCases)
        select(color, options.color, of: RainOptions.Color.allCases)
        select(firstSkull, options.firstSkull, of: RainOptions.firstSkullChoices)
        select(stay, options.stay, of: RainOptions.stayChoices)
        select(gap, options.gap, of: RainOptions.gapChoices)
        select(roundBreak, options.roundBreak, of: RainOptions.breakChoices)
        showsSkull.state = options.showsSkull ? .on : .off
        for (button, style) in zip(styles, SkullStyle.allCases) { button.state = options.styles.contains(style) ? .on : .off }
        showsCaption.state = options.showsCaption ? .on : .off
        caption.stringValue = options.caption
        sparesScreen.state = options.sparesScreen ? .on : .off
        updateControls()
    }

    /// What the controls say now.
    private var options: RainOptions {
        var options = RainOptions()
        options.speed = RainOptions.Speed.allCases[speed.indexOfSelectedItem]
        options.density = RainOptions.Density.allCases[density.indexOfSelectedItem]
        options.characterSize = RainOptions.CharacterSize.allCases[characterSize.indexOfSelectedItem]
        options.color = RainOptions.Color.allCases[color.indexOfSelectedItem]
        options.firstSkull = RainOptions.firstSkullChoices[firstSkull.indexOfSelectedItem]
        options.stay = RainOptions.stayChoices[stay.indexOfSelectedItem]
        options.gap = RainOptions.gapChoices[gap.indexOfSelectedItem]
        options.roundBreak = RainOptions.breakChoices[roundBreak.indexOfSelectedItem]
        options.showsSkull = showsSkull.state == .on
        options.styles = zip(styles, SkullStyle.allCases).filter { $0.0.state == .on }.map(\.1)
        options.caption = RainOptions.clean(caption.stringValue)
        options.showsCaption = showsCaption.state == .on && !options.caption.isEmpty
        options.sparesScreen = sparesScreen.state == .on
        return options
    }

    /// Greys out what has no effect, and the last style that is left, so that there is always one.
    @objc private func updateControls() {
        let isOn = showsSkull.state == .on, chosen = styles.filter { $0.state == .on }
        for button in styles { button.isEnabled = isOn && chosen != [button] }
        for button in [firstSkull, stay, gap, roundBreak] { button.isEnabled = isOn }
        showsCaption.isEnabled = isOn
        caption.isEnabled = isOn && showsCaption.state == .on
    }

    // MARK: - Buttons

    @objc private func resetToDefaults() { show(RainOptions()) }

    @objc private func cancel() { close() }

    @objc private func confirm() {
        if OptionsStore.save(options) { return close() }
        failure.isHidden = false
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: failure.stringValue])
    }

    private func close() {
        if let parent = window.sheetParent { parent.endSheet(window) } else { window.close() }
    }
}
