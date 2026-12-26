#if DEBUG
import AppKit

/// Puts the window into a given state so that it can be checked from a picture.
/// It never removes anything and never starts a CLI.
@MainActor enum DebugStates {
    static func apply(to model: AppModel) {
        hideWhenShooting()
        guard let state = LaunchOptions.value("--ui") else { return announce(model) }
        if let folder = LaunchOptions.value("--fin-sheets") {
            DebugFins.writeSheets(to: folder)
            exit(0)
        }
        if ["scanning", "scanning-folder", "waiting"].contains(state) {
            model.showSampleScan(waiting: state == "waiting", isFolder: state == "scanning-folder")
        }
        // For measuring: the scan and the animation go on in a window that is off screen.
        if LaunchOptions.value("--unseen") != nil { NSApp.windows.forEach { $0.orderOut(nil) } }
        let began = ContinuousClock.now
        Task {
            await model.memory.loadTask?.value
            await model.scanTask?.value
            if state == "timing" { DebugFins.note("SCAN \(ContinuousClock.now - began) frames=\(DebugFins.framesDrawn)") }
            await model.layoutTask?.value
            if state.hasPrefix("memory-") {
                DebugMemory.show(state, in: model)
            } else if state.hasPrefix("home-") {
                await DebugHome.show(state, in: model)
            } else if state.hasPrefix("quick") || state.hasPrefix("files") || state.hasPrefix("dup") {
                await DebugFiles.show(state, in: model)
            } else if ["left", "inst", "trash"].contains(where: state.hasPrefix) {
                await DebugSweeps.show(state, in: model)
            } else if state.hasPrefix("disks") {
                DebugDisks.show(state, in: model)
            } else if state.hasPrefix("apps") {
                await DebugApps.show(state, in: model)
            } else {
                show(state, in: model)
            }
            try? await Task.sleep(for: .seconds(1))
            resize()
            hideWhenShooting()
            if LaunchOptions.value("--focus") == "list" { focusList() }
            announce(model)
        }
    }

    private static func show(_ state: String, in model: AppModel) {
        let flagged = model.map.problems.first
        switch state {
        case "bars": model.viewMode = .bars
        case "home": model.showStart()
        case "live-start", "live-chart": model.showSampleLive(chart: state == "live-chart")
        case "deep":
            while let next = model.snapshot?.children(of: model.navigation.current).first(where: { $0.kind == .folder }) {
                model.enter(next.id)
            }
        case "list-filled":
            for info in model.map.problems { model.collect(info.id) }
        case "problem-collapsed": model.tab = .toFree
        case "problem-expanded":
            model.tab = .toFree
            model.selection = flagged?.id
        case "problem-protected":
            model.tab = .toFree
            model.selection = model.map.problems.first { model.refusal(for: $0.id) != nil }?.id
        case "picked", "questions":
            model.chat.isOpen = true
            model.tab = .all
            model.picked = model.map.children.first?.id
            model.questions.isEditing = state == "questions"
        case "problems": model.tab = .toFree
        case "all": model.tab = .all
        case "ask", "chat-empty", "chat-hidden":
            guard let flagged else { return }
            model.askAbout(flagged.id)
            if state != "chat-empty" { model.ask.showSample(for: flagged.id) }
            model.chat.isOpen = state != "chat-hidden"
        case "suggest", "suggest-review":
            model.ask.showSample(for: 0, brief: true)
            model.chat.isOpen = true
            if state == "suggest-review", let first = model.ask.turns[0]?.last?.suggestions?.items.first {
                model.reviewSuggestions([first.id])
            }
        case "review", "confirm-permanent":
            for info in model.map.problems { model.collect(info.id) }
            for info in model.map.children where info.name == "media" { model.collect(info.id) }
            model.collector.openReview()
            if state == "confirm-permanent" { model.collector.requestPermanent() }
        default: break
        }
    }

    /// `--focus list` gives the list the keyboard, so that its selection is drawn as in use.
    private static func focusList() {
        NSApp.activate()
        guard let window = NSApp.windows.first(where: \.isVisible), let content = window.contentView else { return }
        window.makeKeyAndOrderFront(nil)
        var queue = [content]
        while let view = queue.popLast() {
            if view is NSTableView {
                window.makeFirstResponder(view)
                return
            }
            queue += view.subviews
        }
    }

    /// `--size min` or `--size default`.
    private static func resize() {
        guard let size = LaunchOptions.value("--size"),
              let window = NSApp.windows.first(where: \.isVisible) else { return }
        let normal = NSSize(width: 1240, height: size == "tall" ? 1500 : 800)
        window.setContentSize(size == "min" ? window.contentMinSize : normal)
    }

    /// A window that is only drawn into a file need not be seen.
    private static func hideWhenShooting() {
        guard LaunchOptions.value("--shot") != nil else { return }
        // With `--hold` the window stays drawn, though too faint to see, so that its cost can be measured.
        let isHeld = LaunchOptions.value("--hold") != nil
        for window in NSApp.windows {
            window.alphaValue = isHeld ? 0.01 : 0
            window.ignoresMouseEvents = true
            if isHeld && window.isVisible {
                // Above other windows, or one of them covers it and the animation rightly stops.
                window.level = .floating
                window.orderFrontRegardless()
            }
        }
    }

    /// `--shot <file.png>` draws the window into a file, which needs no screen recording permission.
    private static func save() {
        guard let file = LaunchOptions.value("--shot"),
              let window = DebugMemory.settings ?? NSApp.windows.first(where: \.isVisible),
              let view = (window.attachedSheet ?? window).contentView?.superview,
              let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: image)
        DebugFins.draw(into: image, of: view)
        do {
            try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file))
        } catch {
            NSLog("Could not save the picture: %@", error.localizedDescription)
        }
    }

    private static func announce(_ model: AppModel) {
        Task {
            await model.memory.loadTask?.value
            await model.layoutTask?.value
            try? await Task.sleep(for: .seconds(1))
            await model.memory.finish()
            if let seconds = LaunchOptions.value("--hold").flatMap(Int.init) {
                DebugFins.noteState("HELD")
                try? await Task.sleep(for: .seconds(seconds))
                DebugFins.noteState("DONE")
            }
            save()
            let numbers = NSApp.windows.filter(\.isVisible).map { "\($0.windowNumber)" }.joined(separator: " ")
            FileHandle.standardError.write(Data("WINDOWS \(numbers)\n".utf8))
            // Quits as soon as the picture is made.
            if LaunchOptions.value("--shot") != nil { exit(0) }
        }
    }
}
#endif
