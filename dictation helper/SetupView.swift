//
//  SetupView.swift
//  dictation helper
//
//  Three-step first-run setup from the UI v2 plan: one standard system
//  window (content 560×360), fixed size/position across steps, crossfade
//  150 ms, no orb inside. Step 2 keeps access to the existing model library:
//  installed models and custom Hugging Face repositories.
//

import AppKit
import SwiftUI

struct SetupView: View {
    @ObservedObject var model: DictationModel
    @ObservedObject var setup: SetupModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @FocusState private var isCapturingHotkeyFocus: Bool

    private var texts: Texts { setup.texts }

    var body: some View {
        Group {
            if setup.isFinished && setup.isDemo {
                endedView
            } else {
                wizard
            }
        }
        .frame(width: 560, height: 360)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(
            KeyCaptureView(isRecording: $setup.isCapturingHotkey) { hotkey in
                setup.captureHotkey(hotkey)
            }
        )
        .onAppear {
            setup.beginSession()
        }
        .onDisappear {
            setup.endSession()
        }
        .onChange(of: setup.isCapturingHotkey) { _, capturing in
            setup.hotkeyCaptureStateChanged(capturing)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setup.root")
    }

    private var wizard: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                Group {
                    switch setup.step {
                    case 1:
                        shortcutStep
                    case 2:
                        modelStep
                    default:
                        historyStep
                    }
                }
                .id(setup.step)
                .transition(.opacity)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.15),
                value: setup.step
            )
            footer
        }
    }

    private var header: some View {
        HStack {
            Spacer(minLength: 0)
            Text(texts.onboardingStep(setup.step, of: setup.totalSteps))
                .font(.system(size: 13))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .accessibilityIdentifier("setup.step")
        }
        .padding(.horizontal, 24)
        .frame(height: 40)
        .padding(.top, 2)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            hairline
            HStack(spacing: 10) {
                Button(texts.setupSkip) {
                    setup.skip()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .accessibilityIdentifier("setup.skip")

                Spacer(minLength: 0)

                if setup.step > 1 {
                    Button(texts.setupBack) {
                        setup.back()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .accessibilityIdentifier("setup.back")
                }

                if setup.step == setup.totalSteps {
                    Button(texts.setupDone) {
                        setup.next()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("setup.done")
                } else {
                    Button(texts.setupNext) {
                        setup.next()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("setup.next")
                }
            }
            .padding(.horizontal, 24)
            .frame(height: 59)
        }
        .frame(height: 60)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: max(1 / displayScale, 0.5))
    }

    // MARK: Step 1

    private var shortcutStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(texts.setupTryDictationTitle)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("setup.title")

            Text(texts.setupTryDictationIntro)
                .font(.system(size: 14))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 2)

            HStack(spacing: 12) {
                let parts = setup.hotkeyParts
                ForEach(Array(parts.enumerated()), id: \.offset) { item in
                    if item.offset > 0 {
                        Text("+")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                    SetupKeycap(part: item.element, language: texts.language)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(setup.hotkey.displayName(in: texts.language))
            .accessibilityIdentifier("setup.shortcut")

            Button(texts.setupChangeShortcut) {
                setup.toggleHotkeyCapture()
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color(nsColor: .controlAccentColor))
            .frame(maxWidth: .infinity, alignment: .center)
            .accessibilityIdentifier("setup.changeShortcut")

            if setup.isCapturingHotkey || setup.hotkeyFeedback != nil || setup.trialStatus != .idle {
                Text(setup.shortcutMessage())
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 18, alignment: .center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let failure = setup.startFailureMessage {
                VStack(spacing: 4) {
                    Text(failure)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("setup.startFailure")
                    if setup.canOpenSettingsForStartFailure {
                        Button(texts.openSystemSettingsAction) {
                            setup.openSettingsForStartFailure()
                        }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                        .accessibilityIdentifier("setup.startFailure.openSettings")
                    }
                }
                .frame(maxWidth: .infinity)
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 6)
    }

    // MARK: Step 2

    private var modelStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(texts.setupModelTitle)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("setup.title")

            VStack(spacing: 0) {
                ForEach(Array(setup.modelRows.enumerated()), id: \.element.id) { index, descriptor in
                    SetupModelRow(
                        descriptor: descriptor,
                        setup: setup,
                        isFirst: index == 0,
                        isLast: index == setup.modelRows.count - 1
                    )
                }
            }
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    .allowsHitTesting(false)
            }

            downloadStatus
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
        .onAppear {
            setup.prepareSelectedModelIfNeeded()
        }
    }

    @ViewBuilder
    private var downloadStatus: some View {
        if setup.selectedDescriptor.isMLX {
            VStack(alignment: .leading, spacing: 4) {
                switch setup.mlxState {
                case .failed:
                    HStack(spacing: 8) {
                        Text(setup.downloadStatusText ?? texts.setupDownloadFailed)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color(nsColor: .labelColor))
                        Spacer(minLength: 4)
                        Button(texts.setupRetry) {
                            setup.retryDownload()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier("setup.retry")
                    }
                    if let message = setup.downloadFailedMessage, !message.isEmpty {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .lineLimit(2)
                    }
                case .preparing:
                    if let text = setup.downloadStatusText {
                        Text(text)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color(nsColor: .labelColor))
                            .accessibilityIdentifier("setup.progress")
                    }
                    if let fraction = setup.downloadFraction {
                        ProgressView(value: fraction)
                            .progressViewStyle(.linear)
                            .tint(Color(nsColor: .controlAccentColor))
                            .controlSize(.small)
                    } else {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                case .ready:
                    if let text = setup.downloadStatusText {
                        Text(text)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color(nsColor: .labelColor))
                            .accessibilityIdentifier("setup.progress")
                    }
                case .idle:
                    let status = setup.downloadStatusText ?? texts.setupDownloadInBackground
                    Text(status)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .accessibilityIdentifier("setup.progress")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Step 3

    private var historyStep: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(texts.setupHistoryTitle)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("setup.title")

            Text(texts.setupHistoryIntro)
                .font(.system(size: 14))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))

            SetupHistoryIllustration(texts: texts)
                .frame(maxWidth: .infinity, maxHeight: 164)
                .padding(.top, 2)

            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    private var endedView: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 0)
            Text(texts.onboardingDemoEnded)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
            Text(texts.onboardingDemoEndedDetail)
                .font(.system(size: 14))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            HStack(spacing: 10) {
                Button(texts.onboardingRestartDemo) {
                    setup.restartDemo()
                }
                .buttonStyle(.bordered)
                Button(texts.onboardingClose) {
                    setup.finishDemo()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier(AXID.Onboarding.closeButton)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

private struct SetupKeycap: View {
    let part: String
    let language: InterfaceLanguage

    private var symbol: String {
        part.split(separator: " ").last.map(String.init) ?? part
    }

    private var caption: String? {
        guard part.hasPrefix("правый ") || part.hasPrefix("Right ") else {
            return nil
        }
        let name: String
        switch symbol {
        case "⌃": name = "Control"
        case "⌥": name = "Option"
        case "⇧": name = "Shift"
        case "⌘": name = "Command"
        default: name = ""
        }
        guard !name.isEmpty else { return nil }
        return language == .ru ? "правый \(name)" : "Right \(name)"
    }

    private var isRightModifier: Bool {
        part.hasPrefix("правый ") || part.hasPrefix("Right ")
    }

    private var captionWord: String? {
        guard isRightModifier else { return nil }
        return language == .ru ? "правый" : "Right"
    }

    var body: some View {
        HStack(spacing: 5) {
            if let captionWord {
                Text(captionWord)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(Color(nsColor: .labelColor))
            }
            Text(symbol)
                .font(.system(size: isRightModifier ? 18 : 21, weight: .medium))
                .foregroundStyle(Color(nsColor: .labelColor))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(.horizontal, 10)
        .frame(minWidth: isRightModifier ? 108 : 54, minHeight: 52)
        .background(
            Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.06), radius: 3, x: 0, y: 2)
    }
}

private struct TrianglePointer: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct SetupModelRow: View {
    let descriptor: MLXModelDescriptor
    @ObservedObject var setup: SetupModel
    let isFirst: Bool
    let isLast: Bool

    private var texts: Texts { setup.texts }
    private var selected: Bool { setup.isDescriptorSelected(descriptor) }
    private var active: Bool { setup.isDescriptorActive(descriptor) }

    private var identifier: String {
        switch descriptor.id {
        case MLXModelCatalog.appleID: return "setup.apple"
        case MLXModelCatalog.gigaAMID: return "setup.giga"
        default: return "setup.model.\(descriptor.id)"
        }
    }

    private var displayName: String {
        switch descriptor.id {
        case MLXModelCatalog.appleID: return "Apple"
        case MLXModelCatalog.gigaAMID: return "GigaAM v4 (MLX)"
        default: return descriptor.displayName
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                setup.select(descriptor)
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Circle()
                            .strokeBorder(
                                selected ? Color(nsColor: .controlAccentColor) : Color(nsColor: .tertiaryLabelColor),
                                lineWidth: 1
                            )
                            .frame(width: 16, height: 16)
                        if selected {
                            Circle()
                                .fill(Color(nsColor: .controlAccentColor))
                                .frame(width: 8, height: 8)
                        }
                    }
                    .accessibilityHidden(true)

                    Text(displayName)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(Color(nsColor: .labelColor))

                    Spacer(minLength: 8)

                    if active {
                        Text(texts.setupAppleActive)
                            .font(.system(size: 12))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    } else if let detail = setup.detailText(for: descriptor) {
                        Text(detail)
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(
                    selected ? Color(nsColor: .controlAccentColor).opacity(0.10) : Color.clear
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityLabel(displayName)
            .accessibilityIdentifier(identifier)

            if !isLast {
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(height: 1)
                    .padding(.leading, 38)
            }
        }
    }
}

/// Static illustration for step 3: the menu-bar microphone and two demo
/// history rows. It is a drawing only and never touches real history.
private struct SetupHistoryIllustration: View {
    let texts: Texts
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(nsColor: .controlAccentColor).opacity(0.14),
                            Color(nsColor: .controlBackgroundColor),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Spacer(minLength: 0)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color(nsColor: .controlAccentColor))
                        .frame(width: 30, height: 22)
                        .background(
                            Color(nsColor: .controlAccentColor).opacity(0.16),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                    Image(systemName: "wifi")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "battery.75")
                        .font(.system(size: 11, weight: .medium))
                    Text("10:24")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Color(nsColor: .windowBackgroundColor).opacity(0.65))

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Spacer(minLength: 0)
                        Image(systemName: "gearshape")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 26)

                    ForEach(Array(texts.onboardingHistorySamples.enumerated()), id: \.offset) { index, sample in
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                Text(sample)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color(nsColor: .labelColor))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                                    .frame(width: 24)
                                Image(systemName: "trash")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                                    .frame(width: 24)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            if index == 0 {
                                Rectangle()
                                    .fill(Color(nsColor: .separatorColor))
                                    .frame(height: 1)
                                    .padding(.leading, 12)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
                .background {
                    if reduceTransparency {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(.thinMaterial)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 3)
                .frame(maxWidth: 290)
                .padding(.top, 2)
                .overlay(alignment: .top) {
                    TrianglePointer()
                        .fill(.thinMaterial)
                        .frame(width: 14, height: 7)
                        .overlay {
                            TrianglePointer()
                                .stroke(Color.white.opacity(0.45), lineWidth: 1)
                        }
                        .offset(y: -6)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("setup.historyPreview")
    }
}
