// 試作: 動的セグメント木（コピペ用）
// 木の形は seg_lib (MIT OR Apache-2.0) の DynamicSegmentTree を参考にした
//   https://docs.rs/seg_lib/latest/src/seg_lib/dynamic.rs.html
// - 各ノードは (index, element) を1組と、部分木全体の積 combined を持つ
// - 区間の半分割りはセグ木と同じ。加えて「左部分木の添字 < 自分の添字 < 右部分木の添字」を保つ
// - ノード数は set された相異なる位置の数だけ
// - ノードは |Bucket|Node|Node|... の塊に置き、塊は連結リスト。増設時に既存ノードは動かない
// - 子へのリンクは UnsafeMutablePointer<Node>?
// - max_right / min_left は経路を1回降り、後回しの部分木を stack から順に見る（O(log 幅)）

public protocol SegTreeOperator {
  associatedtype S
  static func op(_ x: S, _ y: S) -> S
  static var e: S { get }
}

public protocol SegTreeOperation: SegTreeOperator {
  associatedtype Op where Op == @Sendable (S, S) -> S
  static var op: Op { get }
  static var e: S { get }
}

extension SegTreeOperation {
  @inlinable @inline(__always)
  public static func op(_ x: S, _ y: S) -> S { (self.op as (S, S) -> S)(x, y) }
}

@frozen
public struct DynamicSegTree<_S_op_e_>: ~Copyable
where _S_op_e_: SegTreeOperator {

  public typealias O = _S_op_e_
  public typealias S = O.S

  @usableFromInline typealias NodePtr = UnsafeMutablePointer<Node>
  @usableFromInline typealias BucketPtr = UnsafeMutablePointer<Bucket>

  @frozen
  @usableFromInline
  struct Node: ~Copyable {
    @usableFromInline var left: NodePtr?
    @usableFromInline var right: NodePtr?
    @usableFromInline var index: Int
    @usableFromInline var element: S
    @usableFromInline var combined: S

    @inlinable
    init(index: Int, element: S) {
      self.left = nil
      self.right = nil
      self.index = index
      self.element = element
      self.combined = element
    }
  }

  /// 塊の先頭に置くヘッダ。直後（アライメント調整後）にノードが capacity 個並ぶ
  @frozen
  @usableFromInline
  struct Bucket: ~Copyable {
    @usableFromInline var next: BucketPtr?
    @usableFromInline let capacity: Int
    @usableFromInline var count: Int

    @inlinable
    init(capacity: Int) {
      self.next = nil
      self.capacity = capacity
      self.count = 0
    }
  }

  @usableFromInline static var stackCapacity: Int { 66 }

  @usableFromInline let lo: Int
  @usableFromInline let hi: Int

  @usableFromInline var root: NodePtr?
  @usableFromInline var head: BucketPtr?
  @usableFromInline var tail: BucketPtr?
  @usableFromInline var count: Int
  @usableFromInline let stack: UnsafeMutablePointer<NodePtr>

  deinit {
    var b = head
    while let h = b {
      b = h.pointee.next
      Self.destroyBucket(h)
    }
    stack.deallocate()
  }
}

// MARK: - バケット

extension DynamicSegTree {

  @inlinable
  static var nodeOffset: Int {
    let a = MemoryLayout<Node>.alignment
    return (MemoryLayout<Bucket>.stride &+ a &- 1) & ~(a &- 1)
  }

  @inlinable
  static func nodes(of b: BucketPtr) -> NodePtr {
    UnsafeMutableRawPointer(b).advanced(by: nodeOffset).assumingMemoryBound(to: Node.self)
  }

  @inlinable
  static func createBucket(capacity: Int) -> BucketPtr {
    let bytes = nodeOffset &+ MemoryLayout<Node>.stride &* capacity
    let alignment = Swift.max(MemoryLayout<Bucket>.alignment, MemoryLayout<Node>.alignment)
    let raw = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: alignment)
    let b = raw.bindMemory(to: Bucket.self, capacity: 1)
    b.initialize(to: Bucket(capacity: capacity))
    return b
  }

  @inlinable
  static func destroyBucket(_ b: BucketPtr) {
    nodes(of: b).deinitialize(count: b.pointee.count)
    b.deinitialize(count: 1)
    UnsafeMutableRawPointer(b).deallocate()
  }

  /// 塊 b の空きに1ノード置く（空きがあること）
  @inlinable
  static func place(_ b: BucketPtr, index: Int, element: S) -> NodePtr {
    let p = nodes(of: b) + b.pointee.count
    p.initialize(to: Node(index: index, element: element))
    b.pointee.count &+= 1
    return p
  }

  @inlinable
  mutating func makeNode(index: Int, element: S) -> NodePtr {
    if tail == nil || tail!.pointee.count == tail!.pointee.capacity {
      let b = Self.createBucket(capacity: Swift.max(16, count))
      if let t = tail { t.pointee.next = b } else { head = b }
      tail = b
    }
    count &+= 1
    return Self.place(tail!, index: index, element: element)
  }
}

