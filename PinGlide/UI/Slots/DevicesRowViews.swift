import SwiftUI

struct SenderDeviceRowView: View {
  let device: SenderDevice
  let editor: DeviceEditorState?
  let revealToken: Int?
  let localization: LocalizationController
  let reduceMotion: Bool
  let animation: Animation?
  let onToggle: () -> Void
  let onDraftChange: (String) -> Void
  let onSave: () -> Void
  let onCancel: () -> Void
  let onDelete: () -> Void

  @State private var isHovered = false

  private var isExpanded: Bool {
    editor != nil
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      ExpandableEditor(isExpanded: isExpanded, animation: animation) {
        if device.needsRepair {
          UnreadableSenderEditor(
            localization: localization,
            pairingId: device.pairingId,
            deleteError: editor?.deleteError ?? false,
            onDelete: onDelete
          )
        } else {
          SenderRenameEditor(
            localization: localization,
            pairingId: device.pairingId,
            draft: editor?.draft ?? device.name,
            error: editor?.renameError,
            revealToken: revealToken,
            isExpanded: isExpanded,
            onDraftChange: onDraftChange,
            onSave: onSave,
            onCancel: onCancel
          )
        }
      }
    }
    .background(
      DeviceRowRevealBridge(
        token: isExpanded ? revealToken : nil,
        reduceMotion: reduceMotion
      )
    )
  }

  private var header: some View {
    Button(action: onToggle) {
      HStack(spacing: 10) {
        SenderPhoneIcon()
        Text(device.name)
          .font(.system(size: 13.5, weight: .medium))
          .foregroundStyle(PinGlideColor.textPrimary)
          .lineLimit(1)
          .truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
        if device.needsRepair {
          Text(localization.localized("main.needs_pairing_again"))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(PinGlideColor.warningText)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(PinGlideColor.warningSoft, in: Capsule())
            .accessibilityIdentifier("devices.repair_badge.\(device.pairingId)")
        }
        Image(systemName: "chevron.down")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(PinGlideColor.textTertiary)
          .frame(width: 14, height: 14)
          .rotationEffect(.degrees(isExpanded ? 180 : 0))
          .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: isExpanded)
      }
      .padding(.horizontal, 14)
      .frame(height: 46)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(isHovered ? PinGlideColor.brandSoft : Color.clear)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .accessibilityIdentifier("devices.row_header.\(device.pairingId)")
  }
}

private struct ExpandableEditor<Content: View>: View {
  let isExpanded: Bool
  let animation: Animation?
  @ViewBuilder let content: Content

  @State private var contentHeight: CGFloat = 0

  var body: some View {
    content
      .padding(.horizontal, 14)
      .padding(.top, 12)
      .padding(.bottom, 14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(PinGlideColor.editorFill)
      .overlay(alignment: .top) {
        Rectangle()
          .fill(PinGlideColor.separator)
          .frame(height: 1)
      }
      .fixedSize(horizontal: false, vertical: true)
      .background(
        GeometryReader { proxy in
          Color.clear
            .onAppear { contentHeight = proxy.size.height }
            .onChange(of: proxy.size.height) { _, height in
              contentHeight = height
            }
        }
      )
      .frame(height: isExpanded ? contentHeight : 0, alignment: .top)
      .clipped()
      .opacity(isExpanded ? 1 : 0)
      .allowsHitTesting(isExpanded)
      .disabled(!isExpanded)
      .accessibilityHidden(!isExpanded)
      .animation(animation, value: isExpanded)
      .animation(animation, value: contentHeight)
  }
}

private struct SenderRenameEditor: View {
  let localization: LocalizationController
  let pairingId: String
  let draft: String
  let error: SenderNameError?
  let revealToken: Int?
  let isExpanded: Bool
  let onDraftChange: (String) -> Void
  let onSave: () -> Void
  let onCancel: () -> Void

  @FocusState private var isFieldFocused: Bool
  @State private var focusRequest = 0
  @State private var focusToken = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(localization.localized("sender.device_name"))
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(PinGlideColor.textSecondary)
      TextField(
        "",
        text: Binding(
          get: { draft },
          set: { newValue in
            onDraftChange(newValue)
          }
        ),
        prompt: Text(localization.localized("sender.enter_name"))
          .foregroundStyle(PinGlideColor.textTertiary)
      )
      .pinGlideInput(isInvalid: error != nil, isFocused: isFieldFocused)
      .focused($isFieldFocused)
      .onSubmit {
        onSave()
      }
      .accessibilityIdentifier("devices.name_field.\(pairingId)")
      if let error {
        Text(localization.localized(error.localizationKey))
          .font(.system(size: 11.5))
          .foregroundStyle(PinGlideColor.dangerText)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("devices.name_error.\(pairingId)")
      }
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        PinGlideButton(title: localization.localized("common.cancel"), kind: .smallSecondary) {
          onCancel()
        }
        .accessibilityIdentifier("devices.cancel.\(pairingId)")
        PinGlideButton(title: localization.localized("common.save"), kind: .smallPrimary) {
          onSave()
        }
        .accessibilityIdentifier("devices.save.\(pairingId)")
      }
    }
    .background(WindowCaretToEndBridge(request: focusRequest, isActive: isExpanded))
    .onAppear {
      if isExpanded { requestFocus() }
    }
    .onChange(of: isExpanded) { _, expanded in
      if expanded {
        requestFocus()
      } else {
        resetFocus()
      }
    }
    .onChange(of: revealToken) { _, _ in
      if isExpanded, error != nil { requestFocus() }
    }
    .onChange(of: error) { _, newError in
      if isExpanded, newError != nil { requestFocus() }
    }
  }

  private func requestFocus() {
    guard isExpanded else { return }
    focusToken += 1
    let token = focusToken
    DispatchQueue.main.async {
      guard focusToken == token else { return }
      isFieldFocused = true
      focusRequest += 1
    }
  }

  private func resetFocus() {
    focusToken += 1
    isFieldFocused = false
  }
}

private struct UnreadableSenderEditor: View {
  let localization: LocalizationController
  let pairingId: String
  let deleteError: Bool
  let onDelete: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if deleteError {
        Text(localization.localized("sender.error.delete"))
          .font(.system(size: 11.5))
          .foregroundStyle(PinGlideColor.dangerText)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("devices.delete_error.\(pairingId)")
      }
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        PinGlideButton(title: localization.localized("common.delete"), kind: .smallDanger) {
          onDelete()
        }
        .accessibilityIdentifier("devices.delete.\(pairingId)")
      }
    }
  }
}
