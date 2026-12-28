import AppKit
import Foundation
import Testing

@testable import PinGlide

@Suite("General settings display picker and popup duration")
@MainActor
struct GeneralSettingsDisplayDurationTests {
  private let anchor = CGRect(x: 300, y: 300, width: 176, height: 28)
  private let visibleFrame = CGRect(x: 0, y: 0, width: 1_440, height: 900)

  @Test("Disconnected saved display renders unavailable and stays untouched on disk")
  func unavailableDisplayLabel() throws {
    let fixture = try GeneralSettingsFixture(
      settings: HostSettings(popupDisplay: 5),
      topology: makeTestTopology(count: 3),
      preferredLanguages: ["en-US"]
    )
    defer { fixture.cleanup() }
    let before = try fixture.rawSettingsFileData()

    #expect(fixture.model.currentDisplayLabel == "Display 5 (Unavailable)")
    #expect(fixture.model.displayLabel(for: 1) == "Display 1 (Primary)")
    #expect(fixture.model.displayLabel(for: 2) == "Display 2")
    #expect(try fixture.rawSettingsFileData() == before)
    #expect(fixture.store.load().settings.popupDisplay == 5)

    let chinese = try GeneralSettingsFixture(
      settings: HostSettings(popupDisplay: 5),
      topology: makeTestTopology(count: 3),
      preferredLanguages: ["zh-Hans-CN"]
    )
    defer { chinese.cleanup() }
    #expect(chinese.model.currentDisplayLabel == "显示器 5（不可用）")
    #expect(chinese.model.displayLabel(for: 1) == "显示器 1（主显示器）")
    #expect(chinese.model.displayLabel(for: 2) == "显示器 2")
  }

  @Test("Opening picker presents active displays and spawns overlays")
  func openDisplayPicker() throws {
    let fixture = try GeneralSettingsFixture(settings: HostSettings(popupDisplay: 2))
    defer { fixture.cleanup() }

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)

