import AppKit
import SwiftUI

struct KeyboardMappingEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.localization) private var l10n

    let onConfirm: ([KeyboardKeyBinding]) -> Void

    @State private var draft: [KeyboardKeyBinding]
    @State private var recordingIndex: Int?
    @State private var capture = KeyCaptureMonitor()

    init(
        initialBindings: [KeyboardKeyBinding],
        onConfirm: @escaping ([KeyboardKeyBinding]) -> Void
    ) {
        _draft = State(initialValue: initialBindings)
        self.onConfirm = onConfirm
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 14)

            ScrollView {
                SettingsCard {
                    VStack(spacing: 0) {
                        ForEach(Array(draft.enumerated()), id: \.offset) { index, binding in
                            mappingRow(index: index, binding: binding)
                            if index < draft.count - 1 {
                                SettingsDivider()
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }

            footer
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 20)
        }
        .frame(width: 640, height: 620)
        .background(Color.appBackground)
        .onDisappear {
            endCapture()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.t("键盘映射"))
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)

                Text(l10n.t("点击右侧按键，再按下新的键盘按键即可修改。若新按键已被其他项占用，两项会自动交换。"))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            Button {
                endCapture()
                draft = .kipDeckDefaults
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.counterclockwise")
                    Text(l10n.t("恢复初始"))
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .disabled(draft == .kipDeckDefaults)
            .help(l10n.t("恢复为 Starfold 风格的默认键盘映射"))
        }
    }

    private func mappingRow(index: Int, binding: KeyboardKeyBinding) -> some View {
        let isRecording = recordingIndex == index

        return HStack(spacing: 12) {
            Text(binding.action.title(l10n))
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextPrimary)

            Spacer(minLength: 12)

            Button {
                beginCapture(at: index)
            } label: {
                Text(isRecording ? l10n.t("按下按键…") : binding.keyName(l10n))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isRecording ? Color.appModifiedDot : Color.appTextPrimary)
                    .lineLimit(1)
                    .frame(minWidth: 96)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isRecording ? Color.appFillStrong : Color.appFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isRecording ? Color.appModifiedDot : Color.appStroke,
                                lineWidth: isRecording ? 1.5 : 1
                            )
                    )
            }
            .buttonStyle(.plain)
            .help(l10n.t("点击后按下新的键盘按键"))
        }
        .frame(minHeight: 42)
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let recordingIndex, draft.indices.contains(recordingIndex) {
                Text(l10n.f("正在修改「%@」，请按下新的键盘按键…", draft[recordingIndex].action.title(l10n)))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.appModifiedDot)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Button(l10n.t("取消")) {
                endCapture()
                dismiss()
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .keyboardShortcut(.cancelAction)

            Button(l10n.t("确认")) {
                endCapture()
                onConfirm(draft)
                dismiss()
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.appGreenDeep)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func beginCapture(at index: Int) {
        if recordingIndex == index {
            endCapture()
            return
        }
        recordingIndex = index
        capture.start { keyCode in
            assignKey(keyCode, at: index)
        }
    }

    private func assignKey(_ keyCode: UInt16, at index: Int) {
        guard draft.indices.contains(index) else {
            endCapture()
            return
        }

        if let conflict = draft.firstIndex(where: { $0.keyCode == keyCode }), conflict != index {
            let previous = draft[index].keyCode
            draft[conflict].keyCode = previous
        }
        draft[index].keyCode = keyCode
        endCapture()
    }

    private func endCapture() {
        capture.stop()
        recordingIndex = nil
    }
}


/// Read-only keyboard mapping overview shown from the in-stream controller popover.
struct KeyboardMappingViewer: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.localization) private var l10n

    let bindings: [KeyboardKeyBinding]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(l10n.t("键盘映射"))
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.appTextPrimary)
                .padding(.horizontal, 24)
                .padding(.top, 22)
                .padding(.bottom, 14)

            ScrollView {
                SettingsCard {
                    VStack(spacing: 0) {
                        ForEach(Array(bindings.enumerated()), id: \.offset) { index, binding in
                            HStack(spacing: 12) {
                                Text(binding.action.title(l10n))
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.appTextPrimary)

                                Spacer(minLength: 12)

                                Text(binding.keyName(l10n))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.appTextPrimary)
                                    .lineLimit(1)
                                    .frame(minWidth: 96)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(Color.appFill)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color.appStroke, lineWidth: 1)
                                    )
                            }
                            .frame(minHeight: 42)

                            if index < bindings.count - 1 {
                                SettingsDivider()
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }

            HStack {
                Spacer()
                Button(l10n.t("关闭")) {
                    dismiss()
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .frame(width: 560, height: 620)
        .background(Color.appBackground)
    }
}

/// Captures the next keyboard key while the mapping editor is recording.
@MainActor
final class KeyCaptureMonitor {
    private var monitor: Any?
    private var onKey: (@MainActor (UInt16) -> Void)?

    func start(onKey: @escaping @MainActor (UInt16) -> Void) {
        stop()
        self.onKey = onKey

        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            let keyCode = event.keyCode
            let type = event.type
            let modifiers = event.modifierFlags

            let consumed = MainActor.assumeIsolated {
                self?.handle(keyCode: keyCode, type: type, modifiers: modifiers) ?? false
            }
            return consumed ? nil : event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        onKey = nil
    }

    private func handle(
        keyCode: UInt16,
        type: NSEvent.EventType,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        guard let onKey else { return false }
        guard !modifiers.contains(.command) else { return false }

        switch type {
        case .keyDown:
            onKey(keyCode)
            return true
        case .flagsChanged:
            guard let flag = KeyboardKeyNames.modifierFlag(for: keyCode),
                  modifiers.contains(flag)
            else {
                return false
            }
            onKey(keyCode)
            return true
        default:
            return false
        }
    }
}