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

struct DragClassificationTests {
  let rect = CGRect(x: 0, y: 0, width: 1000, height: 600)
  let a = WindowID(pid: 1, wid: 1)
  let b = WindowID(pid: 2, wid: 2)

  @Test func movedWindowDoesNotChangeRatios() {
    let tree = Node.split(.vertical, ratio: 0.5, first: .leaf(a), second: .leaf(b))
    // Every edge shifted (a move), with a few pixels of terminal size snapping.
    let start = CGRect(x: 500, y: 0, width: 500, height: 600)
    let moved = CGRect(x: 120, y: 40, width: 493, height: 591)
    #expect(tree.resized(b, to: moved, from: start, in: rect, gap: 0) == tree)
  }

  @Test func cornerDragAdjustsOneEdgePerAxis() {
    let tree = Node.split(
      .vertical, ratio: 0.5,
      first: .leaf(a),
      second: .split(.horizontal, ratio: 0.5, first: .leaf(b), second: .leaf(WindowID(pid: 3, wid: 3)))
    )
    let start = CGRect(x: 500, y: 0, width: 500, height: 300)
    let dragged = CGRect(x: 400, y: 0, width: 600, height: 400)
    let frames = tree.resized(b, to: dragged, from: start, in: rect, gap: 0).frames(in: rect, gap: 0)
    #expect(frames[a]?.width == 400)
    #expect(frames[b]?.height == 400)
  }
}

struct DragKindTests {
  let start = CGRect(x: 100, y: 100, width: 800, height: 600)

  @Test func moveWithTerminalSizeSnapIsAMove() {
    // Dragged to another display; the terminal re-snapped to its cell grid.
    #expect(Manager.classify(from: start, to: CGRect(x: 1700, y: 140, width: 791, height: 589)) == .move)
  }

  @Test func edgeAndCornerDragsAreResizes() {
    #expect(Manager.classify(from: start, to: CGRect(x: 100, y: 100, width: 900, height: 600)) == .resize)
    #expect(Manager.classify(from: start, to: CGRect(x: 50, y: 100, width: 850, height: 610)) == .resize)
  }

  @Test func clickWithoutMovementIsNothing() {
    #expect(Manager.classify(from: start, to: start.offsetBy(dx: 1, dy: -1)) == .none)
  }
}
