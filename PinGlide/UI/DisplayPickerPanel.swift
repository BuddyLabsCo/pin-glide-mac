import AppKit
import SwiftUI

public struct DisplayPickerOption: Identifiable, Equatable, Sendable {
  public let number: Int32
  public let label: String

  public var id: Int32 {
    number
  }

  public init(number: Int32, label: String) {
    self.number = number
    self.label = label
  }
}

public struct DisplayPickerRequest: Equatable, Sendable {
  public let anchorRect: CGRect
  public let screenVisibleFrame: CGRect?
  public let options: [DisplayPickerOption]
  public let selectedDisplay: Int32

  public init(
    anchorRect: CGRect,
    screenVisibleFrame: CGRect?,
    options: [DisplayPickerOption],
    selectedDisplay: Int32
  ) {
    self.anchorRect = anchorRect
    self.screenVisibleFrame = screenVisibleFrame
    self.options = options
    self.selectedDisplay = selectedDisplay
  }
}

public struct DisplayPickerLayout: Equatable, Sendable {
  public static let rowHeight: CGFloat = 32
  public static let rowGap: CGFloat = 2
  public static let verticalPadding: CGFloat = 4
  public static let maxVisibleRows = 3
  public static let minimumWidth: CGFloat = 204
  public static let anchorGap: CGFloat = 4

  public let frame: CGRect
  public let viewportHeight: CGFloat
  public let visibleRowCount: Int

  public static func compute(
    anchorRect: CGRect, visibleFrame: CGRect?, optionCount: Int
  ) -> DisplayPickerLayout {
    let count = max(0, optionCount)
    let visibleRows = min(count, maxVisibleRows)
    let contentHeight =
      count == 0 ? 0 : CGFloat(count) * rowHeight + CGFloat(count - 1) * rowGap
    let maxViewport =
      CGFloat(maxVisibleRows) * rowHeight + CGFloat(maxVisibleRows - 1) * rowGap
    let viewportHeight = min(contentHeight, maxViewport)
    let panelHeight = viewportHeight + verticalPadding * 2
    let panelWidth = max(minimumWidth, anchorRect.width)
    var originX = anchorRect.minX
    var originY = anchorRect.minY - anchorGap - panelHeight
    if let visibleFrame {
      if originY < visibleFrame.minY {
        originY = anchorRect.maxY + anchorGap
      }
      let maxY = max(visibleFrame.minY, visibleFrame.maxY - panelHeight)
      originY = min(max(originY, visibleFrame.minY), maxY)
      let maxX = max(visibleFrame.minX, visibleFrame.maxX - panelWidth)
      originX = min(max(originX, visibleFrame.minX), maxX)
    }
    return DisplayPickerLayout(
      frame: CGRect(x: originX, y: originY, width: panelWidth, height: panelHeight),
      viewportHeight: viewportHeight,
      visibleRowCount: visibleRows
    )
  }

  public static func scrollTarget(
    options: [DisplayPickerOption], selectedDisplay: Int32
  ) -> Int32? {
    guard options.count > maxVisibleRows,
      options.contains(where: { $0.number == selectedDisplay })
    else { return nil }
    return selectedDisplay
  }
}

@MainActor
public protocol DisplayPickerPresenting: AnyObject {
  var isPresented: Bool { get }
  func present(
    _ request: DisplayPickerRequest,
    onSelect: @escaping @MainActor (Int32) -> Void,
    onDismiss: @escaping @MainActor () -> Void
  )
  func dismiss()
}

final class DisplayPickerWindow: NSPanel {
  override var canBecomeKey: Bool {
    false
  }

  override var canBecomeMain: Bool {
    false
  }
}

/// Unclipped floating popup menu capped at three visible scrollable display rows.
@MainActor
public final class DisplayPickerPanelController: DisplayPickerPresenting {
  public private(set) var panel: NSPanel?
  private var anchorRect: CGRect?
  private var onSelect: (@MainActor (Int32) -> Void)?
  private var onDismiss: (@MainActor () -> Void)?
  nonisolated(unsafe) private var localMonitor: Any?
  nonisolated(unsafe) private var globalMonitor: Any?
  private let installsEventMonitors: Bool
  private let presentPanel: @MainActor (NSPanel) -> Void
  private let hidePanel: @MainActor (NSPanel) -> Void

  public var isPresented: Bool {
    panel != nil
  }

  public var hasActiveEventMonitors: Bool {
    localMonitor != nil || globalMonitor != nil
  }

  public init(
    installsEventMonitors: Bool = true,
    presentPanel: @escaping @MainActor (NSPanel) -> Void = { $0.orderFrontRegardless() },
    hidePanel: @escaping @MainActor (NSPanel) -> Void = { $0.orderOut(nil) }
  ) {
    self.installsEventMonitors = installsEventMonitors
    self.presentPanel = presentPanel
    self.hidePanel = hidePanel
  }

  deinit {
    if let localMonitor {
      NSEvent.removeMonitor(localMonitor)
    }
    if let globalMonitor {
      NSEvent.removeMonitor(globalMonitor)
    }
  }

