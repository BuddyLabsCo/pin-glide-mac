import SwiftUI

struct DevicesSlot: View {
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver
  let flow: MainFlowModel?

  private var senders: [SenderDevice] {
    flow?.visibleSenders ?? []
  }

  private var emptyState: DevicesEmptyState? {
    flow?.devicesEmptyState
  }

  private var editorAnimation: Animation? {
    reduceMotion.reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.24)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if flow?.backgroundPairingMode != nil {
        ResumePairingBanner(localization: localization) {
          flow?.resumeBackgroundPairing()
        }
        .padding(.bottom, 14)
      }
      DeviceHeroCard(
        localization: localization,
        titleKey: flow?.devicesPrimaryActionTitleKey ?? "main.pair_new_device",
        isEnabled: flow?.isDevicesPrimaryActionEnabled == true,
        action: { flow?.performDevicesPrimaryAction() }
      )
      .padding(.bottom, 14)
      sectionHeader
        .padding(.bottom, 6)
      deviceListScrollView
    }
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, 18)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(
      EscapeKeyMonitorBridge(
        isActive: flow?.deviceEditor != nil,
        onEscape: { flow?.collapseExpandedSender() }
      )
    )
  }

  private var sectionHeader: some View {
    HStack(spacing: 0) {
      Text(localization.localized("main.paired_devices"))
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(PinGlideColor.textSecondary)
        .accessibilityIdentifier("devices.section_title")
      Spacer(minLength: 0)
      if !senders.isEmpty {
        Text("\(senders.count)")
          .font(.system(size: 11).monospacedDigit())
          .foregroundStyle(PinGlideColor.textTertiary)
          .accessibilityIdentifier("devices.section_count")
      }
    }
  }

  private var deviceListScrollView: some View {
    ScrollView(.vertical, showsIndicators: true) {
      Group {
        if let emptyState {
          EmptyStateCard(localization: localization, state: emptyState)
        } else if !senders.isEmpty {
          senderList
        }
      }
      .frame(maxWidth: .infinity)
    }
    .padding(.trailing, 4)
    .accessibilityIdentifier("devices.list")
    .animation(editorAnimation, value: flow?.deviceEditor?.pairingId)
  }

  private var senderList: some View {
    VStack(spacing: 0) {
      ForEach(senders, id: \.pairingId) { device in
        SenderDeviceRowView(
          device: device,
          isExpanded: flow?.deviceEditor?.pairingId == device.pairingId,
          editor: flow?.deviceEditor?.pairingId == device.pairingId ? flow?.deviceEditor : nil,
          revealToken: revealToken(for: device),
          localization: localization,
          reduceMotion: reduceMotion.reduceMotion,
          animation: editorAnimation,
          onToggle: { flow?.toggleExpandedSender(device.pairingId) },
          onDraftChange: { flow?.setExpandedSenderDraft($0) },
          onSave: { flow?.saveExpandedSenderName() },
          onCancel: { flow?.collapseExpandedSender() },
          onDelete: { flow?.deleteExpandedUnreadableSender() }
        )
        if device.pairingId != senders.last?.pairingId {
          Rectangle()
            .fill(PinGlideColor.separator)
            .frame(height: 1)
        }
      }
    }
    .background(PinGlideColor.cardBackground)
    .clipShape(RoundedRectangle(cornerRadius: PinGlideRadius.groupedList, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: PinGlideRadius.groupedList, style: .continuous)
        .stroke(PinGlideColor.cardBorder, lineWidth: 1)
    )
  }

  private func revealToken(for device: SenderDevice) -> Int? {
    guard flow?.deviceEditor?.pairingId == device.pairingId,
      let request = flow?.deviceRevealRequest,
      request.pairingId == device.pairingId
    else { return nil }
    return request.token
  }
}

private struct ResumePairingBanner: View {
  let localization: LocalizationController
  let onResume: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      HStack(spacing: 6) {
        Circle()
          .fill(PinGlideColor.brandText)
          .frame(width: 6, height: 6)
        Text(localization.localized("pairing.resume_banner"))
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(PinGlideColor.brandText)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
      PinGlideButton(title: localization.localized("pairing.resume_view"), kind: .smallPrimary) {
        onResume()
      }
      .accessibilityIdentifier("devices.resume_view")
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(
      PinGlideColor.brandSoft,
      in: RoundedRectangle(cornerRadius: 10, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(PinGlideColor.brandSoftBorder, lineWidth: 1)
    )
    .accessibilityIdentifier("devices.resume_banner")
  }
}

private struct DeviceHeroCard: View {
  let localization: LocalizationController
  let titleKey: String
  let isEnabled: Bool
  let action: () -> Void

  var body: some View {
    VStack(spacing: 12) {
      DevicesHeroIllustration()
      PinGlideButton(
        title: localization.localized(titleKey),
        kind: .heroPrimary,
        action: action
      )
      .disabled(!isEnabled)
      .accessibilityIdentifier("devices.primary_action")
    }
    .padding(.top, 14)
    .padding(.horizontal, 16)
    .padding(.bottom, 16)
    .frame(maxWidth: .infinity)
    .background(
      PinGlideColor.cardBackground,
      in: RoundedRectangle(cornerRadius: 14, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .stroke(PinGlideColor.cardBorder, lineWidth: 1)
    )
  }
}

private struct EmptyStateCard: View {
  let localization: LocalizationController
  let state: DevicesEmptyState

  var body: some View {
    Text(localization.localized(state.messageKey))
      .font(.system(size: 13))
      .foregroundStyle(state.isError ? PinGlideColor.dangerText : PinGlideColor.textSecondary)
      .lineSpacing(3)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 16)
      .padding(.vertical, 18)
      .background(
        PinGlideColor.cardBackground,
        in: RoundedRectangle(cornerRadius: PinGlideRadius.groupedList, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: PinGlideRadius.groupedList, style: .continuous)
          .stroke(
            state.isError ? PinGlideColor.dangerBorder : PinGlideColor.cardBorder,
            lineWidth: 1
          )
      )
      .accessibilityIdentifier("devices.empty_state")
  }
}
