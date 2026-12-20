//
//  ModelLibraryView.swift
//  dictation helper
//
//  Model management window, restyled in the v3 visual language: native
//  translucent window backdrop, grouped cards, system typography and system
//  colors. All model library behavior (install, select, delete, custom
//  Hugging Face repositories, download progress and errors) is unchanged.
//

import AppKit
import SwiftUI

struct ModelLibraryView: View {
    @ObservedObject var model: DictationModel
    @ObservedObject private var library: MLXModelLibrary
    @ObservedObject private var settings: AppSettings

    let onClose: () -> Void

    @State private var customRepository = ""
    @State private var customError: String?
    @State private var isInspecting = false
    @State private var inspectingTask: Task<Void, Never>?
    @State private var deleteCandidate: InstalledMLXModel?
    @FocusState private var isRepositoryFocused: Bool

    static let windowSize = CGSize(width: 600, height: 500)
    private static let horizontalPadding: CGFloat = 20
    private static let contentTopInset: CGFloat = 46
    private static let footerHeight: CGFloat = 56

    init(model: DictationModel, onClose: @escaping () -> Void) {
        self.model = model
        _library = ObservedObject(wrappedValue: model.modelLibrary)
        _settings = ObservedObject(wrappedValue: model.settings)
        self.onClose = onClose
    }