extension DynamicSegTree {

  @inlinable @inline(__always)
  func op(_ l: S, _ r: S) -> S { O.op(l, r) }

  @inlinable @inline(__always)
  func e() -> S { O.e }
}

// MARK: - イニシャライザ（SegTreeと共通）

extension DynamicSegTree {

  @inlinable
  public init() {
    self.init(0)
  }

  @inlinable
  public init(_ n: Int) {
    assert(n >= 0)
    self.init(indices: 0..<n)
  }

  @inlinable
  public init(_ v: [S]) {
    self.init(_count: v.count)
    v.withUnsafeBufferPointer { v in
      initialize { v[$0] }
    }
  }

  @inlinable
  public init<C>(_ v: C) where C: Collection, C.Element == S {
    self.init(_count: v.count)
    // f は添字の昇順に1回ずつ呼ばれるので、コピーせず先頭から順に読む
    var it = v.makeIterator()
    initialize { _ in it.next()! }
  }

  @inlinable
  public init<R>(_ range: __owned R)
  where R: RangeExpression, R: Collection, R.Element == S, S: Comparable {
    assert(range is Range<S> || range is ClosedRange<S>)
    self.init(_count: range.count)
    var it = range.makeIterator()
    initialize { _ in it.next()! }
  }

  @inlinable
  public init(_ N: Int, _ f: () -> S) {
    self.init(_count: N)
    initialize { _ in f() }
  }

  @inlinable
  public init(_ N: Int, _ f: (Int) -> S) {
    self.init(_count: N)
    initialize(f)
  }
}

// MARK: - イニシャライザ（動的セグ木固有）

extension DynamicSegTree {

  /// 添字範囲 `indices`。全要素 e。公開は保留中
  @inlinable
  internal init(indices: Range<Int>, reservingCapacity reserve: Int = 0) {
    lo = indices.lowerBound
    hi = indices.upperBound
    assert(hi.subtractingReportingOverflow(lo).overflow == false)
    root = nil
    count = 0
    // Swift 6.1 は init 内で mutating メソッドを呼べないため static 関数のみ使う
    let b: BucketPtr? = reserve > 0 ? Self.createBucket(capacity: reserve) : nil
    head = b
    tail = b
    stack = .allocate(capacity: Self.stackCapacity)
  }

  @inlinable
  public var indices: Range<Int> { lo..<hi }

  @inlinable
  public var nodeCount: Int { count }
}

// MARK: - 操作（SegTreeと共通）

extension DynamicSegTree {

  @inlinable
  public mutating func set(_ p: Int, _ x: S) {
    assert(lo <= p && p < hi)
    guard var ptr = root else {
      root = makeNode(index: p, element: x)
      return
    }
    var i = p
    var x = x
    var depth = 0
    var (nl, nr) = (lo, hi)
    while true {
      stack[depth] = ptr
      depth &+= 1
      if ptr.pointee.index == i {
        ptr.pointee.element = x
        break
      }
      let mid = nl &+ (nr &- nl) >> 1
      if i < mid {
        if i > ptr.pointee.index {
          swap(&i, &ptr.pointee.index)
          swap(&x, &ptr.pointee.element)
        }
        if let c = ptr.pointee.left {
          ptr = c
          nr = mid
        } else {
          let n = makeNode(index: i, element: x)
          ptr.pointee.left = n
          break
        }
      } else {
        if i < ptr.pointee.index {
          swap(&i, &ptr.pointee.index)
          swap(&x, &ptr.pointee.element)
        }
        if let c = ptr.pointee.right {
          ptr = c
          nl = mid
        } else {
          let n = makeNode(index: i, element: x)
          ptr.pointee.right = n
          break
        }
      }
    }
    while depth > 0 {
      depth &-= 1
      update(stack[depth])
    }
  }

  @inlinable
  public func get(_ p: Int) -> S {
    assert(lo <= p && p < hi)
    var ptr = root
    var (nl, nr) = (lo, hi)
    while let n = ptr {
      if n.pointee.index == p { return n.pointee.element }
      let mid = nl &+ (nr &- nl) >> 1
      if p < mid {
        ptr = n.pointee.left
        nr = mid
      } else {
        ptr = n.pointee.right
        nl = mid
      }
    }
    return e()
  }

