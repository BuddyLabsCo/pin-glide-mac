import AppKit
import SwiftUI

public enum PinGlideSurfaceMaterial: Equatable, Sendable {
  case windowBackground
  case popover
  case hud
  case liquidGlassPopup
  case liquidGlassControl

  var fallbackEffectMaterial: NSVisualEffectView.Material {
    switch self {
    case .windowBackground: return .windowBackground
    case .popover, .liquidGlassControl: return .popover
    case .hud, .liquidGlassPopup: return .hudWindow
    }
  }

  var usesGlass: Bool {
    switch self {
    case .liquidGlassPopup, .liquidGlassControl: return true
    case .windowBackground, .popover, .hud: return false
    }
  }
}

public struct PinGlideVisualEffectView: NSViewRepresentable {
  public let material: NSVisualEffectView.Material
  public let blendingMode: NSVisualEffectView.BlendingMode

  public init(
    material: NSVisualEffectView.Material,
    blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
  ) {
    self.material = material
    self.blendingMode = blendingMode
  }

  public func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = material
    view.blendingMode = blendingMode
    view.state = .active
    return view
  }

  public func updateNSView(_ view: NSVisualEffectView, context: Context) {
    view.material = material
    view.blendingMode = blendingMode
    view.state = .active
  }
}

public struct PinGlideSurfaceModifier: ViewModifier {
  public let material: PinGlideSurfaceMaterial
  public let cornerRadius: CGFloat

  public init(material: PinGlideSurfaceMaterial, cornerRadius: CGFloat) {
    self.material = material
    self.cornerRadius = cornerRadius
  }

  @ViewBuilder
  public func body(content: Content) -> some View {
    if #available(macOS 26.0, *), material.usesGlass {
      content.glassEffect(
        .regular,
        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      )
    } else {
      content
        .background(
          PinGlideVisualEffectView(material: material.fallbackEffectMaterial)
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
  }
}

extension View {
  public func pinGlideSurface(
    _ material: PinGlideSurfaceMaterial, cornerRadius: CGFloat
  ) -> some View {
    modifier(PinGlideSurfaceModifier(material: material, cornerRadius: cornerRadius))
  }
}

@MainActor
public enum PinGlideSurfaceFactory {
  public static func makeBackgroundView(
    material: PinGlideSurfaceMaterial, cornerRadius: CGFloat
  ) -> NSView {
    if #available(macOS 26.0, *), material.usesGlass {
      let view = NSGlassEffectView(frame: .zero)
      view.style = .regular
      view.cornerRadius = cornerRadius
      return view
    }
    let view = NSVisualEffectView(frame: .zero)
    view.material = material.fallbackEffectMaterial
    view.blendingMode = .behindWindow
    view.state = .active
    view.wantsLayer = true
    view.layer?.cornerRadius = cornerRadius
    view.layer?.cornerCurve = .continuous
    view.layer?.masksToBounds = true
    return view
  }
}
