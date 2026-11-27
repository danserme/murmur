import AppKit
import SwiftUI
import Translation

struct ContentView: View {
    @Environment(Workspace.self) private var workspace
    @State private var isDropTargeted = false

    var body: some View {
        @Bindable var workspace = workspace

        VStack(spacing: 0) {
            HeaderBar()
            CaptureBar()
                .padding(.horizontal, LTTheme.spaceLG)
                .padding(.top, 6)
                .padding(.bottom, LTTheme.spaceMD)

            HStack(alignment: .top, spacing: 0) {
                transcriptSide
                Rectangle()
                    .fill(LTTheme.hairline)
                    .frame(width: 1)
                    .padding(.vertical, 8)
                PreviewPane(
                    title: "Summary",
                    text: summaryBinding,
                    placeholder: workspace.summaryAvailability,
                    isBusy: workspace.phase == .summarizing,
                    progress: nil,
                    isEditable: workspace.phase != .summarizing,
                    primary: PaneAction(
                        title: "Summarize",
                        systemImage: "text.alignleft",
                        help: "Write a summary of the transcript",
                        isEnabled: workspace.canSummarize,
                        shortcut: KeyboardShortcut("s", modifiers: [.command, .shift]),
                        perform: workspace.summarizeTranscript
                    ),
                    showsStop: workspace.phase == .summarizing,
                    copyAction: workspace.copySummary,
                    locatesSource: true
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(LTTheme.canvas)
        .tint(LTTheme.accent)
        .frame(minWidth: 1040, minHeight: 640)
        .translationTask(workspace.translationConfiguration) { session in
            await workspace.translate(using: session)
        }
        .task {
            await workspace.loadLanguages()
        }
        .fileImporter(
            isPresented: $workspace.isFileImporterPresented,
            allowedContentTypes: workspace.allowedContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    workspace.importFile(from: url)
                }
            case .failure(let error):
                workspace.errorMessage = error.localizedDescription
            }
        }
        .overlay {
            if isDropTargeted {
                DropOverlay(languageTitle: workspace.languageTitle)
                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            workspace.importFile(from: url)
            return true
        } isTargeted: { targeted in
            withAnimation(.spring(duration: 0.25, bounce: 0)) { isDropTargeted = targeted }
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { workspace.errorMessage != nil },
                set: { if !$0 { workspace.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { workspace.errorMessage = nil }
        } message: {
            Text(workspace.errorMessage ?? "")
        }
    }

    private var isTranscribing: Bool {
        workspace.phase == .transcribing || workspace.phase == .preparing
    }

    private var transcriptTabs: Binding<Workspace.TranscriptTab>? {
        guard workspace.showsTranslationTab else { return nil }
        return Binding(
            get: { workspace.transcriptTab },
            set: { workspace.transcriptTab = $0 }
        )
    }

    private var translateAction: PaneAction {
        PaneAction(
            title: "Translate",
            systemImage: "translate",
            help: "Translate the transcript to English on this Mac",
            isEnabled: workspace.canTranslate,
            shortcut: KeyboardShortcut("t", modifiers: [.command, .shift]),
            perform: workspace.requestTranslation
        )
    }

    @ViewBuilder
    private var transcriptSide: some View {
        if workspace.showsTranslationTab && workspace.transcriptTab == .translation {
            PreviewPane(
                title: "Translation",
                tabs: transcriptTabs,
                text: translationBinding,
                placeholder: "Press Translate to get an English version of the transcript.",
                isBusy: workspace.isTranslating,
                progress: workspace.translationProgress,
                isEditable: !workspace.isTranslating,
                primary: translateAction,
                showsStop: workspace.isTranslating,
                copyAction: workspace.copyTranslation
            )
        } else {
            PreviewPane(
                title: "Transcript",
                tabs: transcriptTabs,
                text: transcriptBinding,
                placeholder: transcriptPlaceholder,
                isBusy: isTranscribing,
                progress: isTranscribing ? workspace.jobProgress : nil,
                isEditable: !isTranscribing,
                primary: PaneAction(
                    title: "Transcribe",
                    systemImage: "waveform",
                    help: "Turn this recording into text",
                    isEnabled: workspace.canTranscribe,
                    shortcut: KeyboardShortcut("t", modifiers: .command),
                    perform: workspace.transcribeCurrentFile
                ),
                secondary: workspace.needsTranslation ? translateAction : nil,
                showsLanguage: true,
                showsStop: isTranscribing,
                copyAction: workspace.copyTranscript,
                sourceHighlight: workspace.sourceHighlight,
                sourceHighlightTick: workspace.sourceHighlightTick
            )
        }
    }

    private var translationBinding: Binding<String> {
        Binding(
            get: { workspace.translation },
            set: { workspace.replaceTranslation($0) }
        )
    }

    private var transcriptBinding: Binding<String> {
        Binding(
            get: { workspace.displayedTranscript },
            set: { workspace.replaceTranscript($0) }
        )
    }

    private var summaryBinding: Binding<String> {
        Binding(
            get: { workspace.summary },
            set: { workspace.replaceSummary($0) }
        )
    }

    private var transcriptPlaceholder: String {
        if workspace.recording == nil && !workspace.capture.isRecording {
            return "Record or open a file to transcribe it here, or type or paste text."
        }
        return "The transcript will appear as speech is recognized on this Mac."
    }
}

private struct HeaderBar: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Image("AppLogo")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(height: 20)
                .foregroundStyle(colorScheme == .dark ? Color.white : LTTheme.brand)
                .accessibilityLabel("murmur")

            Spacer(minLength: 8)

            AppearanceToggle()
            SettingsLink {
                Label("Settings", systemImage: "slider.horizontal.3")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(LTTheme.muted)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Open settings")
        }
        .padding(.leading, 52)
        .padding(.trailing, 18)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

/// One row, three states: empty (record or bring a file), recording (stop + timer), loaded (file + player).
private struct CaptureBar: View {
    @Environment(Workspace.self) private var workspace

    private var isRecording: Bool { workspace.capture.isRecording }

    var body: some View {
        HStack(spacing: 14) {
            RecordButton()
                .layoutPriority(2)

            Group {
                if isRecording {
                    Text("Listening on this Mac…")
                        .font(LTTheme.statusFont)
                        .foregroundStyle(LTTheme.muted)
                } else if let recording = workspace.recording {
                    loaded(recording)
                } else {
                    emptyHint
                }
            }
            .transition(.opacity)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .background(LTTheme.wash)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(isRecording ? LTTheme.record.opacity(0.28) : LTTheme.hairline, lineWidth: 0.5)
        )
        .shadow(color: Color.black.opacity(0.04), radius: 18, y: 8)
        .animation(.spring(duration: 0.3, bounce: 0), value: isRecording)
        .animation(.spring(duration: 0.3, bounce: 0), value: workspace.recording?.fileURL)
    }

    private var emptyHint: some View {
        HStack(spacing: 4) {
            Text("or drop an audio file anywhere, or")
                .fixedSize()
                .foregroundStyle(LTTheme.muted)
            Button("choose one…") {
                workspace.isFileImporterPresented = true
            }
            .buttonStyle(.plain)
            .foregroundStyle(LTTheme.accent)
            .pointerStyle(.link)
            .disabled(workspace.phase.isBusy)
            .help("Choose an audio or video file to transcribe")
        }
        .font(LTTheme.statusFont)
        .lineLimit(1)
    }

    private func loaded(_ recording: ImportedRecording) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(recording.displayName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(LTTheme.ink)
                Text(workspace.statusMessage)
                    .font(.system(size: 12))
                    .foregroundStyle(LTTheme.muted)
                    .help(workspace.statusMessage)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(minWidth: 120, alignment: .leading)

            Spacer(minLength: 8)

            AudioPreview(url: recording.fileURL)

            Button {
                workspace.isFileImporterPresented = true
            } label: {
                Label("Open another file", systemImage: "folder")
            }
            .buttonStyle(LTIconButtonStyle())
            .disabled(workspace.phase.isBusy)
            .help("Open another audio file")
        }
    }
}

private struct DropOverlay: View {
    let languageTitle: String

    var body: some View {
        ZStack {
            LTTheme.canvas.opacity(0.82)
            RoundedRectangle(cornerRadius: LTTheme.radius, style: .continuous)
                .strokeBorder(LTTheme.accent.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [7, 6]))
                .padding(LTTheme.spaceMD)
            VStack(spacing: 10) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 30, weight: .regular))
                    .foregroundStyle(LTTheme.accent)
                Text("Drop to transcribe")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(LTTheme.ink)
                Text("In \(languageTitle), on this Mac")
                    .font(LTTheme.statusFont)
                    .foregroundStyle(LTTheme.muted)
            }
        }
        .background(.ultraThinMaterial)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A single pill: "Record" at rest, "Stop · 0:12" while listening, with a level-driven halo.
private struct RecordButton: View {
    @Environment(Workspace.self) private var workspace