  @inlinable
  public func prod(_ l: Int, _ r: Int) -> S {
    assert(lo <= l && l <= r && r <= hi)
    guard l < r, var ptr = root else { return e() }
    var pre = e()
    var suf = e()
    var (nl, nr) = (lo, hi)
    while true {
      if l <= nl && nr <= r {
        return op(op(pre, ptr.pointee.combined), suf)
      }
      let index = ptr.pointee.index
      let inside = l <= index && index < r
      let mid = nl &+ (nr &- nl) >> 1
      let next: NodePtr?
      if r <= mid {
        if inside { suf = op(ptr.pointee.element, suf) }
        next = ptr.pointee.left
        nr = mid
      } else if mid <= l {
        if inside { pre = op(pre, ptr.pointee.element) }
        next = ptr.pointee.right
        nl = mid
      } else {
        break
      }
      guard let n = next else { return op(pre, suf) }
      ptr = n
    }
    let mid = nl &+ (nr &- nl) >> 1
    let index = ptr.pointee.index
    var acc = pre
    if let c = ptr.pointee.left { acc = op(acc, _prodFrom(c, nl, mid, l)) }
    if l <= index && index < r { acc = op(acc, ptr.pointee.element) }
    if let c = ptr.pointee.right { acc = op(acc, _prodUntil(c, mid, nr, r)) }
    return op(acc, suf)
  }

  @inlinable
  public func all_prod() -> S {
    root?.pointee.combined ?? e()
  }

  /// 添字の昇順に [l, …) の要素を見ていき、f が偽になる最初の位置を返す（なければ hi）
  @inlinable
  public func max_right(_ l: Int, _ f: (S) -> Bool) -> Int {
    assert(lo <= l && l <= hi)
    assert(f(e()))
    var acc = e()
    var depth = 0
    var ptr = root
    var (nl, nr) = (lo, hi)
    // l を含む経路を降りる。後回しにする（自分の要素と右部分木）ノードは stack に積む
    while let n = ptr {
      if l <= nl {
        if let p = _maxRightIn(n, &acc, f) { return p }
        break
      }
      let mid = nl &+ (nr &- nl) >> 1
      if l < mid {
        stack[depth] = n
        depth &+= 1
        ptr = n.pointee.left
        nr = mid
      } else {
        if n.pointee.index >= l {
          let v = op(acc, n.pointee.element)
          if !f(v) { return n.pointee.index }
          acc = v
        }
        ptr = n.pointee.right
        nl = mid
      }
    }
    while depth > 0 {
      depth &-= 1
      let n = stack[depth]
      if n.pointee.index >= l {
        let v = op(acc, n.pointee.element)
        if !f(v) { return n.pointee.index }
        acc = v
      }
      if let c = n.pointee.right, let p = _maxRightIn(c, &acc, f) { return p }
    }
    return hi
  }

  /// 添字の降順に […, r) の要素を見ていき、f が偽になる最初の位置 + 1 を返す（なければ lo）
  @inlinable
  public func min_left(_ r: Int, _ f: (S) -> Bool) -> Int {
    assert(lo <= r && r <= hi)
    assert(f(e()))
    var acc = e()
    var depth = 0
    var ptr = root
    var (nl, nr) = (lo, hi)
    // r の手前を通る経路を降りる。後回しにする（自分の要素と左部分木）ノードは stack に積む
    while let n = ptr {
      if nr <= r {
        if let p = _minLeftIn(n, &acc, f) { return p }
        break
      }
      let mid = nl &+ (nr &- nl) >> 1
      if mid < r {
        stack[depth] = n
        depth &+= 1
        ptr = n.pointee.right
        nl = mid
      } else {
        if n.pointee.index < r {
          let v = op(n.pointee.element, acc)
          if !f(v) { return n.pointee.index &+ 1 }
          acc = v
        }
        ptr = n.pointee.left
        nr = mid
      }
    }
    while depth > 0 {
      depth &-= 1
      let n = stack[depth]
      if n.pointee.index < r {
        let v = op(n.pointee.element, acc)
        if !f(v) { return n.pointee.index &+ 1 }
        acc = v
      }
      if let c = n.pointee.left, let p = _minLeftIn(c, &acc, f) { return p }
    }
    return lo
  }
}

// MARK: - 内部

extension DynamicSegTree {

  /// 部分木全体を acc の右に足す。f が偽になるならその位置を返す
  @inlinable
  func _maxRightIn(_ t: NodePtr, _ acc: inout S, _ f: (S) -> Bool) -> Int? {
    let whole = op(acc, t.pointee.combined)
    if f(whole) {
      acc = whole
      return nil
    }
    var ptr = t
    while true {
      if let c = ptr.pointee.left {
        let v = op(acc, c.pointee.combined)
        if !f(v) {
          ptr = c
          continue
        }
        acc = v
      }
      let v = op(acc, ptr.pointee.element)
      if !f(v) { return ptr.pointee.index }
      acc = v
      ptr = ptr.pointee.right!
    }
  }

