import SwiftUI

struct SettingsShortcutCard: View {
  let recorder: ShortcutRecorderModel
  var onBeforeRecording: @MainActor () -> Void = {}

  @Environment(LocalizationController.self) private var localization
  @Environment(ReduceMotionObserver.self) private var reduceMotion

  private var animation: Animation? {
    reduceMotion.reduceMotion ? nil : .easeOut(duration: 0.26)
  }

  var body: some View {
    SettingsSectionCard {
      SettingsRow(showsDivider: false) {
        SettingsRowMain {
          VStack(alignment: .leading, spacing: 2) {
            Text(localization.localized("settings.shortcut.label"))
            if recorder.isRecording {
              Text(localization.localized("shortcut.prompt.escape_cancel"))
                .font(.system(size: 11.5))
                .foregroundStyle(PinGlideColor.textSecondary)
                .transition(.opacity)
            }
          }
        } control: {
          HStack(spacing: 7) {
            shortcutPill
            clearButton
          }
        }
        if let chord = recorder.pendingCommonChord {
          commonConfirmationBar(chord)
            .transition(.opacity)
        }
        if let feedback = recorder.feedback {
          feedbackView(feedback)
            .transition(.opacity)
        }
      }
    }
    .animation(animation, value: recorder.isRecording)
    .animation(animation, value: recorder.pendingCommonChord)
    .animation(animation, value: recorder.feedback)
  }

  private var shortcutPill: some View {
    Button {
      if !recorder.isRecording {
        onBeforeRecording()
      }
      recorder.toggleRecording()
    } label: {
      Text(pillText)
        .font(.system(size: pillFontSize, weight: pillWeight))
        .tracking(pillTracking)
        .foregroundStyle(pillTextColor)
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(minWidth: 96, minHeight: 28)
        .background(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(pillBackground)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 7, style: .continuous)
            .stroke(pillBorder, lineWidth: 1)
        )
        .overlay(
          RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(
              recorder.isRecording ? PinGlideColor.brandSoft : Color.clear, lineWidth: 3
            )
            .padding(-3)
        )
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("settings.shortcut.pill")
  }

  private var clearButton: some View {
    PinGlideButton(
      title: localization.localized("settings.shortcut.clear"),
      kind: .smallSecondary
    ) {
      recorder.clear()
    }
    .disabled(recorder.savedShortcut == nil)
  }

  private func commonConfirmationBar(_ chord: ShortcutChord) -> some View {
    HStack(alignment: .center, spacing: 8) {
      Text("\(chord.canonicalLabel): \(localization.localized("shortcut.warning.common"))")
        .font(.system(size: 11.5))
        .foregroundStyle(PinGlideColor.warningText)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      HStack(spacing: 6) {
        PinGlideButton(
          title: localization.localized("common.cancel"), kind: .smallSecondary
        ) {
          recorder.cancelCommon()
        }
        PinGlideButton(
          title: localization.localized("shortcut.action.use_anyway"), kind: .smallPrimary
        ) {
          recorder.confirmCommon()
        }
      }
      .fixedSize()
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 7)
    .background(
      RoundedRectangle(cornerRadius: 8, style: .continuous)
        .fill(PinGlideColor.warningSoft)
    )
  }

  @ViewBuilder
  private func feedbackView(_ feedback: ShortcutRecorderModel.Feedback) -> some View {
    let message = localization.localized(feedback.key)
    if feedback.isError {
      SettingsInlineError(message: message)
    } else {
      Text(message)
        .font(.system(size: 11.5))
        .foregroundStyle(PinGlideColor.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var pillText: String {
    if recorder.isRecording {
      if recorder.heldModifiers.isEmpty {
        return localization.localized("shortcut.prompt.press")
      }
      return ShortcutFormatter.modifierSymbols(recorder.heldModifiers) + "…"
    }
    if let shortcut = recorder.savedShortcut {
      return shortcut.canonicalLabel
    }
    return localization.localized("settings.shortcut.unassigned")
  }

  private var pillFontSize: CGFloat {
    recorder.isRecording || recorder.savedShortcut != nil ? 13 : 12
  }

  private var pillWeight: Font.Weight {
    recorder.isRecording || recorder.savedShortcut != nil ? .semibold : .regular
  }

  private var pillTracking: CGFloat {
    recorder.isRecording || recorder.savedShortcut != nil ? 0.4 : 0
  }

  private var pillTextColor: Color {
    if recorder.isRecording {
      return PinGlideColor.brandText
    }
    return recorder.savedShortcut == nil ? PinGlideColor.textTertiary : PinGlideColor.textPrimary
  }

  private var pillBackground: Color {
    recorder.isRecording ? PinGlideColor.brandSoft : PinGlideColor.inputBackground
  }

  private var pillBorder: Color {
    recorder.isRecording ? PinGlideColor.brand : PinGlideColor.inputBorder
  }
}
