//
//  HistoryPopover.swift
//  dictation helper
//
//  Status-bar history popover from the UI v2 plan. It shows the latest 10
//  dictations from the full store, keeps header/footer fixed while the list
//  scrolls, copies the full original text (including line breaks) and keeps
//  settings, app information and quit actions.
//

import AppKit
import Combine
import SwiftUI

@MainActor
protocol HistoryPopoverScheduledTask: AnyObject {
    func cancel()
}

@MainActor
protocol HistoryPopoverScheduling: AnyObject {
    func schedule(
        after seconds: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> any HistoryPopoverScheduledTask
}

@MainActor
final class TaskHistoryPopoverScheduler: HistoryPopoverScheduling {
    private final class Handle: HistoryPopoverScheduledTask {
        var task: Task<Void, Never>?
        func cancel() {
            task?.cancel()
            task = nil
        }
        deinit { task?.cancel() }
    }

    func schedule(
        after seconds: TimeInterval,
        action: @escaping @MainActor () -> Void
    ) -> any HistoryPopoverScheduledTask {
        let handle = Handle()
        handle.task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(max(seconds, 0)))
            guard !Task.isCancelled else { return }
            action()
        }
        return handle
    }
}

struct HistoryPopoverActions {
    var copy: (DictationEntry) -> Bool
    var openSettings: () -> Void
    var openAbout: () -> Void
    var quit: () -> Void
    var openSpeech: () -> Void
}

enum HistoryMenuShortcuts {
    static let quit = KeyboardShortcut("q", modifiers: .command)
}

enum HistoryMenuMetrics {
    static let width: CGFloat = 360
    static let horizontalPadding: CGFloat = 14
    static let headerHeight: CGFloat = 46
    static let rowHeight: CGFloat = 34
    static let emptyHeight: CGFloat = 68
    static let footerRowHeight: CGFloat = 34
    static let bottomPadding: CGFloat = 8
    static let maxVisibleRows = 10
    static let maxHeightFraction: CGFloat = 0.8

    /// 46 + 10 × 34 + 2 × 34 + 8 = 462 pt with a full ten-row history.
    static func naturalHeight(entryCount: Int) -> CGFloat {
        let list = entryCount == 0
            ? emptyHeight
            : CGFloat(min(entryCount, maxVisibleRows)) * rowHeight
        let footer = footerRowHeight * 2 + bottomPadding
        return headerHeight + list + footer
    }

    static func contentHeight(entryCount: Int, availableHeight: CGFloat) -> CGFloat {
        let natural = naturalHeight(entryCount: entryCount)
        let maximum = max(160, floor(availableHeight * maxHeightFraction))
        return min(natural, maximum)
    }

    static func listHeight(entryCount: Int, availableHeight: CGFloat) -> CGFloat {
        let content = contentHeight(entryCount: entryCount, availableHeight: availableHeight)
        let footer = footerRowHeight * 2 + bottomPadding
        return max(0, content - headerHeight - footer)
    }
}

@MainActor
final class HistoryPopoverModel: ObservableObject {
    let model: DictationModel
    let actions: HistoryPopoverActions
    private let scheduler: any HistoryPopoverScheduling

    @Published private(set) var copiedID: UUID?
    @Published private(set) var feedback: String?

    private var copyTask: (any HistoryPopoverScheduledTask)?

    init(
        model: DictationModel,
        actions: HistoryPopoverActions? = nil,
        scheduler: (any HistoryPopoverScheduling)? = nil
    ) {
        self.model = model
        self.scheduler = scheduler ?? TaskHistoryPopoverScheduler()
        self.actions = actions ?? HistoryPopoverActions(
            copy: { model.copyHistoryEntry($0) },
            openSettings: { model.showSettings() },
            openAbout: { model.showAbout() },
            quit: { model.quit() },
            openSpeech: { model.showSpeechStats() }
        )
    }

    var texts: Texts { model.settings.texts }

    /// Newest first with a stable tie-break on the stored order; the menu
    /// shows at most ten rows while the store keeps the rest.
    var visibleEntries: [DictationEntry] {
        let sorted = model.history.entries.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.createdAt != rhs.element.createdAt {
                    return lhs.element.createdAt > rhs.element.createdAt
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
        return Array(sorted.prefix(HistoryMenuMetrics.maxVisibleRows))
    }

    func prepareForPresentation() {
        copiedID = nil
        feedback = nil
        copyTask?.cancel()
        copyTask = nil
    }

    func copy(_ entry: DictationEntry) {
        guard actions.copy(entry) else {
            feedback = texts.copyFailedFeedback
            return
        }
        feedback = nil
        copiedID = entry.id
        copyTask?.cancel()
        copyTask = scheduler.schedule(after: 0.9) { [weak self] in
            guard let self, self.copiedID == entry.id else { return }
            self.copiedID = nil
        }
    }

    func delete(_ entry: DictationEntry) {
        model.history.remove(entry)
        if copiedID == entry.id {
            copyTask?.cancel()
            copyTask = nil
            copiedID = nil
        }
    }

    func tooltip(for entry: DictationEntry) -> String { entry.text }

    func openSettings() { actions.openSettings() }
    func openAbout() { actions.openAbout() }
    func quit() { actions.quit() }
    func openSpeech() { actions.openSpeech() }
}

struct HistoryPopoverView: View {
    @ObservedObject var state: HistoryPopoverModel
    @ObservedObject private var model: DictationModel
    @ObservedObject private var history: DictationHistory
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var speechHygiene: SpeechHygieneStore
    let availableHeight: CGFloat
    let onClose: () -> Void
    let showsBackground: Bool

