import AppKit

enum LoginDockState {
    case off, pending, enabled
}

final class PreferencesWindow: NSWindowController, NSWindowDelegate {
    var onClose: (() -> Void)?
    private var bindings: [(Layout, LoginDockState) -> Void] = []
    private var actions: [PreferenceAction] = []

    init(change: @escaping ((inout Layout) -> Void) -> Void, toggleLogin: @escaping () -> Void,
         openLoginItems: @escaping () -> Void, enableWindowSwitching: @escaping () -> Void) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 525, height: 540),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = "Docky Lite Preferences"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.center()

        let tabs = NSTabView()
        tabs.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(tabs)
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 18),
            tabs.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            tabs.topAnchor.constraint(equalTo: container.topAnchor, constant: 12),
            tabs.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -17)
        ])
        window.contentView = container

        let appearance = NSStackView()
        appearance.spacing = 12
        appearance.addArrangedSubview(slider("Dock Size", range: 42...96, unit: " pt", key: \.dockSize, change: change))
        appearance.addArrangedSubview(slider("Icon Size", range: 24...90, unit: " pt", key: \.iconSize, change: change))
        appearance.addArrangedSubview(slider("Icon Inset", range: 0...8, unit: " pt", key: \.iconPadding, change: change))
        appearance.addArrangedSubview(slider("Item Spacing", range: 0...24, unit: " pt", key: \.itemSpacing, change: change))
        appearance.addArrangedSubview(slider("Corner Radius", range: 12...48, unit: " pt", key: \.cornerRadius, change: change))
        appearance.addArrangedSubview(section("Background"))
        appearance.addArrangedSubview(backgroundPicker(change: change))
        appearance.addArrangedSubview(slider("Background Blur", range: 0...100, unit: "%", key: \.blur, change: change))
        appearance.addArrangedSubview(slider("Background Transparency", range: 0...90, unit: "%", key: \.transparency, change: change))
        appearance.addArrangedSubview(slider("Darkness", range: 0...100, unit: "%", key: \.darkness, change: change))
        appearance.addArrangedSubview(section("Applications"))
        appearance.addArrangedSubview(checkBox("Dim idle app icons", key: \.dimIdleIcons, change: change))
        appearance.addArrangedSubview(checkBox("Show running indicators", key: \.showRunningIndicators, change: change))
        appearance.addArrangedSubview(checkBox("Show unpinned running apps", key: \.showUnpinnedApps, change: change))
        appearance.addArrangedSubview(checkBox("Shade the unpinned app group", key: \.shadeRunningGroup, change: change))
        addTab("Appearance", stack: appearance, to: tabs)

        let behavior = NSStackView()
        behavior.spacing = 12
        let login = NSButton(checkboxWithTitle: "Start at login and hide the macOS Dock", target: nil, action: nil)
        login.allowsMixedState = true
        bind(login) { _ in toggleLogin() }
        behavior.addArrangedSubview(login)
        let loginStatus = NSTextField(labelWithString: "")
        loginStatus.textColor = .secondaryLabelColor
        loginStatus.font = .systemFont(ofSize: 11)
        behavior.addArrangedSubview(loginStatus)
        let loginItems = pushButton("Open Login Items…", action: openLoginItems)
        behavior.addArrangedSubview(loginItems)
        bindings.append { _, state in
            switch state {
            case .off:
                login.state = .off
                loginStatus.stringValue = "The macOS Dock is restored when you quit Docky Lite."
            case .pending:
                login.state = .mixed
                loginStatus.stringValue = "Allow Docky Lite in Login Items to finish enabling this."
            case .enabled:
                login.state = .on
                loginStatus.stringValue = "The macOS Dock is restored when you quit Docky Lite."
            }
            loginItems.isHidden = state != .pending
        }
        behavior.addArrangedSubview(section("Docky Lite"))
        let autoHide = NSButton(checkboxWithTitle: "Automatically hide Docky Lite", target: nil, action: nil)
        bind(autoHide) { sender in change { $0.autoHide = sender.state == .on } }
        bindings.append { layout, _ in autoHide.state = layout.autoHide ? .on : .off }
        behavior.addArrangedSubview(autoHide)
        behavior.addArrangedSubview(slider("Auto-Hide Delay", range: 0.2...4, unit: " s", step: 0.1,
                                         key: \.autoHideDelay, change: change))
        behavior.addArrangedSubview(checkBox("Follow the pointer’s display", key: \.followPointer, change: change))
        behavior.addArrangedSubview(checkBox("Show on all Spaces", key: \.showOnAllSpaces, change: change))
        behavior.addArrangedSubview(checkBox("Hide in fullscreen", key: \.hideInFullscreen, change: change))
        let downloads = NSButton(checkboxWithTitle: "Watch Downloads for previews and new files", target: nil, action: nil)
        bind(downloads) { sender in change { $0.watchDownloads = sender.state == .on } }
        bindings.append { layout, _ in downloads.state = layout.watchDownloads == true ? .on : .off }
        behavior.addArrangedSubview(downloads)
        let thumbnails = NSButton(checkboxWithTitle: "Show window thumbnails on hover", target: nil, action: nil)
        bind(thumbnails) { sender in change { $0.windowThumbnails = sender.state == .on } }
        behavior.addArrangedSubview(thumbnails)
        let permission = pushButton("Allow Screen Recording for Thumbnails…") {
            if !CGRequestScreenCaptureAccess() {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
        }
        behavior.addArrangedSubview(permission)
        bindings.append { model, _ in
            thumbnails.state = model.windowThumbnails == true ? .on : .off
            permission.isHidden = model.windowThumbnails != true || CGPreflightScreenCaptureAccess()
        }
        behavior.addArrangedSubview(pushButton("Enable Window Switching…", action: enableWindowSwitching))
        addTab("Behavior", stack: behavior, to: tabs)

        let layout = NSStackView()
        layout.spacing = 12
        let grouping = NSButton(checkboxWithTitle: "Create folders by dropping one app onto another", target: nil, action: nil)
        bind(grouping) { sender in
            change {
                var options = $0.preferences
                options.groupAppsByDragging = sender.state == .on
                $0.dockPreferences = options
            }
        }
        bindings.append { model, _ in grouping.state = model.preferences.groupAppsByDragging != false ? .on : .off }
        layout.addArrangedSubview(grouping)
        layout.addArrangedSubview(slider("Spacer Width", range: 8...48, unit: " pt", key: \.spacerWidth, change: change))
        layout.addArrangedSubview(pushButton("Add Spacer", action: { change { $0.insertSpacer() } }))
        layout.addArrangedSubview(pushButton("Add Flexible Spacer", action: { change { $0.insertFlexibleSpacer() } }))
        layout.addArrangedSubview(pushButton("Add Separator", action: { change { $0.insertDivider() } }))
        layout.addArrangedSubview(separatorPicker(change: change))
        layout.addArrangedSubview(section("System Controls"))
        let utilities = NSStackView()
        utilities.spacing = 8
        for kind in [Tile.Kind.launchpad, .missionControl] {
            if let name = kind.systemUtility?.deletingPathExtension().lastPathComponent {
                let button = pushButton("Add " + name, action: { change { $0.addUtility(kind) } })
                utilities.addArrangedSubview(button)
                bindings.append { layout, _ in button.isEnabled = !layout.pinned.contains { $0.kind == kind } }
            }
        }
        layout.addArrangedSubview(utilities)
        let info = NSTextField(wrappingLabelWithString: "Drag a spacer or separator to move it. Right-click it to remove it.")
        info.textColor = .secondaryLabelColor
        layout.addArrangedSubview(info)
        addTab("Layout", stack: layout, to: tabs)
    }

    required init?(coder: NSCoder) { nil }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.onClose?() }
    }

    func update(layout: Layout, login: LoginDockState) {
        for update in bindings { update(layout, login) }
    }

    private func addTab(_ title: String, stack: NSStackView, to tabs: NSTabView) {
        let item = NSTabViewItem(identifier: title)
        item.label = title
        let page = NSView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        page.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 19),
            stack.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -19),
            stack.topAnchor.constraint(equalTo: page.topAnchor, constant: 19),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: page.bottomAnchor, constant: -14)
        ])
        item.view = page
        tabs.addTabViewItem(item)
    }

    private func section(_ title: String) -> NSTextField {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        return heading
    }

    private func slider(_ title: String, range: ClosedRange<Double>, unit: String, step: Double = 1,
                        key: WritableKeyPath<DockPreferences, Double>,
                        change: @escaping ((inout Layout) -> Void) -> Void) -> NSView {
        let label = NSTextField(labelWithString: title)
        let slider = NSSlider(value: range.lowerBound, minValue: range.lowerBound, maxValue: range.upperBound,
                              target: nil, action: nil)
        slider.isContinuous = false
        slider.setAccessibilityLabel(title)
        let reading = NSTextField(labelWithString: "")
        reading.alignment = .right
        reading.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        reading.textColor = .secondaryLabelColor
        let row = NSStackView(views: [label, slider, reading])
        row.alignment = .centerY
        row.spacing = 8
        label.widthAnchor.constraint(equalToConstant: 174).isActive = true
        slider.widthAnchor.constraint(equalToConstant: 170).isActive = true
        reading.widthAnchor.constraint(equalToConstant: 57).isActive = true
        bind(slider) { sender in
            let value = (sender.doubleValue / step).rounded() * step
            change {
                var options = $0.preferences
                options[keyPath: key] = value
                if key == \.dockSize || key == \.iconPadding { options.iconSize = options.effectiveIconSize }
                $0.dockPreferences = options
            }
        }
        bindings.append { layout, _ in
            let options = layout.preferences
            let value = key == \.iconSize ? options.effectiveIconSize : options[keyPath: key]
            if key == \.iconSize { slider.maxValue = min(range.upperBound, options.dockSize - 2 * options.iconPadding) }
            if key == \.autoHideDelay { slider.isEnabled = layout.autoHide }
            if key == \.blur {
                slider.isEnabled = !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                slider.toolTip = slider.isEnabled ? nil : "macOS Reduce Transparency is on"
            }
            slider.doubleValue = value
            reading.stringValue = (step == 1 ? String(Int(value.rounded())) : String(format: "%.1f", value)) + unit
        }
        return row
    }

    private func backgroundPicker(change: @escaping ((inout Layout) -> Void) -> Void) -> NSView {
        let label = NSTextField(labelWithString: "Background Style")
        let picker = NSPopUpButton()
        let modes = DockBackgroundMode.allCases
        picker.addItems(withTitles: modes.map(\.title))
        picker.setAccessibilityLabel(label.stringValue)

        let colorWell = NSColorWell()
        colorWell.setAccessibilityLabel("Custom Background Color")
        colorWell.toolTip = "Choose a color for the Custom Color background"
        colorWell.widthAnchor.constraint(equalToConstant: 40).isActive = true
        colorWell.heightAnchor.constraint(equalToConstant: 24).isActive = true
        bind(picker) { sender in
            guard modes.indices.contains(sender.indexOfSelectedItem) else { return }
            change {
                var options = $0.preferences
                options.backgroundMode = modes[sender.indexOfSelectedItem]
                $0.dockPreferences = options
            }
        }
        bind(colorWell) { sender in
            guard sender.isEnabled, let color = DockBackgroundColor(color: sender.color) else { return }
            change {
                var options = $0.preferences
                options.backgroundColor = color
                $0.dockPreferences = options
            }
        }
        bindings.append { layout, _ in
            let options = layout.preferences
            let mode = options.backgroundMode ?? .system
            picker.selectItem(withTitle: mode.title)
            if mode != .custom, colorWell.isActive { colorWell.deactivate() }
            colorWell.isEnabled = mode == .custom
            let color = options.backgroundColor ?? .standard
            if DockBackgroundColor(color: colorWell.color) != color { colorWell.color = color.appKitColor }
        }
        label.widthAnchor.constraint(equalToConstant: 174).isActive = true
        let row = NSStackView(views: [label, picker, colorWell])
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func separatorPicker(change: @escaping ((inout Layout) -> Void) -> Void) -> NSView {
        let picker = NSPopUpButton()
        let styles = SeparatorStyle.allCases
        picker.addItems(withTitles: styles.map(\.title))
        picker.setAccessibilityLabel("Default Separator Style")
        bind(picker) { sender in
            guard styles.indices.contains(sender.indexOfSelectedItem) else { return }
            let style = styles[sender.indexOfSelectedItem]
            change {
                var options = $0.preferences
                options.separatorStyle = style
                $0.dockPreferences = options
            }
        }
        bindings.append { layout, _ in
            picker.selectItem(withTitle: layout.preferences.defaultSeparatorStyle.title)
        }
        let row = NSStackView(views: [NSTextField(labelWithString: "Default Separator Style"), picker])
        row.alignment = .centerY
        row.spacing = 8
        return row
    }

    private func checkBox(_ title: String, key: WritableKeyPath<DockPreferences, Bool>,
                          change: @escaping ((inout Layout) -> Void) -> Void) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        bind(button) { sender in
            change {
                var options = $0.preferences
                options[keyPath: key] = sender.state == .on
                $0.dockPreferences = options
            }
        }
        bindings.append { layout, _ in button.state = layout.preferences[keyPath: key] ? .on : .off }
        return button
    }

    private func pushButton(_ title: String, action: @escaping () -> Void) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        bind(button) { _ in action() }
        return button
    }

    private func bind<Control: NSControl>(_ control: Control, action: @escaping (Control) -> Void) {
        let target = PreferenceAction { sender in
            if let sender = sender as? Control { action(sender) }
        }
        actions.append(target)
        control.target = target
        control.action = #selector(PreferenceAction.invoke(_:))
    }
}

private final class PreferenceAction: NSObject {
    let action: (NSControl) -> Void

    init(_ action: @escaping (NSControl) -> Void) { self.action = action }

    @objc func invoke(_ sender: NSControl) { action(sender) }
}