    #expect(fixture.model.isDisplayPickerOpen)
    #expect(fixture.overlay.showCalls.count == 1)
    #expect(fixture.overlay.showCalls.first?.map(\.number) == [1, 2, 3, 4])
    #expect(fixture.overlay.activeOverlayCount == 4)
    let presentation = try #require(fixture.picker.presentations.first)
    #expect(presentation.options.map(\.number) == [1, 2, 3, 4])
    #expect(
      presentation.options.map(\.label) == [
        "Display 1 (Primary)", "Display 2", "Display 3", "Display 4",
      ])
    #expect(presentation.selectedDisplay == 2)
    #expect(presentation.anchorRect == anchor)
    #expect(presentation.visibleFrame == visibleFrame)
  }

  @Test("Selecting a display tears down overlays then persists selection")
  func selectDisplayPersists() throws {
    let fixture = try GeneralSettingsFixture()
    defer { fixture.cleanup() }

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    fixture.picker.simulateSelect(3)

    #expect(!fixture.model.isDisplayPickerOpen)
    #expect(!fixture.picker.isPresented)
    #expect(fixture.overlay.activeOverlayCount == 0)
    #expect(fixture.model.confirmedPopupDisplay == 3)
    #expect(fixture.model.displayErrorKey == nil)
    #expect(fixture.store.load().settings.popupDisplay == 3)

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    fixture.picker.simulateSelect(1)
    #expect(fixture.model.confirmedPopupDisplay == 1)
    #expect(fixture.model.currentDisplayLabel == "Display 1 (Primary)")
    #expect(fixture.store.load().settings.popupDisplay == nil)
  }

  @Test("Display save failure keeps prior selection and reports inline error")
  func selectDisplaySaveFailure() throws {
    let corrupt = Data("{broken".utf8)
    let fixture = try GeneralSettingsFixture()
    defer { fixture.cleanup() }
    try fixture.overwriteSettingsFile(with: corrupt)

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    fixture.picker.simulateSelect(2)

    #expect(fixture.model.confirmedPopupDisplay == 1)
    #expect(fixture.model.displayErrorKey == "settings.error.save_failed")
    #expect(fixture.overlay.activeOverlayCount == 0)
    #expect(!fixture.picker.isPresented)
    #expect(try fixture.rawSettingsFileData() == corrupt)
  }

  @Test("Outside dismissal and trigger re-toggle tear down picker and overlays")
  func dismissDisplayPicker() throws {
    let fixture = try GeneralSettingsFixture()
    defer { fixture.cleanup() }

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    fixture.picker.simulateOutsideDismiss()
    #expect(!fixture.model.isDisplayPickerOpen)
    #expect(fixture.overlay.activeOverlayCount == 0)

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    #expect(fixture.model.isDisplayPickerOpen)
    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    #expect(!fixture.model.isDisplayPickerOpen)
    #expect(!fixture.picker.isPresented)
    #expect(fixture.overlay.activeOverlayCount == 0)
  }

  @Test("Screen parameter and resign-active notifications tear down picker and overlays")
  func topologyAndResignActiveTeardown() throws {
    let fixture = try GeneralSettingsFixture(settings: HostSettings(popupDisplay: 4))
    defer { fixture.cleanup() }

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    fixture.topologyBox.topology = makeTestTopology(count: 2)
    fixture.notifications.post(
      name: NSApplication.didChangeScreenParametersNotification, object: nil)

    #expect(!fixture.model.isDisplayPickerOpen)
    #expect(!fixture.picker.isPresented)
    #expect(fixture.overlay.activeOverlayCount == 0)
    #expect(fixture.model.topology.activeCount == 2)
    #expect(fixture.model.currentDisplayLabel == "Display 4 (Unavailable)")
    #expect(fixture.store.load().settings.popupDisplay == 4)

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    #expect(fixture.overlay.activeOverlayCount == 2)
    fixture.notifications.post(name: NSApplication.didResignActiveNotification, object: nil)
    #expect(!fixture.model.isDisplayPickerOpen)
    #expect(fixture.overlay.activeOverlayCount == 0)
  }

  @Test("Arbitrary precision duration commits as a raw JSON integer")
  func arbitraryPrecisionDuration() throws {
    let fixture = try GeneralSettingsFixture()
    defer { fixture.cleanup() }
    let huge = "123456789012345678901234567890"

    #expect(fixture.model.confirmedPopupDuration == "30")
    #expect(fixture.model.popupDurationDraft == "30")

    fixture.model.popupDurationDraft = huge
    fixture.model.commitPopupDuration()

    #expect(fixture.model.popupDurationErrorKey == nil)
    #expect(fixture.model.confirmedPopupDuration == huge)
    #expect(fixture.store.load().settings.popupDurationSeconds == huge)
    let text = try #require(String(bytes: try fixture.rawSettingsFileData(), encoding: .utf8))
    #expect(text.contains("\"popup_duration_seconds\": \(huge)"))
  }

  @Test("Invalid duration keeps last saved value and reports inline error")
  func invalidDuration() throws {
    let fixture = try GeneralSettingsFixture(
      settings: HostSettings(popupDurationSeconds: "45"))
    defer { fixture.cleanup() }
    let before = try fixture.rawSettingsFileData()

    for invalid in ["0", "-1", "030", "12.5", "30s", "", "   ", "+5", "1 0"] {
      fixture.model.popupDurationDraft = invalid
      fixture.model.commitPopupDuration()
      #expect(fixture.model.confirmedPopupDuration == "45")
      #expect(fixture.model.popupDurationErrorKey == "settings.popup_duration.error.invalid")
      #expect(fixture.store.load().settings.popupDurationSeconds == "45")
    }
    #expect(try fixture.rawSettingsFileData() == before)
  }

  @Test("Duration trims surrounding whitespace before validating and saving")
  func durationTrimsWhitespace() throws {
    let fixture = try GeneralSettingsFixture()
    defer { fixture.cleanup() }

    fixture.model.popupDurationDraft = " 60 "
    fixture.model.commitPopupDuration()

    #expect(fixture.model.confirmedPopupDuration == "60")
    #expect(fixture.model.popupDurationDraft == "60")
    #expect(fixture.model.popupDurationErrorKey == nil)
    #expect(fixture.store.load().settings.popupDurationSeconds == "60")
  }

  @Test("Duration save failure keeps last saved value and reports save error")
  func durationSaveFailure() throws {
    let corrupt = Data("{broken".utf8)
    let fixture = try GeneralSettingsFixture()
    defer { fixture.cleanup() }
    try fixture.overwriteSettingsFile(with: corrupt)

    fixture.model.popupDurationDraft = "90"
    fixture.model.commitPopupDuration()

    #expect(fixture.model.confirmedPopupDuration == "30")
    #expect(fixture.model.popupDurationDraft == "90")
    #expect(fixture.model.popupDurationErrorKey == "settings.error.save_failed")
    #expect(try fixture.rawSettingsFileData() == corrupt)
  }

  @Test("Reselecting the confirmed display skips disk write and clears error")
  func reselectDisplaySkipsWrite() throws {
    let corrupt = Data("{broken".utf8)
    let fixture = try GeneralSettingsFixture()
    defer { fixture.cleanup() }
    try fixture.overwriteSettingsFile(with: corrupt)

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    fixture.picker.simulateSelect(2)
    #expect(fixture.model.displayErrorKey == "settings.error.save_failed")

    fixture.model.toggleDisplayPicker(
      anchorRect: anchor, screenVisibleFrame: visibleFrame)
    fixture.picker.simulateSelect(1)

    #expect(fixture.model.confirmedPopupDisplay == 1)
    #expect(fixture.model.displayErrorKey == nil)
    #expect(try fixture.rawSettingsFileData() == corrupt)
  }

  @Test("Transient cleanup commits pending duration and refresh reconciles draft and errors")
  func cleanupCommitsAndRefreshReconciles() throws {
    let fixture = try GeneralSettingsFixture(
      settings: HostSettings(popupDurationSeconds: "30"))
    defer { fixture.cleanup() }

    fixture.model.popupDurationDraft = "75"
    fixture.model.handleTransientCleanup()
    #expect(fixture.model.confirmedPopupDuration == "75")
    #expect(fixture.store.load().settings.popupDurationSeconds == "75")
    #expect(fixture.model.popupDurationErrorKey == nil)

    fixture.model.popupDurationDraft = "0"
    fixture.model.commitPopupDuration()
    #expect(fixture.model.popupDurationErrorKey == "settings.popup_duration.error.invalid")
    #expect(fixture.model.popupDurationDraft == "0")

    fixture.model.refreshExternalState()
    #expect(fixture.model.popupDurationErrorKey == nil)
    #expect(fixture.model.popupDurationDraft == "75")
    #expect(fixture.model.confirmedPopupDuration == "75")
  }
}
