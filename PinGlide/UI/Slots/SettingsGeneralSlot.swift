import SwiftUI

struct SettingsGeneralSlot: View {
  let model: GeneralSettingsModel?

  var body: some View {
    if let model {
      GeneralSettingsContent(model: model)
    } else {
      Color.clear
        .frame(width: 484, height: 280)
    }
  }
}

private struct GeneralSettingsContent: View {
  let model: GeneralSettingsModel
  @Environment(LocalizationController.self) private var localization
  @Environment(ReduceMotionObserver.self) private var reduceMotion
  @State private var anchorResolver = ScreenAnchorResolver()
  @FocusState private var durationFocused: Bool

  var body: some View {
    VStack(spacing: 12) {
      languageLoginCard
      shortcutCard
      displayDurationCard
    }
    .padding(.horizontal, 18)
    .padding(.top, 16)
    .padding(.bottom, 18)
    .frame(width: 484, alignment: .topLeading)
    .onChange(of: durationFocused) { wasFocused, isFocused in
      if wasFocused && !isFocused {
        model.commitPopupDuration()
      }
    }
  }

  private var languageLoginCard: some View {
    SettingsSectionCard {
      SettingsRow {
        VStack(alignment: .leading, spacing: 6) {
          SettingsRowMain {
            Text(localization.localized("settings.language.label"))
          } control: {
            Picker(
              "",
              selection: Binding(
                get: { model.confirmedLanguage },
                set: { model.selectLanguage($0) }
              )
            ) {
              Text(localization.localized("settings.language.follow_system"))
                .tag(HostLanguage.system)
              Text(localization.localized("settings.language.chinese"))
                .tag(HostLanguage.chinese)
              Text(localization.localized("settings.language.english"))
                .tag(HostLanguage.english)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 104)
            .id(model.languageControlRevision)
          }
          if let errorKey = model.languageErrorKey {
            SettingsInlineError(message: localization.localized(errorKey))
          }
        }
      }
      SettingsRow(showsDivider: false) {
        VStack(alignment: .leading, spacing: 6) {
          SettingsRowMain {
            Text(localization.localized("settings.launch_at_login"))
          } control: {
            Toggle(
              "",
              isOn: Binding(
                get: { model.isLaunchAtLoginOn },
                set: { model.setLaunchAtLogin($0) }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
          }
          if model.showsLoginApprovalGuidance {
            HStack(alignment: .center, spacing: 10) {
              Text(localization.localized("login_items.guidance"))
                .font(.system(size: 11.5))
                .foregroundStyle(PinGlideColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
              Spacer(minLength: 0)
              PinGlideButton(
                title: localization.localized("login_items.open_settings"),
                kind: .smallSecondary
              ) {
                model.openLoginItemsSettings()
              }
              .fixedSize()
            }
            .transition(.opacity)
          }
          if let errorKey = model.loginItemErrorKey {
            SettingsInlineError(message: localization.localized(errorKey))
              .transition(.opacity)
          }
        }
      }
    }
    .animation(
      reduceMotion.reduceMotion ? nil : .easeOut(duration: 0.26),
      value: model.showsLoginApprovalGuidance
    )
    .animation(
      reduceMotion.reduceMotion ? nil : .easeOut(duration: 0.26),
      value: model.loginItemErrorKey
    )
  }

  private var shortcutCard: some View {
    SettingsSectionCard {
      SettingsRow(showsDivider: false) {
        VStack(alignment: .leading, spacing: 6) {
          SettingsRowMain {
            Text(localization.localized("settings.shortcut.label"))
          } control: {
            HStack(spacing: 7) {
              Text(shortcutDisplayText)
                .font(.system(size: 13, weight: model.shortcut == nil ? .regular : .semibold))
                .foregroundStyle(
                  model.shortcut == nil
                    ? PinGlideColor.textTertiary : PinGlideColor.textPrimary
                )
                .frame(minWidth: 96, minHeight: 28)
                .padding(.horizontal, 10)
                .background(
                  RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(PinGlideColor.inputBackground)
                )
                .overlay(
                  RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(PinGlideColor.inputBorder, lineWidth: 1)
                )
              PinGlideButton(
                title: localization.localized("settings.shortcut.clear"),
                kind: .smallSecondary
              ) {
                model.clearShortcut()
              }
              .disabled(model.shortcut == nil)
              .opacity(model.shortcut == nil ? 0.48 : 1)
            }
          }
          if let errorKey = model.shortcutErrorKey {
            SettingsInlineError(message: localization.localized(errorKey))
          }
        }
      }
    }
  }

  private var displayDurationCard: some View {
    SettingsSectionCard {
      SettingsRow {
        VStack(alignment: .leading, spacing: 6) {
          SettingsRowMain {
            Text(localization.localized("settings.popup_display.label"))
          } control: {
            Button {
              let anchor = anchorResolver.resolve()
              model.toggleDisplayPicker(
                anchorRect: anchor?.rect ?? CGRect(x: 0, y: 0, width: 176, height: 28),
                screenVisibleFrame: anchor?.visibleFrame
              )
            } label: {
              HStack(spacing: 8) {
                Text(model.currentDisplayLabel)
                  .font(.system(size: 12.5))
                  .foregroundStyle(PinGlideColor.textPrimary)
                  .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                  .font(.system(size: 9, weight: .semibold))
                  .foregroundStyle(PinGlideColor.textSecondary)
                  .opacity(0.65)
              }
              .padding(.horizontal, 10)
              .frame(minWidth: 176, minHeight: 28)
              .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .fill(PinGlideColor.secondaryButtonBackground)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                  .stroke(PinGlideColor.secondaryButtonBorder, lineWidth: 1)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(ScreenAnchorView(resolver: anchorResolver))
          }
          if let errorKey = model.displayErrorKey {
            SettingsInlineError(message: localization.localized(errorKey))
          }
        }
      }
      SettingsRow(showsDivider: false) {
        VStack(alignment: .leading, spacing: 6) {
          SettingsRowMain {
            Text(localization.localized("settings.popup_duration.label"))
          } control: {
            HStack(spacing: 7) {
              TextField(
                "",
                text: Binding(
                  get: { model.popupDurationDraft },
                  set: { model.popupDurationDraft = $0 }
                )
              )
              .pinGlideInput(
                isInvalid: model.popupDurationErrorKey != nil,
                isFocused: durationFocused
              )
              .font(PinGlideTypography.tabularMonospaced)
              .multilineTextAlignment(.trailing)
              .frame(width: 68)
              .focused($durationFocused)
              .onSubmit {
                model.commitPopupDuration()
              }
              Text(localization.localized("settings.popup_duration.unit"))
                .font(.system(size: 12.5))
                .foregroundStyle(PinGlideColor.textSecondary)
            }
          }
          if let errorKey = model.popupDurationErrorKey {
            SettingsInlineError(message: localization.localized(errorKey))
              .transition(.opacity)
          }
        }
      }
    }
  }

  private var shortcutDisplayText: String {
    if let shortcut = model.shortcut {
      return shortcut.canonicalLabel
    }
    return localization.localized("settings.shortcut.unassigned")
  }
}
