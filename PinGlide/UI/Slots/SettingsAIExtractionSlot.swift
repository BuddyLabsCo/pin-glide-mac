import SwiftUI

private enum AIField: Hashable {
  case baseUrl
  case modelName
  case apiKey
  case reasoningEffort
}

struct SettingsAIExtractionSlot: View {
  let model: AIExtractionSettingsModel?

  var body: some View {
    if let model {
      AIExtractionSettingsContent(model: model)
    } else {
      Color.clear
        .frame(width: 484, height: 280)
    }
  }
}

private struct AIExtractionSettingsContent: View {
  let model: AIExtractionSettingsModel
  @Environment(LocalizationController.self) private var localization
  @Environment(ReduceMotionObserver.self) private var reduceMotion
  @FocusState private var focusedField: AIField?

  var body: some View {
    VStack(spacing: 12) {
      privacyCard
      if model.isEnabled {
        modelSourceCard
          .transition(.opacity)
      }
    }
    .padding(.horizontal, 18)
    .padding(.top, 16)
    .padding(.bottom, 18)
    .frame(width: 484, alignment: .topLeading)
    .animation(revealAnimation, value: model.isEnabled)
    .animation(revealAnimation, value: model.source)
    .animation(revealAnimation, value: model.feedbackKey)
    .animation(revealAnimation, value: model.keyReadErrorKey)
    .animation(revealAnimation, value: model.enabledErrorKey)
    .animation(revealAnimation, value: model.sourceErrorKey)
    .onChange(of: focusedField) { previous, current in
      if current == .apiKey {
        model.setApiKeyFocused(true)
      }
      if previous == .apiKey && current != .apiKey {
        model.setApiKeyFocused(false)
      }
    }
  }

  private var revealAnimation: Animation? {
    reduceMotion.reduceMotion ? nil : .easeOut(duration: 0.24)
  }