  /// 部分木全体を acc の左に足す。f が偽になるならその位置 + 1 を返す
  @inlinable
  func _minLeftIn(_ t: NodePtr, _ acc: inout S, _ f: (S) -> Bool) -> Int? {
    let whole = op(t.pointee.combined, acc)
    if f(whole) {
      acc = whole
      return nil
    }
    var ptr = t
    while true {
      if let c = ptr.pointee.right {
        let v = op(c.pointee.combined, acc)
        if !f(v) {
          ptr = c
          continue
        }
        acc = v
      }
      let v = op(ptr.pointee.element, acc)
      if !f(v) { return ptr.pointee.index &+ 1 }
      acc = v
      ptr = ptr.pointee.left!
    }
  }

  @inlinable
  func _prodFrom(_ ptr: NodePtr?, _ nl: Int, _ nr: Int, _ l: Int) -> S {
    var a = e()
    var b = e()
    var ptr = ptr
    var (nl, nr) = (nl, nr)
    while let n = ptr {
      if l <= nl {
        a = op(a, n.pointee.combined)
        break
      }
      let mid = nl &+ (nr &- nl) >> 1
      let take = n.pointee.index >= l
      if l < mid {
        if let r = n.pointee.right { b = op(r.pointee.combined, b) }
        if take { b = op(n.pointee.element, b) }
        ptr = n.pointee.left
        nr = mid
      } else {
        if take { a = op(a, n.pointee.element) }
        ptr = n.pointee.right
        nl = mid
      }
    }
    return op(a, b)
  }

  @inlinable
  func _prodUntil(_ ptr: NodePtr?, _ nl: Int, _ nr: Int, _ r: Int) -> S {
    var a = e()
    var b = e()
    var ptr = ptr
    var (nl, nr) = (nl, nr)
    while let n = ptr {
      if nr <= r {
        b = op(n.pointee.combined, b)
        break
      }
      let mid = nl &+ (nr &- nl) >> 1
      let take = n.pointee.index < r
      if mid < r {
        if let l = n.pointee.left { a = op(a, l.pointee.combined) }
        if take { a = op(a, n.pointee.element) }
        ptr = n.pointee.right
        nl = mid
      } else {
        if take { b = op(n.pointee.element, b) }
        ptr = n.pointee.left
        nr = mid
      }
    }
    return op(a, b)
  }

  @inlinable
  func update(_ ptr: NodePtr) {
    var c = ptr.pointee.element
    if let l = ptr.pointee.left { c = op(l.pointee.combined, c) }
    if let r = ptr.pointee.right { c = op(c, r.pointee.combined) }
    ptr.pointee.combined = c
  }

  @inlinable
  internal init(_count count: Int) {
    assert(count >= 0)
    self.init(indices: 0..<count, reservingCapacity: count)
  }

  @inlinable
  mutating func initialize(_ f: (Int) -> S) {
    if lo == hi { return }
    root = _build(lo, hi, lo, hi, f)
  }

  /// 範囲 [nl, nr) の部分木に、添字 [cl, cr)（範囲内）をすべて置く
  ///
  /// 左部分木 → 自身 → 右部分木の順に作るので、f は添字の昇順に1回ずつ呼ばれる
  @inlinable
  mutating func _build(_ nl: Int, _ nr: Int, _ cl: Int, _ cr: Int, _ f: (Int) -> S) -> NodePtr? {
    if cl >= cr { return nil }
    let mid = nl &+ (nr &- nl) >> 1
    let index = cr > mid ? Swift.max(cl, mid) : cr &- 1
    let left = _build(nl, mid, cl, Swift.min(cr, mid, index), f)
    let ptr = makeNode(index: index, element: f(index))
    ptr.pointee.left = left
    ptr.pointee.right = _build(mid, nr, Swift.max(cl, mid, index &+ 1), cr, f)
    update(ptr)
    return ptr
  }
}

// MARK: - 複製

extension DynamicSegTree {

  /// src の部分木を塊 b に写し、写した根を返す
  @inlinable
  static func copyTree(_ src: NodePtr, into b: BucketPtr) -> NodePtr {
    let dst = place(b, index: src.pointee.index, element: src.pointee.element)
    dst.pointee.combined = src.pointee.combined
    if let l = src.pointee.left { dst.pointee.left = copyTree(l, into: b) }
    if let r = src.pointee.right { dst.pointee.right = copyTree(r, into: b) }
    return dst
  }

  @inlinable
  internal init(other: borrowing Self) {
    lo = other.lo
    hi = other.hi
    count = other.count
    stack = .allocate(capacity: Self.stackCapacity)
    if let r = other.root {
      let b = Self.createBucket(capacity: other.count)
      root = Self.copyTree(r, into: b)
      head = b
      tail = b
    } else {
      root = nil
      head = nil
      tail = nil
    }
  }

  @inlinable
  public func clone() -> Self {
    return .init(other: self)
  }
}

extension DynamicSegTree: @unchecked Sendable {}
