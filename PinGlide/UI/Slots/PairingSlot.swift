import SwiftUI

enum PairingSlotMode: Equatable, Sendable {
  case enrollment
  case addSender
  case recoverReceiver
}

struct PairingSlot: View {
  let localization: LocalizationController
  let reduceMotion: ReduceMotionObserver
  let fallbackMode: PairingSlotMode
  let flow: MainFlowModel?

  @FocusState private var nameFieldFocused: Bool
  @State private var focusRequest = 0

  private var mode: PairingSlotMode {
    flow?.mode ?? fallbackMode
  }

  private var progress: PairingProgress {
    flow?.progress ?? .preparing
  }

  private var isWaiting: Bool {
    if case .waiting = progress { return true }
    return false
  }

  private var showsQRQuietZone: Bool {
    isWaiting && flow?.qr?.matrix != nil
  }

  private var isProblem: Bool {
    if case .finished = progress { return true }
    return false
  }

  var body: some View {
    VStack(spacing: 14) {
      header
      stageFrame
        .padding(.top, 8)
      statusLine
      if let hintKey = flow?.waitingHintKey {
        Text(localization.localized(hintKey))
          .font(.system(size: 12.5))
          .foregroundStyle(PinGlideColor.textSecondary)
          .multilineTextAlignment(.center)
          .lineSpacing(2)
          .frame(width: 290)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let actionKey = flow?.problemActionKey {
        PinGlideButton(
          title: localization.localized(actionKey),
          kind: flow?.showsPrimaryProblemAction == true ? .primary : .secondary
        ) {
          flow?.performProblemAction()
        }
        .accessibilityIdentifier("pairing.problem_action")
      }
      if case .completed = progress, mode != .recoverReceiver, let flow {
        nameForm(flow)
      }
    }
    .padding(.horizontal, 20)
    .padding(.top, 18)
    .padding(.bottom, 18)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
  }

  private var header: some View {
    HStack(spacing: 8) {
      if mode.showsBackButton {
        Button {
          flow?.navigateBack()
        } label: {
          Image(systemName: "chevron.left")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(PinGlideColor.textSecondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(localization.localized("pairing.back"))
        .accessibilityIdentifier("pairing.back")
      }
      Text(localization.localized(mode.titleKey))
        .font(.system(size: 18, weight: .bold))
        .foregroundStyle(PinGlideColor.textPrimary)
      Spacer(minLength: 0)
      if flow?.showsHeaderEscapeHatch == true {
        PinGlideButton(
          title: localization.localized("pairing.register_new_receiver"),
          kind: .smallSecondary
        ) {
          flow?.registerNewReceiver()
        }
        .accessibilityIdentifier("pairing.register_new_receiver")
      }
    }
    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
  }

  private var stageFrame: some View {
    ZStack {
      RoundedRectangle(cornerRadius: PinGlideRadius.displayFrame, style: .continuous)
        .fill(showsQRQuietZone ? Color.white : PinGlideColor.stageFrameBackground)
      frameContent
    }
    .frame(width: 176, height: 176)
    .overlay(
      RoundedRectangle(cornerRadius: PinGlideRadius.displayFrame, style: .continuous)
        .stroke(PinGlideColor.cardBorder, lineWidth: 1)
    )
    .shadow(color: Color.black.opacity(0.08), radius: 10, x: 0, y: 6)
    .accessibilityIdentifier("pairing.stage_frame")
  }

  @ViewBuilder
  private var frameContent: some View {
    switch progress {
    case .waiting:
      if let matrix = flow?.qr?.matrix {
        QrMatrixView(
          matrix: matrix,
          accessibilityLabel: localization.localized("pairing.qr_label")
        )
      } else {
        QRLoadingSkeletonView(reduceMotion: reduceMotion.reduceMotion)
      }
    case .preparing, .confirming, .credentialReady, .checking, .connecting:
      QRLoadingSkeletonView(reduceMotion: reduceMotion.reduceMotion)
    case .completed, .recoveryConnected:
      StageCheckmarkView()
    case .finished:
      StageProblemMarkView()
    }
  }

  @ViewBuilder
  private var statusLine: some View {
    let font = Font.system(size: 14, weight: .semibold).monospacedDigit()
    if isWaiting, let flow {
      TimelineView(.periodic(from: .now, by: 1)) { timeline in
        Text(flow.statusText(at: timeline.date) ?? "")
          .font(font)
          .foregroundStyle(PinGlideColor.brandText)
          .multilineTextAlignment(.center)
      }
    } else {
      Text(flow?.statusText(at: Date()) ?? localization.localized("pairing.stage.preparing_qr"))
        .font(font)
        .foregroundStyle(isProblem ? PinGlideColor.dangerText : PinGlideColor.brandText)
        .multilineTextAlignment(.center)
    }
  }

  private func nameForm(_ flow: MainFlowModel) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text(localization.localized("sender.device_name"))
        .font(PinGlideTypography.caption.weight(.medium))
        .foregroundStyle(PinGlideColor.textSecondary)
      TextField(
        "",
        text: Binding(
          get: { flow.nameDraft },
          set: { flow.setNameDraft($0) }
        ),
        prompt: Text(localization.localized("sender.enter_name"))
          .foregroundStyle(PinGlideColor.textTertiary)
      )
      .pinGlideInput(isInvalid: flow.nameError != nil, isFocused: nameFieldFocused)
      .focused($nameFieldFocused)
      .onSubmit {
        flow.submitSenderName()
        requestNameFocus()
      }
      .accessibilityIdentifier("sender.name_field")
      if let error = flow.nameError {
        Text(localization.localized(error.localizationKey))
          .font(PinGlideTypography.caption)
          .foregroundStyle(PinGlideColor.dangerText)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("sender.name_error")
      }
      HStack {
        Spacer(minLength: 0)
        PinGlideButton(title: localization.localized("sender.done"), kind: .primary) {
          flow.submitSenderName()
          requestNameFocus()
        }
        .accessibilityIdentifier("sender.done")
      }
      .padding(.top, 6)
    }
    .frame(maxWidth: 300, alignment: .leading)
    .padding(.top, 4)
    .background(WindowCaretToEndBridge(request: focusRequest))
    .onAppear {
      requestNameFocus()
    }
    .onChange(of: flow.nameError) { _, error in
      if error != nil { requestNameFocus() }
    }
    .onChange(of: progress) { _, newProgress in
      if case .completed = newProgress { requestNameFocus() }
    }
  }

  private func requestNameFocus() {
    nameFieldFocused = true
    focusRequest += 1
  }
}