    private var isRecording: Bool { workspace.capture.isRecording }
    private var level: CGFloat { CGFloat(workspace.capture.level) }
    private var fill: Color { isRecording ? LTTheme.record : LTTheme.brand }

    var body: some View {
        Button(action: workspace.toggleRecording) {
            HStack(spacing: 8) {
                Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: isRecording ? 10 : 13, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(isRecording ? "Stop" : "Record")
                    .foregroundStyle(Color.white)
                if isRecording {
                    Text(Self.format(workspace.capture.elapsed))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.8))
                        .transition(.opacity)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(fill, in: Capsule())
            .background(
                Capsule()
                    .stroke(LTTheme.record.opacity(isRecording ? 0.2 + (0.4 * level) : 0), lineWidth: 2)
                    .padding(-3 - (3 * level))
            )
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .disabled(!workspace.canRecord && !isRecording)
        .help(isRecording ? "Stop recording (⌘R)" : "Record from this Mac (⌘R)")
        .accessibilityLabel(isRecording ? "Stop recording" : "Record")
        .animation(.easeOut(duration: 0.08), value: workspace.capture.level)
        .animation(.spring(duration: 0.3, bounce: 0), value: isRecording)
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct LanguagePicker: View {
    @Environment(Workspace.self) private var workspace
    @State private var isHovering = false

    private var isEnabled: Bool {
        workspace.canChangeLanguage && !workspace.availableLanguages.isEmpty
    }

    var body: some View {
        Menu {
            Picker("Spoken language", selection: selection) {
                ForEach(workspace.availableLanguages, id: \.identifier) { locale in
                    Text(TranscriptionLanguage.title(for: locale)).tag(locale.identifier)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(workspace.languageTitle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isEnabled ? LTTheme.muted : LTTheme.muted.opacity(0.5))
            .padding(.horizontal, 8)
            .frame(height: LTTheme.controlHeight)
            .background(isHovering && isEnabled ? LTTheme.ink.opacity(0.05) : Color.clear)
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovering = $0 }
        .pointerStyle(isEnabled ? .link : .default)
        .disabled(!isEnabled)
        .help("Language spoken in the recording. Changing it lets you transcribe again.")
        .accessibilityLabel("Spoken language")
        .accessibilityValue(workspace.languageTitle)
    }

    private var selection: Binding<String> {
        Binding(
            get: {
                workspace.availableLanguages
                    .first { TranscriptionLanguage.matches($0, workspace.transcriptionLocale) }?
                    .identifier ?? workspace.transcriptionLocale.identifier
            },
            set: { identifier in
                if let locale = workspace.availableLanguages.first(where: { $0.identifier == identifier }) {
                    workspace.setLanguage(locale)
                }
            }
        )
    }
}

private struct PaneAction {
    let title: String
    let systemImage: String
    let help: String
    let isEnabled: Bool
    let shortcut: KeyboardShortcut
    let perform: () -> Void
}

private struct PreviewPane: View {
    @Environment(Workspace.self) private var workspace

    let title: String
    var tabs: Binding<Workspace.TranscriptTab>? = nil
    let text: Binding<String>
    let placeholder: String
    let isBusy: Bool
    var progress: Double? = nil
    let isEditable: Bool
    let primary: PaneAction
    var secondary: PaneAction? = nil
    var showsLanguage = false
    let showsStop: Bool
    let copyAction: () -> Void
    var locatesSource = false
    var sourceHighlight: NSRange?
    var sourceHighlightTick = 0

    @State private var streamContentHeight: CGFloat = 0
    @State private var streamViewportHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let tabs {
                    PaneTabs(selection: tabs)
                } else {
                    PaneLabel(title: title, isSelected: false)
                }
                if isBusy && tabs == nil {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(LTTheme.muted)
                }
                Spacer(minLength: 8)
                if !text.wrappedValue.isEmpty {
                    CopyButton(subject: title.lowercased(), action: copyAction)
                }
                if showsStop {
                    Button(action: workspace.stop) {
                        Label("Stop", systemImage: "stop.fill")
                    }
                    .buttonStyle(LTActionButtonStyle())
                    .keyboardShortcut(".", modifiers: .command)
                    .help("Stop \(title.lowercased())")
                } else {
                    if showsLanguage {
                        LanguagePicker()
                    }
                    if let secondary {
                        Button(action: secondary.perform) {
                            Label(secondary.title, systemImage: secondary.systemImage)
                        }
                        .buttonStyle(LTIconButtonStyle())
                        .disabled(!secondary.isEnabled)
                        .help(secondary.help)
                        .keyboardShortcut(secondary.shortcut)
                    }
                    actionButton(primary, emphasized: true)
                }
            }
            .padding(.horizontal, LTTheme.spaceLG)
            .padding(.top, 4)

            if isBusy {
                Group {
                    if let progress {
                        ProgressView(value: progress, total: 1)
                    } else {
                        ProgressView()
                    }
                }
                .progressViewStyle(.linear)
                .tint(LTTheme.accent)
                .padding(.horizontal, LTTheme.spaceLG)
            }

            paneBody
                .font(LTTheme.bodyFont)
                .lineSpacing(7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, LTTheme.spaceLG)
                .padding(.bottom, LTTheme.spaceLG)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func actionButton(_ action: PaneAction, emphasized: Bool) -> some View {
        Button(action: action.perform) {
            Label(action.title, systemImage: action.systemImage)
        }
        .buttonStyle(LTActionButtonStyle(emphasized: emphasized))
        .disabled(!action.isEnabled)
        .help(action.help)
        .keyboardShortcut(action.shortcut)
    }

    @ViewBuilder
    private var paneBody: some View {
        if isBusy {
            streamingBody
        } else {
            editorBody
        }
    }

    private var isStreamOverflowing: Bool {
        streamViewportHeight > 0 && streamContentHeight > streamViewportHeight + 1
    }

    private var streamingBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        if text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(placeholder)
                                .foregroundStyle(LTTheme.muted.opacity(0.8))
                        } else {
                            Text(text.wrappedValue)
                                .foregroundStyle(LTTheme.ink)
                                .textSelection(.enabled)
                                .tint(LTTheme.accent)
                        }
                    }
                    .font(LTTheme.bodyFont)
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    Color.clear
                        .frame(height: 1)
                        .id("stream-tail")
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _, height in
                    streamContentHeight = height
                }
            }
            .defaultScrollAnchor(.top, for: .initialOffset)
            .defaultScrollAnchor(isStreamOverflowing ? .bottom : .top, for: .sizeChanges)
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { _, height in
                streamViewportHeight = height
            }
            .onChange(of: text.wrappedValue) {
                followStream(proxy)
            }
            .onChange(of: isStreamOverflowing) { _, overflowing in
                if overflowing { followStream(proxy) }
            }
        }
    }

    private func followStream(_ proxy: ScrollViewProxy) {
        guard isStreamOverflowing else { return }
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            proxy.scrollTo("stream-tail", anchor: .bottom)
        }
    }

    private var editorBody: some View {
        PaneTextView(
            text: text,
            placeholder: placeholder,
            isEditable: isEditable,
            highlight: sourceHighlight,
            highlightTick: sourceHighlightTick,
            locatesSource: locatesSource,
            onRevealSource: locatesSource ? { [workspace] selection in
                workspace.revealSource(for: selection)
            } : nil,
            onSelectionCleared: locatesSource ? { [workspace] in
                workspace.clearSourceHighlight()
            } : nil
        )
    }
}