  public func present(
    _ request: DisplayPickerRequest,
    onSelect: @escaping @MainActor (Int32) -> Void,
    onDismiss: @escaping @MainActor () -> Void
  ) {
    if isPresented {
      dismiss()
    }
    anchorRect = request.anchorRect
    self.onSelect = onSelect
    self.onDismiss = onDismiss

    let layout = DisplayPickerLayout.compute(
      anchorRect: request.anchorRect,
      visibleFrame: request.screenVisibleFrame,
      optionCount: request.options.count
    )
    let panel = DisplayPickerWindow(
      contentRect: layout.frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    panel.level = .popUpMenu
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    let host = NSHostingView(
      rootView: DisplayPickerMenuView(
        options: request.options,
        selectedDisplay: request.selectedDisplay,
        panelWidth: layout.frame.width,
        viewportHeight: layout.viewportHeight,
        onSelect: { [weak self] number in
          self?.selectOption(number)
        }
      ))
    host.frame = NSRect(origin: .zero, size: layout.frame.size)
    panel.contentView = host
    panel.setFrame(layout.frame, display: false)
    self.panel = panel
    presentPanel(panel)
    if installsEventMonitors {
      installMonitors()
    }
  }

  public func dismiss() {
    guard isPresented else { return }
    removeMonitors()
    let closingPanel = panel
    panel = nil
    anchorRect = nil
    let callback = onDismiss
    onSelect = nil
    onDismiss = nil
    if let closingPanel {
      hidePanel(closingPanel)
    }
    callback?()
  }

  func selectOption(_ number: Int32) {
    let callback = onSelect
    dismiss()
    callback?(number)
  }

  private func installMonitors() {
    localMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
    ) { [weak self] event in
      self?.handleLocalEvent(event) ?? event
    }
    globalMonitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak self] _ in
      Task { @MainActor in
        self?.dismiss()
      }
    }
  }

  private func removeMonitors() {
    if let localMonitor {
      NSEvent.removeMonitor(localMonitor)
      self.localMonitor = nil
    }
    if let globalMonitor {
      NSEvent.removeMonitor(globalMonitor)
      self.globalMonitor = nil
    }
  }

  func handleLocalEvent(_ event: NSEvent) -> NSEvent? {
    if event.type == .keyDown {
      if event.keyCode == 53 {
        dismiss()
        return nil
      }
      return event
    }
    if event.window === panel {
      return event
    }
    if let anchorRect, let eventWindow = event.window {
      let screenPoint = eventWindow.convertToScreen(
        NSRect(origin: event.locationInWindow, size: .zero)
      ).origin
      if anchorRect.contains(screenPoint) {
        dismiss()
        return nil
      }
    }
    dismiss()
    return event
  }
}

struct DisplayPickerMenuView: View {
  let options: [DisplayPickerOption]
  let selectedDisplay: Int32
  let panelWidth: CGFloat
  let viewportHeight: CGFloat
  let onSelect: (Int32) -> Void

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView(.vertical) {
        VStack(spacing: DisplayPickerLayout.rowGap) {
          ForEach(options) { option in
            DisplayPickerOptionRow(
              option: option,
              isSelected: option.number == selectedDisplay
            ) {
              onSelect(option.number)
            }
            .id(option.number)
          }
        }
      }
      .scrollIndicators(options.count > DisplayPickerLayout.maxVisibleRows ? .visible : .hidden)
      .frame(width: panelWidth - DisplayPickerLayout.verticalPadding * 2, height: viewportHeight)
      .onAppear {
        guard
          let target = DisplayPickerLayout.scrollTarget(
            options: options, selectedDisplay: selectedDisplay)
        else { return }
        DispatchQueue.main.async {
          proxy.scrollTo(target, anchor: .center)
        }
      }
    }
    .padding(DisplayPickerLayout.verticalPadding)
    .frame(
      width: panelWidth,
      height: viewportHeight + DisplayPickerLayout.verticalPadding * 2,
      alignment: .topLeading
    )
    .background(
      ZStack {
        PinGlideVisualEffectView(
          material: PinGlideSurfaceMaterial.popover.fallbackEffectMaterial,
          blendingMode: .behindWindow
        )
        PinGlideColor.popupBackground
      }
    )
    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .stroke(PinGlideColor.cardBorder, lineWidth: 1)
    )
  }
}

private struct DisplayPickerOptionRow: View {
  let option: DisplayPickerOption
  let isSelected: Bool
  let action: () -> Void

  @State private var isHovered = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        Image(systemName: "checkmark")
          .font(.system(size: 10, weight: .bold))
          .frame(width: 14)
          .opacity(isSelected ? 1 : 0)
        Text(option.label)
          .font(.system(size: 12.5))
          .lineLimit(1)
        Spacer(minLength: 0)
      }
      .foregroundStyle(isHovered ? Color.white : PinGlideColor.textPrimary)
      .padding(.horizontal, 9)
      .frame(height: DisplayPickerLayout.rowHeight)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(isHovered ? PinGlideColor.brand : Color.clear)
      )
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
  }
}