    @State private var hoveredID: UUID?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(
        state: HistoryPopoverModel,
        availableHeight: CGFloat,
        onClose: @escaping () -> Void = {},
        showsBackground: Bool = true
    ) {
        self.state = state
        self.availableHeight = availableHeight
        self.onClose = onClose
        self.showsBackground = showsBackground
        _model = ObservedObject(wrappedValue: state.model)
        _history = ObservedObject(wrappedValue: state.model.history)
        _settings = ObservedObject(wrappedValue: state.model.settings)
        _speechHygiene = ObservedObject(wrappedValue: state.model.speechHygiene)
    }

    private var texts: Texts { settings.texts }

    var body: some View {
        let entries = state.visibleEntries
        let height = HistoryMenuMetrics.contentHeight(
            entryCount: entries.count,
            availableHeight: availableHeight
        )
        let listHeight = HistoryMenuMetrics.listHeight(
            entryCount: entries.count,
            availableHeight: availableHeight
        )

        VStack(spacing: 0) {
            header
            if entries.isEmpty {
                emptyState
                    .frame(height: min(HistoryMenuMetrics.emptyHeight, listHeight > 0 ? listHeight : HistoryMenuMetrics.emptyHeight))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in
                            row(entry)
                        }
                    }
                }
                .frame(height: listHeight)
                .scrollIndicators(.automatic)
                .accessibilityIdentifier("history.list")
            }
            footer
        }
        .frame(width: HistoryMenuMetrics.width, height: height, alignment: .top)
        .background {
            if showsBackground {
                if reduceTransparency {
                    Color(nsColor: .windowBackgroundColor)
                } else {
                    VisualEffectMaterialView(
                        material: .popover,
                        blendingMode: .behindWindow,
                        state: .active
                    )
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: showsBackground ? 12 : 0, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history.root")
        .onExitCommand(perform: onClose)
        .onAppear {
            state.prepareForPresentation()
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(texts.historyTitle)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)

            if !speechHygiene.records.isEmpty {
                Button {
                    state.openSpeech()
                    onClose()
                } label: {
                    Image(systemName: "chart.bar")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(texts.menuSpeechOpen)
                .accessibilityLabel(texts.menuSpeechOpen)
                .accessibilityIdentifier(AXID.Menu.speechOpenButton)
            }

            Button {
                state.openSettings()
                onClose()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(texts.settingsHelp)
            .accessibilityLabel(texts.settingsHelp)
            .accessibilityIdentifier("history.settings")
        }
        .padding(.horizontal, HistoryMenuMetrics.horizontalPadding)
        .frame(height: HistoryMenuMetrics.headerHeight)
    }

    private var emptyState: some View {
        Text(texts.noDictationsTitle)
            .font(.system(size: 13))
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, HistoryMenuMetrics.horizontalPadding + 6)
            .accessibilityIdentifier("history.empty")
    }

    private func row(_ entry: DictationEntry) -> some View {
        let copied = state.copiedID == entry.id
        let isHovered = hoveredID == entry.id
        let preview = HistorySearch.plain(entry.text)
        let rowID = entry.id.uuidString

        return HStack(spacing: 4) {
            Text(preview)
                .font(.system(size: 13))
                .foregroundStyle(Color(nsColor: .labelColor))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(state.tooltip(for: entry))
                .accessibilityLabel(entry.text)

            Button {
                state.copy(entry)
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(
                        copied ? Color(nsColor: .controlAccentColor) : Color(nsColor: .secondaryLabelColor)
                    )
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(copied ? texts.menuRowCopied : texts.copyAction)
            .accessibilityLabel(texts.copyAction)
            .accessibilityIdentifier("history.copy.\(rowID)")

            Button {
                state.delete(entry)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .frame(width: 26, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(texts.deleteAction)
            .accessibilityLabel(texts.deleteAction)
            .accessibilityIdentifier("history.delete.\(rowID)")
        }
        .padding(.leading, HistoryMenuMetrics.horizontalPadding + 2)
        .padding(.trailing, HistoryMenuMetrics.horizontalPadding - 4)
        .frame(height: HistoryMenuMetrics.rowHeight)
        .overlay(alignment: .bottom) {
            hairline
        }
        .background(
            isHovered ? Color(nsColor: .labelColor).opacity(0.06) : Color.clear
        )
        .contentShape(Rectangle())
        .onHover { hovered in
            if hovered {
                hoveredID = entry.id
            } else if hoveredID == entry.id {
                hoveredID = nil
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("history.row.\(rowID)")
    }

    private var footer: some View {
        VStack(spacing: 0) {
            hairline
            footerButton(
                icon: "info.circle",
                title: texts.menuAbout,
                identifier: "history.about",
                trailing: nil,
                action: state.openAbout
            )
            footerButton(
                icon: "rectangle.portrait.and.arrow.right",
                title: texts.quitMenuAction,
                identifier: "history.quit",
                trailing: "⌘Q",
                action: state.quit
            )
            .keyboardShortcut(HistoryMenuShortcuts.quit)
            Color.clear.frame(height: HistoryMenuMetrics.bottomPadding)
        }
    }

    private func footerButton(
        icon: String,
        title: String,
        identifier: String,
        trailing: String?,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: .labelColor))
                Spacer(minLength: 6)
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, HistoryMenuMetrics.horizontalPadding)
            .frame(height: HistoryMenuMetrics.footerRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var hairline: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: max(1 / displayScale, 0.5))
    }
}