/// Icon-only copy control that briefly turns into a "Copied" confirmation.
private struct CopyButton: View {
    let subject: String
    let action: () -> Void

    @State private var showsConfirmation = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 6) {
            if showsConfirmation {
                Text("Copied")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(LTTheme.accent)
                    .transition(.opacity.combined(with: .offset(x: 6)))
            }
            Button {
                action()
                confirm()
            } label: {
                Label(
                    showsConfirmation ? "Copied" : "Copy",
                    systemImage: showsConfirmation ? "checkmark" : "doc.on.doc"
                )
                .foregroundStyle(showsConfirmation ? LTTheme.accent : LTTheme.ink.opacity(0.78))
                .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(LTIconButtonStyle())
            .help("Copy \(subject) to the clipboard")
        }
        .animation(.easeOut(duration: 0.18), value: showsConfirmation)
        .onDisappear { resetTask?.cancel() }
    }

    private func confirm() {
        showsConfirmation = true
        AccessibilityNotification.Announcement("Copied \(subject)").post()
        resetTask?.cancel()
        resetTask = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            showsConfirmation = false
        }
    }
}

private struct PaneLabel: View {
    let title: String
    let isSelected: Bool

    var body: some View {
        Text(title)
            .font(LTTheme.labelFont)
            .tracking(0.8)
            .textCase(.uppercase)
            .foregroundStyle(isSelected ? LTTheme.ink : LTTheme.muted)
    }
}

