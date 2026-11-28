import CoreGraphics

// MARK: - WindowID

/// Identity of a window for its lifetime: owning process plus WindowServer id.
struct WindowID: Hashable, CustomStringConvertible {
  var pid: pid_t
  var wid: CGWindowID

  var description: String { "\(pid):\(wid)" }
}

// MARK: - Axis / Direction

enum Axis: Equatable {
  /// Children side by side (vertical split line).
  case vertical
  /// Children stacked top/bottom (horizontal split line).
  case horizontal
}

enum Direction: String, CaseIterable {
  case west, east, north, south
}

// MARK: - Node

/// Binary space partitioning tree. `first` is left/top, `second` right/bottom.
indirect enum Node: Equatable {
  case leaf(WindowID)
  case split(Axis, ratio: CGFloat, first: Node, second: Node)

  var windows: [WindowID] {
    switch self {
    case .leaf(let w): [w]
    case .split(_, _, let a, let b): a.windows + b.windows
    }
  }

  func contains(_ w: WindowID) -> Bool { path(to: w) != nil }

  /// Path of child choices from the root (`false` = first, `true` = second).
  func path(to w: WindowID) -> [Bool]? {
    switch self {
    case .leaf(let x):
      return x == w ? [] : nil
    case .split(_, _, let a, let b):
      if let p = a.path(to: w) { return [false] + p }
      if let p = b.path(to: w) { return [true] + p }
      return nil
    }
  }

  // MARK: Layout

  func frames(in rect: CGRect, gap: CGFloat) -> [WindowID: CGRect] {
    var out = [WindowID: CGRect]()
    layout(rect, gap: gap, into: &out)
    return out
  }

  private func layout(_ rect: CGRect, gap: CGFloat, into out: inout [WindowID: CGRect]) {
    switch self {
    case .leaf(let w):
      out[w] = rect.integral
    case .split(let axis, let ratio, let a, let b):
      let (r1, r2) = Node.subdivide(rect, axis: axis, ratio: ratio, gap: gap)
      a.layout(r1, gap: gap, into: &out)
      b.layout(r2, gap: gap, into: &out)
    }
  }

  static func subdivide(_ rect: CGRect, axis: Axis, ratio: CGFloat, gap: CGFloat) -> (CGRect, CGRect) {
    switch axis {
    case .vertical:
      let usable = rect.width - gap
      let w1 = (usable * ratio).rounded()
      return (
        CGRect(x: rect.minX, y: rect.minY, width: w1, height: rect.height),
        CGRect(x: rect.minX + w1 + gap, y: rect.minY, width: usable - w1, height: rect.height)
      )
    case .horizontal:
      let usable = rect.height - gap
      let h1 = (usable * ratio).rounded()
      return (
        CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: h1),
        CGRect(x: rect.minX, y: rect.minY + h1 + gap, width: rect.width, height: usable - h1)
      )
    }
  }

  // MARK: Editing

  /// Split the leaf holding `anchor` (or the shallowest leaf) and put `w` in
  /// the second child. The split axis follows the target tile's aspect ratio.
  func inserting(_ w: WindowID, near anchor: WindowID?, in rect: CGRect, gap: CGFloat) -> Node {
    let targetPath: [Bool]
    if let anchor, let p = path(to: anchor) {
      targetPath = p
    } else {
      targetPath = shallowestLeafPath()
    }
    let target = tileRect(at: targetPath, in: rect, gap: gap)
    let axis: Axis = target.width >= target.height ? .vertical : .horizontal
    return replacing(at: targetPath) { old in
      .split(axis, ratio: 0.5, first: old, second: .leaf(w))
    }
  }

  /// Split `target`'s tile and put `w` on `side` of it.
  func inserting(_ w: WindowID, beside target: WindowID, side: Direction) -> Node {
    guard let p = path(to: target) else { return self }
    return replacing(at: p) { old in
      switch side {
      case .west: .split(.vertical, ratio: 0.5, first: .leaf(w), second: old)
      case .east: .split(.vertical, ratio: 0.5, first: old, second: .leaf(w))
      case .north: .split(.horizontal, ratio: 0.5, first: .leaf(w), second: old)
      case .south: .split(.horizontal, ratio: 0.5, first: old, second: .leaf(w))
      }
    }
  }

  /// Remove `w`; its sibling takes over the parent's tile. nil when empty.
  func removing(_ w: WindowID) -> Node? {
    switch self {
    case .leaf(let x):
      return x == w ? nil : self
    case .split(let axis, let ratio, let a, let b):
      let na = a.removing(w)
      let nb = b.removing(w)
      switch (na, nb) {
      case (nil, nil): return nil
      case (let x?, nil): return x
      case (nil, let y?): return y
      case (let x?, let y?): return .split(axis, ratio: ratio, first: x, second: y)
      }
    }
  }

  func removing(_ set: Set<WindowID>) -> Node? {
    var node: Node? = self
    for w in set { node = node?.removing(w) }
    return node
  }

  func swapping(_ a: WindowID, _ b: WindowID) -> Node {
    switch self {
    case .leaf(let x):
      if x == a { return .leaf(b) }
      if x == b { return .leaf(a) }
      return self
    case .split(let axis, let ratio, let l, let r):
      return .split(axis, ratio: ratio, first: l.swapping(a, b), second: r.swapping(a, b))
    }
  }

  /// Reset every split to an even ratio.
  func balanced() -> Node {
    switch self {
    case .leaf: return self
    case .split(let axis, _, let a, let b):
      return .split(axis, ratio: 0.5, first: a.balanced(), second: b.balanced())
    }
  }

  /// Flip the axis of the split directly containing `w`.
  func rotatingParent(of w: WindowID) -> Node {
    guard let p = path(to: w), !p.isEmpty else { return self }
    return replacing(at: Array(p.dropLast())) { node in
      guard case .split(let axis, let ratio, let a, let b) = node else { return node }
      return .split(axis == .vertical ? .horizontal : .vertical, ratio: ratio, first: a, second: b)
    }
  }

  /// Grow (`delta > 0`) or shrink the tile of `w` at its parent split.
  func resizing(_ w: WindowID, delta: CGFloat) -> Node {
    guard let p = path(to: w), let last = p.last else { return self }
    return replacing(at: Array(p.dropLast())) { node in
      guard case .split(let axis, let ratio, let a, let b) = node else { return node }
      let signed = last ? -delta : delta
      return .split(axis, ratio: Node.clamp(ratio + signed), first: a, second: b)
    }
  }

  /// Match the split lines around `w` to edges the user dragged.
  func resized(_ w: WindowID, to frame: CGRect, from assigned: CGRect, in rect: CGRect, gap: CGFloat) -> Node {
    guard let p = path(to: w) else { return self }
    // Ancestors along the path with the rect each one subdivides.
    var ancestors = [(path: [Bool], rect: CGRect, axis: Axis)]()
    var node = self
    var current = rect
    var prefix = [Bool]()
    for second in p {
      guard case .split(let axis, let ratio, let a, let b) = node else { break }
      ancestors.append((prefix, current, axis))
      let (r1, r2) = Node.subdivide(current, axis: axis, ratio: ratio, gap: gap)
      current = second ? r2 : r1
      node = second ? b : a
      prefix.append(second)
    }
    var result = self
    func adjust(_ axis: Axis, windowIsSecond: Bool, _ ratio: (CGRect) -> CGFloat) {
      guard let anc = ancestors.last(where: { $0.axis == axis && p[$0.path.count] == windowIsSecond }) else { return }
      result = result.settingRatio(at: anc.path, Node.clamp(ratio(anc.rect)))
    }
    // An edge drag moves one edge per axis while the opposite edge stays put.
    // Both edges moving on an axis is a move (or app size snapping), not a
    // resize, and must not touch that axis's ratios.
    let tol: CGFloat = 2
    let minX = abs(frame.minX - assigned.minX) > tol, maxX = abs(frame.maxX - assigned.maxX) > tol
    let minY = abs(frame.minY - assigned.minY) > tol, maxY = abs(frame.maxY - assigned.maxY) > tol
    if maxX && !minX {
      adjust(.vertical, windowIsSecond: false) { r in (frame.maxX - r.minX) / max(1, r.width - gap) }
    }
    if minX && !maxX {
      adjust(.vertical, windowIsSecond: true) { r in (frame.minX - gap - r.minX) / max(1, r.width - gap) }
    }
    if maxY && !minY {
      adjust(.horizontal, windowIsSecond: false) { r in (frame.maxY - r.minY) / max(1, r.height - gap) }
    }
    if minY && !maxY {
      adjust(.horizontal, windowIsSecond: true) { r in (frame.minY - gap - r.minY) / max(1, r.height - gap) }
    }
    return result
  }

  // MARK: Helpers

  static func clamp(_ r: CGFloat) -> CGFloat { min(0.9, max(0.1, r)) }

  private func settingRatio(at path: [Bool], _ ratio: CGFloat) -> Node {
    replacing(at: path) { node in
      guard case .split(let axis, _, let a, let b) = node else { return node }
      return .split(axis, ratio: ratio, first: a, second: b)
    }
  }

  private func replacing(at path: [Bool], _ transform: (Node) -> Node) -> Node {
    guard let head = path.first else { return transform(self) }
    guard case .split(let axis, let ratio, let a, let b) = self else { return self }
    let rest = Array(path.dropFirst())
    return head
      ? .split(axis, ratio: ratio, first: a, second: b.replacing(at: rest, transform))
      : .split(axis, ratio: ratio, first: a.replacing(at: rest, transform), second: b)
  }

  private func shallowestLeafPath() -> [Bool] {
    var queue: [(Node, [Bool])] = [(self, [])]
    while !queue.isEmpty {
      let (node, p) = queue.removeFirst()
      switch node {
      case .leaf: return p
      case .split(_, _, let a, let b):
        queue.append((a, p + [false]))
        queue.append((b, p + [true]))
      }
    }
    return []
  }

  private func tileRect(at path: [Bool], in rect: CGRect, gap: CGFloat) -> CGRect {
    var node = self
    var current = rect
    for second in path {
      guard case .split(let axis, let ratio, let a, let b) = node else { break }
      let (r1, r2) = Node.subdivide(current, axis: axis, ratio: ratio, gap: gap)
      current = second ? r2 : r1
      node = second ? b : a
    }
    return current
  }
}

// MARK: - Neighbor lookup

/// The closest tile from `w` in `direction`, using tile frames.
func neighbor(of w: WindowID, _ direction: Direction, frames: [WindowID: CGRect]) -> WindowID? {
  guard let me = frames[w] else { return nil }
  var best: (WindowID, CGFloat)?
  for (other, r) in frames where other != w {
    let overlaps: Bool
    let distance: CGFloat
    switch direction {
    case .west:
      overlaps = r.maxY > me.minY && r.minY < me.maxY && r.maxX <= me.minX + 1
      distance = me.minX - r.maxX
    case .east:
      overlaps = r.maxY > me.minY && r.minY < me.maxY && r.minX >= me.maxX - 1
      distance = r.minX - me.maxX
    case .north:
      overlaps = r.maxX > me.minX && r.minX < me.maxX && r.maxY <= me.minY + 1
      distance = me.minY - r.maxY
    case .south:
      overlaps = r.maxX > me.minX && r.minX < me.maxX && r.minY >= me.maxY - 1
      distance = r.minY - me.maxY
    }
    guard overlaps else { continue }
    if best == nil || distance < best!.1 { best = (other, distance) }
  }
  return best?.0
}
