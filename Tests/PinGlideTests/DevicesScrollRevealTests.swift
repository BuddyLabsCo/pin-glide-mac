import CoreGraphics
import Testing

@testable import PinGlide

@Suite("Devices list auto-scroll reveal geometry")
struct DevicesScrollRevealTests {
  @Test("A row already inside the padded viewport requires no scroll")
  func alreadyVisible() {
    let visible = CGRect(x: 0, y: 0, width: 350, height: 200)
    let row = CGRect(x: 0, y: 20, width: 350, height: 100)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: row, visibleRect: visible, contentHeight: 500) == nil)
  }

  @Test("A padded row touching the viewport edge requires no scroll")
  func paddingEdgeVisible() {
    let visible = CGRect(x: 0, y: 0, width: 350, height: 100)
    let row = CGRect(x: 0, y: 10, width: 350, height: 84)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: row, visibleRect: visible, contentHeight: 400) == nil)
  }

  @Test("A bottom-clipped expanded editor scrolls minimally past the padding")
  func bottomClipped() {
    let visible = CGRect(x: 0, y: 0, width: 350, height: 100)
    let row = CGRect(x: 0, y: 70, width: 350, height: 60)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: row, visibleRect: visible, contentHeight: 400) == 36)
  }

  @Test("A top-clipped row scrolls up minimally with padding")
  func topClipped() {
    let visible = CGRect(x: 0, y: 100, width: 350, height: 100)
    let row = CGRect(x: 0, y: 20, width: 350, height: 40)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: row, visibleRect: visible, contentHeight: 400) == 14)
  }

  @Test("A row just beyond the top padding boundary scrolls by padding")
  func topPaddingBoundary() {
    let visible = CGRect(x: 0, y: 50, width: 350, height: 100)
    let row = CGRect(x: 0, y: 52, width: 350, height: 28)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: row, visibleRect: visible, contentHeight: 400) == 46)
  }

  @Test("Target origins clamp to the valid scroll range")
  func clamping() {
    let visible = CGRect(x: 0, y: 0, width: 350, height: 100)
    let farBottom = CGRect(x: 0, y: 250, width: 350, height: 40)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: farBottom, visibleRect: visible, contentHeight: 280) == 180)

    let farTop = CGRect(x: 0, y: 0, width: 350, height: 20)
    let scrolled = CGRect(x: 0, y: 40, width: 350, height: 100)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: farTop, visibleRect: scrolled, contentHeight: 400) == 0)

    let shortVisible = CGRect(x: 0, y: 0, width: 350, height: 100)
    let overflowing = CGRect(x: 0, y: 10, width: 350, height: 140)
    #expect(
      ScrollRevealGeometry.targetOriginY(
        rowRect: overflowing, visibleRect: shortVisible, contentHeight: 50) == 0)
  }
}
