import CoreGraphics
import Testing
@testable import TatamiLite

struct BSPTests {
  let rect = CGRect(x: 0, y: 0, width: 1000, height: 600)
  let a = WindowID(pid: 1, wid: 1)
  let b = WindowID(pid: 2, wid: 2)
  let c = WindowID(pid: 3, wid: 3)

  @Test func twoWindowsSplitSideBySide() {
    let tree = Manager.reconcile(nil, members: [a, b], anchor: nil, in: rect, gap: 0)
    let frames = tree?.frames(in: rect, gap: 0) ?? [:]
    #expect(frames[a] == CGRect(x: 0, y: 0, width: 500, height: 600))
    #expect(frames[b] == CGRect(x: 500, y: 0, width: 500, height: 600))
  }

  @Test func thirdWindowSplitsFocusedTile() {
    let tree = Manager.reconcile(nil, members: [a, b], anchor: nil, in: rect, gap: 0)
    let next = Manager.reconcile(tree, members: [a, b, c], anchor: b, in: rect, gap: 0)
    let frames = next?.frames(in: rect, gap: 0) ?? [:]
    #expect(frames[a]?.width == 500)
    #expect(frames[b] == CGRect(x: 500, y: 0, width: 500, height: 300))
    #expect(frames[c] == CGRect(x: 500, y: 300, width: 500, height: 300))
  }

  @Test func closingWindowPromotesSibling() {
    let tree = Manager.reconcile(nil, members: [a, b], anchor: nil, in: rect, gap: 0)
    let next = Manager.reconcile(tree, members: [b], anchor: nil, in: rect, gap: 0)
    #expect(next == .leaf(b))
    #expect(Manager.reconcile(next, members: [], anchor: nil, in: rect, gap: 0) == nil)
  }

  @Test func unchangedMembershipKeepsRatios() {
    let tree = Node.split(.vertical, ratio: 0.7, first: .leaf(a), second: .leaf(b))
    #expect(Manager.reconcile(tree, members: [a, b], anchor: a, in: rect, gap: 0) == tree)
  }

  @Test func edgeDragUpdatesRatio() {
    let tree = Node.split(.vertical, ratio: 0.5, first: .leaf(a), second: .leaf(b))
    let next = tree.resized(
      a,
      to: CGRect(x: 0, y: 0, width: 700, height: 600),
      from: CGRect(x: 0, y: 0, width: 500, height: 600),
      in: rect,
      gap: 0
    )
    #expect(next.frames(in: rect, gap: 0)[b] == CGRect(x: 700, y: 0, width: 300, height: 600))
  }

  @Test func swapAndNeighbor() {
    let tree = Node.split(.vertical, ratio: 0.5, first: .leaf(a), second: .leaf(b))
    let frames = tree.frames(in: rect, gap: 0)
    #expect(neighbor(of: a, .east, frames: frames) == b)
    #expect(neighbor(of: a, .west, frames: frames) == nil)
    #expect(tree.swapping(a, b).frames(in: rect, gap: 0)[b] == frames[a])
  }

  @Test func rotateAndResize() {
    let tree = Node.split(.vertical, ratio: 0.5, first: .leaf(a), second: .leaf(b))
    #expect(tree.rotatingParent(of: a) == .split(.horizontal, ratio: 0.5, first: .leaf(a), second: .leaf(b)))
    #expect(tree.resizing(b, delta: 0.1) == .split(.vertical, ratio: 0.4, first: .leaf(a), second: .leaf(b)))
  }

  @Test func configParsing() {
    #expect(HotKey("ctrl+alt+h")?.keyCode == 4)
    #expect(HotKey("ctrl+nope") == nil)
    #expect(Command(["swap", "north"]) == .swap(.north))
    #expect(Command(["focus", "up"]) == nil)
  }
}
