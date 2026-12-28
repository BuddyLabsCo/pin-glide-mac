import Foundation
import QuartzCore
import Testing

@testable import PinGlide

@Suite("Popup entry scale")
@MainActor
struct PopupEntryScaleTests {
  @Test("Animated enter scales around the layer midpoint")
  func centeredEnterScale() {
    let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
    let originScale = AppKitPopupWindowHost.centeredScaleTransform(
      bounds: bounds, anchorPoint: .zero, scale: 0.98)
    #expect(abs(originScale.m11 - 0.98) < 0.0001)
    #expect(abs(originScale.m22 - 0.98) < 0.0001)
    #expect(abs(originScale.m41 - 1) < 0.0001)
    #expect(abs(originScale.m42 - 1) < 0.0001)
    let centerScale = AppKitPopupWindowHost.centeredScaleTransform(
      bounds: bounds, anchorPoint: CGPoint(x: 0.5, y: 0.5), scale: 0.98)
    #expect(abs(centerScale.m41) < 0.0001)
    #expect(abs(centerScale.m42) < 0.0001)
  }
}