private struct PaneTabs: View {
    @Binding var selection: Workspace.TranscriptTab

    var body: some View {
        HStack(spacing: 14) {
            tab("Transcript", .transcript)
            tab("Translation", .translation)
        }
    }

    private func tab(_ title: String, _ value: Workspace.TranscriptTab) -> some View {
        Button {
            selection = value
        } label: {
            PaneLabel(title: title, isSelected: selection == value)
                .padding(.vertical, 4)
                .overlay(alignment: .bottom) {
                    Capsule()
                        .fill(LTTheme.accent)
                        .frame(height: 1.5)
                        .opacity(selection == value ? 1 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("Show the \(title.lowercased())")
        .animation(.easeOut(duration: 0.15), value: selection)
    }
}

private struct LTActionButtonStyle: ButtonStyle {
    var emphasized = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(.system(size: 13, weight: emphasized ? .semibold : .medium))
            .foregroundStyle(foreground(configuration))
            .padding(.horizontal, 12)
            .frame(height: LTTheme.controlHeight)
            .background(background(configuration))
            .overlay(
                Capsule()
                    .strokeBorder(LTTheme.hairline, lineWidth: 0.5)
            )
            .clipShape(Capsule())
            .opacity(configuration.isPressed ? 0.72 : 1)
            .pointerStyle(isEnabled ? .link : .default)
    }

    private func foreground(_ configuration: Configuration) -> Color {
        if !isEnabled { return LTTheme.muted.opacity(0.5) }
        return emphasized ? LTTheme.ink : LTTheme.ink.opacity(0.78)
    }

    private func background(_ configuration: Configuration) -> Color {
        if !isEnabled { return LTTheme.wash.opacity(0.5) }
        if emphasized { return LTTheme.ink.opacity(configuration.isPressed ? 0.08 : 0.05) }
        return LTTheme.wash
    }
}