    private var texts: Texts {
        settings.texts
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(texts.modelLibraryIntro)
                        .font(.system(size: 12))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .fixedSize(horizontal: false, vertical: true)

                    installedSection
                    activeDownloadsSection
                    recommendedSection
                    customSection
                }
                .padding(.horizontal, Self.horizontalPadding)
                .padding(.top, Self.contentTopInset)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.automatic)

            footer
        }
        .frame(width: Self.windowSize.width, height: Self.windowSize.height, alignment: .top)
        .onExitCommand(perform: onClose)
        .onDisappear {
            inspectingTask?.cancel()
        }
        .alert(
            texts.deleteModelAction,
            isPresented: Binding(
                get: { deleteCandidate != nil },
                set: { if !$0 { deleteCandidate = nil } }
            ),
            presenting: deleteCandidate
        ) { installed in
            Button(texts.deleteModelAction, role: .destructive) {
                delete(installed)
            }
            Button(texts.cancelAction, role: .cancel) {
                deleteCandidate = nil
            }
        } message: { installed in
            if installed.descriptor.id == MLXModelCatalog.gigaAMID,
               library.hasBothGigaAMCopies {
                Text(texts.deleteLocalGigaAMMessage)
            } else {
                Text(installed.descriptor.displayName)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AXID.ModelLibrary.root)
    }

    // MARK: Installed

    private var installedSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(texts.installedModelsTitle)

            if let error = library.lastOperationError {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(texts.errorText(error))
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .systemRed))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("models.operationError")
                    Spacer(minLength: 4)
                    Button {
                        library.clearLastOperationError()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .accessibilityLabel(texts.closeAction)
                }
            }

            VStack(spacing: 0) {
                modelRow(
                    descriptor: .apple,
                    installedBytes: nil,
                    installed: nil
                )

                if !library.installed.isEmpty {
                    rowSeparator
                }

                ForEach(Array(library.installed.enumerated()), id: \.element.id) { index, installed in
                    modelRow(
                        descriptor: installed.descriptor,
                        installedBytes: installed.installedBytes,
                        installed: installed
                    )
                    if index < library.installed.count - 1 {
                        rowSeparator
                    }
                }
            }
            .cardSurface(cornerRadius: 12)
        }
    }

    private func modelRow(
        descriptor: MLXModelDescriptor,
        installedBytes: Int64?,
        installed: InstalledMLXModel?
    ) -> some View {
        let isSelected = model.selectedDescriptor.id == descriptor.id
        let name = descriptor.isApple ? texts.appleModelName : descriptor.displayName
        let detail = descriptor.isApple
            ? texts.onboardingAppleModelDetail
            : detailText(for: descriptor, bytes: installedBytes)

        return HStack(spacing: 12) {
            modelIcon(for: descriptor)

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .lineLimit(1)

                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(descriptor.license.isEmpty
                ? detail
                : "\(texts.modelLicenseLabel): \(descriptor.license)")

            if isSelected {
                Label(texts.inUseLabel, systemImage: "checkmark")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(nsColor: .controlAccentColor))
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(
                        Color(nsColor: .controlAccentColor).opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .fixedSize()
                    .accessibilityLabel(texts.inUseLabel)
            } else {
                SettingsActionButton(
                    title: texts.useModelAction,
                    kind: .secondary,
                    width: 96,
                    height: 24,
                    fontSize: 12
                ) {
                    select(descriptor)
                }
                .disabled(!model.canChangeRecognitionEngine)
                .accessibilityIdentifier("models.use.\(descriptor.id)")
            }

            if let installed {
                if descriptor.id == MLXModelCatalog.gigaAMID,
                   library.gigaAMOrigin == .external {
                    SettingsActionButton(
                        title: texts.disconnectModelAction,
                        kind: .secondary,
                        width: 96,
                        height: 24,
                        fontSize: 12
                    ) {
                        Task { @MainActor in
                            guard model.canChangeRecognitionEngine, library.gigaAMOrigin == .external else { return }
                            library.disconnectGigaAMExternal()
                            await model.prepareForModelRemoval(descriptor.id)
                        }
                    }
                    .disabled(!model.canChangeRecognitionEngine || library.busyModelIDs.contains(descriptor.id))
                    .accessibilityIdentifier("models.disconnect.\(descriptor.id)")
                } else {
                    Button {
                        deleteCandidate = installed
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(texts.deleteModelAction) · \(descriptor.displayName)")
                    .disabled(
                        library.busyModelIDs.contains(descriptor.id)
                            || (!model.canChangeRecognitionEngine && isSelected)
                    )
                    .accessibilityLabel("\(texts.deleteModelAction) · \(descriptor.displayName)")
                    .accessibilityIdentifier("models.delete.\(descriptor.id)")
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 58)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("models.row.\(descriptor.id)")
    }

    // MARK: Downloads, recommended and custom downloads

    @ViewBuilder
    private var recommendedSection: some View {
        let recommended = library.recommended
        if !recommended.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader(texts.recommendedModelsTitle)
                VStack(spacing: 0) {
                    ForEach(Array(recommended.enumerated()), id: \.element.id) { index, descriptor in
                        downloadRow(descriptor)
                        if index < recommended.count - 1 {
                            rowSeparator
                        }
                    }
                }
                .cardSurface(cornerRadius: 12)
            }
        }
    }

    @ViewBuilder
    private var activeDownloadsSection: some View {
        let pending = library.activeCustomDownloads
        if !pending.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                sectionHeader(texts.downloadsSectionTitle)
                VStack(spacing: 0) {
                    ForEach(Array(pending.enumerated()), id: \.element.id) { index, descriptor in
                        downloadRow(descriptor)
                        if index < pending.count - 1 {
                            rowSeparator
                        }
                    }
                }
                .cardSurface(cornerRadius: 12)
            }
        }
    }

    private func downloadRow(_ descriptor: MLXModelDescriptor) -> some View {
        let state = library.downloads[descriptor.id]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                modelIcon(for: descriptor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(descriptor.displayName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .lineLimit(1)
                    Text(detailText(for: descriptor, bytes: nil))
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                downloadAction(for: descriptor, state: state)
            }

            if let state {
                downloadStatus(descriptor: descriptor, state: state)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("models.row.\(descriptor.id)")
    }

    @ViewBuilder
    private func downloadAction(
        for descriptor: MLXModelDescriptor,
        state: MLXModelLibrary.DownloadState?
    ) -> some View {
        switch state {
        case .some(.downloading):
            SettingsActionButton(
                title: texts.cancelAction,
                kind: .secondary,
                width: 82,
                height: 24,
                fontSize: 12
            ) {
                library.cancelDownload(descriptor)
            }
            .accessibilityIdentifier("models.cancel.\(descriptor.id)")

        case .some(.failed):
            SettingsActionButton(
                title: texts.retryAction,
                kind: .secondary,
                width: 82,
                height: 24,
                fontSize: 12
            ) {
                library.dismissFailure(descriptor)
                library.download(descriptor)
            }
            .accessibilityIdentifier("models.retry.\(descriptor.id)")

        case .none:
            if descriptor.id == MLXModelCatalog.gigaAMID,
               library.canReconnectGigaAM {
                SettingsActionButton(
                    title: texts.reconnectModelAction,
                    kind: .secondary,
                    width: 96,
                    height: 24,
                    fontSize: 12
                ) {
                    library.reconnectGigaAMExternal()
                }
                .accessibilityIdentifier("models.reconnect.\(descriptor.id)")
            } else {
                SettingsActionButton(
                    title: texts.downloadAction,
                    kind: .secondary,
                    width: 96,
                    height: 24,
                    fontSize: 12
                ) {
                    library.download(descriptor)
                }
                .disabled(library.busyModelIDs.contains(descriptor.id))
                .accessibilityIdentifier("models.download.\(descriptor.id)")
            }
        }
    }

    @ViewBuilder
    private func downloadStatus(
        descriptor: MLXModelDescriptor,
        state: MLXModelLibrary.DownloadState
    ) -> some View {
        switch state {
        case .downloading(let progress):
            HStack(spacing: 8) {
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .tint(Color(nsColor: .controlAccentColor))
                    .accessibilityLabel(texts.downloadingModelLabel)

                Text(progress.fraction, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .frame(width: 42, alignment: .trailing)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 42)

        case .failed(let error):
            VStack(alignment: .leading, spacing: 2) {
                Text(texts.downloadFailedTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(nsColor: .systemRed))

                let message = texts.errorText(error)
                if !message.isEmpty {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(.leading, 42)
        }
    }

    // MARK: Custom Hugging Face repository

    private var customSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(texts.customModelTitle)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    TextField(texts.customModelPlaceholder, text: $customRepository)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(
                            Color(nsColor: .controlBackgroundColor).opacity(0.72),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    isRepositoryFocused
                                        ? Color(nsColor: .controlAccentColor)
                                        : Color(nsColor: .separatorColor),
                                    lineWidth: isRepositoryFocused ? 1.5 : 1
                                )
                                .allowsHitTesting(false)
                        }
                        .focused($isRepositoryFocused)
                        .disabled(isInspecting)
                        .onSubmit(addCustomModel)
                        .accessibilityLabel(texts.customModelFieldLabel)
                        .accessibilityIdentifier(AXID.ModelLibrary.repositoryField)

                    SettingsActionButton(
                        title: texts.addCustomModelAction,
                        kind: .primary,
                        width: 96,
                        height: 30,
                        fontSize: 13
                    ) {
                        addCustomModel()
                    }
                    .disabled(isInspecting || customRepository.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier(AXID.ModelLibrary.addButton)
                }

                customStatus
            }
            .padding(14)
            .cardSurface(cornerRadius: 12)
        }
    }

    @ViewBuilder
    private var customStatus: some View {
        if isInspecting {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(texts.inspectingModel)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            }
            .accessibilityIdentifier("models.inspecting")
        } else if let customError {
            Text(customError)
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .systemRed))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("models.error")
        } else {
            Text(texts.customModelHint)
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Shared chrome

    private var footer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(height: 1)

            HStack(spacing: 8) {
                Text(texts.modelLibraryFooterHint)
                    .font(.system(size: 11))
                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 12)

                SettingsActionButton(
                    title: texts.closeAction,
                    kind: .primary,
                    width: 112,
                    height: 30,
                    fontSize: 13
                ) {
                    onClose()
                }
                .accessibilityIdentifier(AXID.ModelLibrary.closeButton)
            }
            .padding(.horizontal, Self.horizontalPadding)
            .frame(height: Self.footerHeight - 1)
        }
        .frame(height: Self.footerHeight)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .frame(height: 18, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var rowSeparator: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .padding(.leading, 56)
            .allowsHitTesting(false)
    }

    private func modelIcon(for descriptor: MLXModelDescriptor) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlAccentColor).opacity(descriptor.isApple ? 0.10 : 0.14))
            Image(systemName: descriptor.isApple ? "waveform" : "bolt.fill")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color(nsColor: .controlAccentColor))
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }

    private func detailText(for descriptor: MLXModelDescriptor, bytes: Int64?) -> String {
        var parts: [String] = []
        let resolvedBytes = (bytes ?? 0) > 0 ? (bytes ?? 0) : (descriptor.approximateBytes ?? 0)
        if resolvedBytes > 0 {
            parts.append(texts.modelSize(resolvedBytes))
        }
        parts.append(descriptor.mode.isStreaming ? texts.streamingModeLabel : texts.segmentedModeLabel)
        if !descriptor.supportedLanguages.isEmpty {
            parts.append(texts.modelLanguages(descriptor.supportedLanguages))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func select(_ descriptor: MLXModelDescriptor) {
        guard model.canChangeRecognitionEngine else { return }
        settings.selectedModelID = descriptor.id
    }

    private func delete(_ installed: InstalledMLXModel) {
        if settings.selectedModelID == installed.descriptor.id {
            guard model.canChangeRecognitionEngine else {
                deleteCandidate = nil
                return
            }
            settings.selectedModelID = MLXModelCatalog.appleID
        }
        deleteCandidate = nil
        let descriptor = installed.descriptor
        Task { @MainActor in
            await model.prepareForModelRemoval(descriptor.id)
            await library.delete(descriptor)
        }
    }

    private func addCustomModel() {
        guard !isInspecting else { return }

        guard let repositoryID = MLXModelCatalog.parseRepository(customRepository) else {
            customError = texts.customModelHint
            return
        }

        if let curated = MLXModelCatalog.curated(repositoryID: repositoryID) {
            customRepository = ""
            customError = nil
            if library.isInstalled(curated) {
                select(curated)
            } else {
                library.download(curated)
            }
            return
        }

        customError = nil
        isInspecting = true
        inspectingTask?.cancel()
        inspectingTask = Task { @MainActor in
            do {
                let inspection = try await MLXModelStore.inspect(repositoryID: repositoryID)
                guard !Task.isCancelled else { return }
                isInspecting = false
                customRepository = ""
                library.download(inspection.descriptor)
            } catch {
                guard !Task.isCancelled else { return }
                isInspecting = false
                if let storeError = error as? MLXModelStoreError,
                   case .transformersLayout = storeError {
                    customError = texts.transformersLayoutError
                } else {
                    customError = texts.errorText(error)
                }
            }
        }
    }
}