  private var privacyCard: some View {
    SettingsSectionCard {
      SettingsRow(showsDivider: false) {
        VStack(alignment: .leading, spacing: 6) {
          SettingsRowMain {
            Text(localization.localized("ai.toggle"))
          } control: {
            Toggle(
              "",
              isOn: Binding(
                get: { model.isEnabled },
                set: { model.setEnabled($0) }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .id(model.toggleControlRevision)
          }
          Text(localization.localized("ai.disclosure"))
            .font(.system(size: 11.5))
            .foregroundStyle(PinGlideColor.textSecondary)
            .lineSpacing(2.5)
            .fixedSize(horizontal: false, vertical: true)
          if let errorKey = model.enabledErrorKey {
            SettingsInlineError(message: localization.localized(errorKey))
              .transition(.opacity)
          }
        }
      }
    }
  }

  private var modelSourceCard: some View {
    SettingsSectionCard {
      SettingsRow(showsDivider: false) {
        VStack(alignment: .leading, spacing: 6) {
          SettingsRowMain {
            Text(localization.localized("ai.model_source.label"))
          } control: {
            Picker(
              "",
              selection: Binding(
                get: { model.source },
                set: { model.setSource($0) }
              )
            ) {
              Text(localization.localized("ai.model_source.builtin"))
                .tag(ModelSource.builtIn)
              Text(localization.localized("ai.model_source.custom"))
                .tag(ModelSource.custom)
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            .id(model.sourceControlRevision)
          }
          if let errorKey = model.sourceErrorKey {
            SettingsInlineError(message: localization.localized(errorKey))
              .transition(.opacity)
          }
          if model.source == .custom {
            CustomModelFields(model: model, focusedField: $focusedField)
              .padding(.top, 6)
              .transition(.opacity)
          }
        }
      }
    }
  }
}

private struct CustomModelFields: View {
  let model: AIExtractionSettingsModel
  var focusedField: FocusState<AIField?>.Binding
  @Environment(LocalizationController.self) private var localization

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      fieldRow(labelKey: "ai.base_url") {
        TextField(
          "",
          text: Binding(
            get: { model.baseUrlDraft },
            set: { model.updateBaseUrl($0) }
          ),
          prompt: Text("https://api.example.com/v1")
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .pinGlideInput(
          isInvalid: model.isBaseUrlInvalid,
          isFocused: focusedField.wrappedValue == .baseUrl
        )
        .focused(focusedField, equals: .baseUrl)
        .onSubmit { focusedField.wrappedValue = nil }
      }
      fieldRow(labelKey: "ai.model_name") {
        TextField(
          "",
          text: Binding(
            get: { model.modelNameDraft },
            set: { model.updateModelName($0) }
          ),
          prompt: Text(localization.localized("ai.model_name"))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .pinGlideInput(
          isInvalid: model.isModelNameInvalid,
          isFocused: focusedField.wrappedValue == .modelName
        )
        .focused(focusedField, equals: .modelName)
        .onSubmit { focusedField.wrappedValue = nil }
      }
      fieldRow(labelKey: "ai.api_key") {
        apiKeyField
      }
      fieldRow(labelKey: "ai.reasoning_effort") {
        TextField(
          "",
          text: Binding(
            get: { model.reasoningEffortDraft },
            set: { model.updateReasoningEffort($0) }
          ),
          prompt: Text(localization.localized("ai.reasoning_effort.placeholder"))
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .pinGlideInput(
          isInvalid: false,
          isFocused: focusedField.wrappedValue == .reasoningEffort
        )
        .focused(focusedField, equals: .reasoningEffort)
        .onSubmit { focusedField.wrappedValue = nil }
      }
      if let feedbackKey = model.feedbackKey {
        Text(localization.localized(feedbackKey))
          .font(.system(size: 11.5))
          .foregroundStyle(
            model.feedbackIsError ? PinGlideColor.dangerText : PinGlideColor.textSecondary
          )
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .transition(.opacity)
      }
      if let errorKey = model.keyReadErrorKey {
        SettingsInlineError(message: localization.localized(errorKey))
          .transition(.opacity)
      }
    }
  }

  private var apiKeyField: some View {
    let binding = Binding(
      get: { model.apiKeyDraft },
      set: { model.updateApiKey($0) }
    )
    return ZStack(alignment: .trailing) {
      ZStack(alignment: .leading) {
        if model.isKeyRevealed {
          TextField(
            "",
            text: binding,
            prompt: Text(localization.localized("ai.api_key.placeholder"))
          )
          .frame(maxWidth: .infinity, alignment: .leading)
          .pinGlideInput(
            isInvalid: model.isApiKeyInvalid,
            isFocused: focusedField.wrappedValue == .apiKey,
            trailingPadding: 54
          )
          .focused(focusedField, equals: .apiKey)
          .onSubmit { focusedField.wrappedValue = nil }
        } else {
          SecureField(
            "",
            text: binding,
            prompt: Text(
              model.showsMaskedKeyPlaceholder
                ? "" : localization.localized("ai.api_key.placeholder")
            )
          )
          .frame(maxWidth: .infinity, alignment: .leading)
          .pinGlideInput(
            isInvalid: model.isApiKeyInvalid,
            isFocused: focusedField.wrappedValue == .apiKey,
            trailingPadding: 54
          )
          .focused(focusedField, equals: .apiKey)
          .onSubmit { focusedField.wrappedValue = nil }
        }
        if model.showsMaskedKeyPlaceholder {
          Text("••••••••")
            .font(PinGlideTypography.body)
            .foregroundStyle(PinGlideColor.textPrimary)
            .padding(.leading, 10)
            .allowsHitTesting(false)
        }
      }
      RevealKeyButton(
        title: localization.localized(
          model.isKeyRevealed ? "ai.action.hide" : "ai.action.show"
        ),
        action: { model.toggleKeyReveal() }
      )
      .padding(.trailing, 4)
    }
  }

  private func fieldRow<Content: View>(
    labelKey: String, @ViewBuilder content: () -> Content
  ) -> some View {
    HStack(spacing: 10) {
      Text(localization.localized(labelKey))
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(PinGlideColor.textSecondary)
        .frame(width: 112, alignment: .leading)
      content()
    }
  }
}

private struct RevealKeyButton: View {
  let title: String
  let action: () -> Void
  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(PinGlideColor.brandText)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(
          RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(isHovered ? PinGlideColor.brandSoft : Color.clear)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .accessibilityLabel(title)
  }
}
