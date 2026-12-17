// 試作: 動的遅延セグメント木（コピペ用）
// 木の形は seg_lib (MIT OR Apache-2.0) の DynamicLazySegmentTree を参考にした
//   https://docs.rs/seg_lib/latest/src/seg_lib/dynamic_lazy.rs.html
// - 使い勝手は LazySegTree と同じ（op / e / mapping / composition / id）
// - 区間 [lo, hi) を半分ずつに割り、1区間に1ノード。子は遅延を伝播するときに作る
// - まだノードのない長さ k の区間の値は fill(k)。既定は e（LazySegTree(n) と同じく全部 e）
// - ノードは |Bucket|Node|Node|... の塊に置き、子へのリンクはポインタ
// - SegTreeOperation は dynamic_segtree.swift のものを使う

public protocol LazySegTreeOperator {
  associatedtype S
  associatedtype F

  static func op(_: S, _: S) -> S
  static var e: S { get }
  static func mapping(_: F, _: S) -> S
  static func composition(_: F, _: F) -> F
  static var id: F { get }
}

public protocol LazySegTreeOperation: LazySegTreeOperator & SegTreeOperation {
  associatedtype Mapping where Mapping == @Sendable (F, S) -> S
  associatedtype Composition where Composition == @Sendable (F, F) -> F

  static var op: (S, S) -> S { get }
  static var e: S { get }
  static var mapping: (F, S) -> S { get }
  static var composition: (F, F) -> F { get }
  static var id: F { get }
}

extension LazySegTreeOperation {
  @inlinable @inline(__always)
  public static func mapping(_ f: F, _ x: S) -> S { (self.mapping as (F, S) -> S)(f, x) }
  @inlinable @inline(__always)
  public static func composition(_ g: F, _ f: F) -> F { (self.composition as (F, F) -> F)(g, f) }
}

@frozen
public struct DynamicLazySegTree<_S_op_e_F_mapping_composition_id_>: ~Copyable
where _S_op_e_F_mapping_composition_id_: LazySegTreeOperator {

  public typealias O = _S_op_e_F_mapping_composition_id_
  public typealias S = O.S
  public typealias F = O.F

  @usableFromInline typealias NodePtr = UnsafeMutablePointer<Node>
  @usableFromInline typealias BucketPtr = UnsafeMutablePointer<Bucket>

  @frozen
  @usableFromInline
  struct Node: ~Copyable {
    @usableFromInline var left: NodePtr?
    @usableFromInline var right: NodePtr?
    @usableFromInline var value: S
    @usableFromInline var lazy: F

    @inlinable
    init(value: S) {
      self.left = nil
      self.right = nil
      self.value = value
      self.lazy = O.id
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

  /// 区間更新では共通の経路と左右の境界の経路を積むので、深さ（最大 64）の2倍
  @usableFromInline static var stackCapacity: Int { 130 }

  @usableFromInline let lo: Int
  @usableFromInline let hi: Int
  /// まだノードのない長さ k の区間の値。nil なら e
  @usableFromInline let fill: ((Int) -> S)?

  @usableFromInline var root: NodePtr?
  @usableFromInline var head: BucketPtr?
  @usableFromInline var tail: BucketPtr?
  @usableFromInline var count: Int
  @usableFromInline let stack: UnsafeMutablePointer<NodePtr>
  /// max_right / min_left で後回しにした部分木の区間
  @usableFromInline let stackL: UnsafeMutablePointer<Int>
  @usableFromInline let stackR: UnsafeMutablePointer<Int>

  deinit {
    var b = head
    while let h = b {
      b = h.pointee.next
      Self.destroyBucket(h)
    }
    stack.deallocate()
    stackL.deallocate()
    stackR.deallocate()
  }
}

// MARK: - バケット

extension DynamicLazySegTree {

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
  static func place(_ b: BucketPtr, value: S) -> NodePtr {
    let p = nodes(of: b) + b.pointee.count
    p.initialize(to: Node(value: value))
    b.pointee.count &+= 1
    return p
  }

  @inlinable
  mutating func makeNode(value: S) -> NodePtr {
    if tail == nil || tail!.pointee.count == tail!.pointee.capacity {
      let b = Self.createBucket(capacity: Swift.max(16, count))
      if let t = tail { t.pointee.next = b } else { head = b }
      tail = b
    }
    count &+= 1
    return Self.place(tail!, value: value)
  }
}

extension DynamicLazySegTree {

  @inlinable @inline(__always)
  func op(_ l: S, _ r: S) -> S { O.op(l, r) }

  @inlinable @inline(__always)
  func e() -> S { O.e }

  @inlinable @inline(__always)
  func mapping(_ f: F, _ x: S) -> S { O.mapping(f, x) }

  @inlinable @inline(__always)
  func composition(_ f: F, _ g: F) -> F { O.composition(f, g) }

  @inlinable @inline(__always)
  func id() -> F { O.id }

  @inlinable @inline(__always)
  func filled(_ k: Int) -> S { fill?(k) ?? O.e }
}

// MARK: - イニシャライザ（LazySegTreeと共通）

extension DynamicLazySegTree {

  @inlinable
  public init() {
    self.init(0)
  }

  @inlinable
  public init(_ n: Int) {
    assert(n >= 0)
    self.init(indices: 0..<n, fill: nil)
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

// MARK: - イニシャライザ（動的遅延セグ木固有）

extension DynamicLazySegTree {

  /// 添字の範囲を指定する。fill(k) はまだ触っていない長さ k の区間の値
  ///
  /// 例: 区間加算・区間和で S = (和, 長さ) なら `fill: { (0, $0) }` で全部 0 の列になる
  @inlinable
  internal init(indices: Range<Int>, fill: ((Int) -> S)?, reservingCapacity reserve: Int = 0) {
    lo = indices.lowerBound
    hi = indices.upperBound
    self.fill = fill
    root = nil
    count = 0
    // Swift 6.1 は init 内で mutating メソッドを呼べないため static 関数のみ使う
    if reserve > 0 {
      let b = Self.createBucket(capacity: reserve)
      head = b
      tail = b
    } else {
      head = nil
      tail = nil
    }
    stack = .allocate(capacity: Self.stackCapacity)
    stackL = .allocate(capacity: Self.stackCapacity)
    stackR = .allocate(capacity: Self.stackCapacity)
  }

  @inlinable
  public var indices: Range<Int> { lo..<hi }

  /// 確保したノード数
  @inlinable
  public var nodeCount: Int { count }
}

// MARK: - 操作（LazySegTreeと共通）

extension DynamicLazySegTree {

  @inlinable
  public mutating func set(_ p: Int, _ x: S) {
    assert(lo <= p && p < hi)
    var ptr = rootNode()
    var (nl, nr) = (lo, hi)
    var depth = 0
    while nr &- nl > 1 {
      let (lc, rc) = push(ptr, nl, nr)
      stack[depth] = ptr
      depth &+= 1
      let mid = nl &+ (nr &- nl) >> 1
      if p < mid {
        ptr = lc
        nr = mid
      } else {
        ptr = rc
        nl = mid
      }
    }
    ptr.pointee.value = x
    updateStack(depth)
  }

  @inlinable
  public mutating func get(_ p: Int) -> S {
    assert(lo <= p && p < hi)
    var ptr = rootNode()
    var (nl, nr) = (lo, hi)
    while nr &- nl > 1 {
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      if p < mid {
        ptr = lc
        nr = mid
      } else {
        ptr = rc
        nl = mid
      }
    }
    return ptr.pointee.value
  }

  @inlinable
  public mutating func prod(_ l: Int, _ r: Int) -> S {
    assert(lo <= l && l <= r && r <= hi)
    if l == r { return e() }
    var ptr = rootNode()
    var (nl, nr) = (lo, hi)
    // 区間が片側に収まる間は1本で降り、分かれたところで左右の境界をそれぞれ降りる
    while true {
      if l <= nl && nr <= r { return ptr.pointee.value }
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      if r <= mid {
        ptr = lc
        nr = mid
      } else if mid <= l {
        ptr = rc
        nl = mid
      } else {
        return op(_prodFrom(lc, nl, mid, l), _prodUntil(rc, mid, nr, r))
      }
    }
  }

  @inlinable
  public func all_prod() -> S {
    if let root { return root.pointee.value }
    return lo < hi ? filled(hi &- lo) : e()
  }

  @inlinable
  public mutating func apply(_ p: Int, _ f: F) {
    assert(lo <= p && p < hi)
    var ptr = rootNode()
    var (nl, nr) = (lo, hi)
    var depth = 0
    while nr &- nl > 1 {
      let (lc, rc) = push(ptr, nl, nr)
      stack[depth] = ptr
      depth &+= 1
      let mid = nl &+ (nr &- nl) >> 1
      if p < mid {
        ptr = lc
        nr = mid
      } else {
        ptr = rc
        nl = mid
      }
    }
    ptr.pointee.value = mapping(f, ptr.pointee.value)
    updateStack(depth)
  }

  @inlinable
  public mutating func apply(_ l: Int, _ r: Int, _ f: F) {
    assert(lo <= l && l <= r && r <= hi)
    if l == r { return }
    var ptr = rootNode()
    var (nl, nr) = (lo, hi)
    var depth = 0
    // 通った部分的なノードはすべて stack に積み、最後に深い方から集約し直す
    while true {
      if l <= nl && nr <= r {
        allApply(ptr, f)
        break
      }
      let (lc, rc) = push(ptr, nl, nr)
      stack[depth] = ptr
      depth &+= 1
      let mid = nl &+ (nr &- nl) >> 1
      if r <= mid {
        ptr = lc
        nr = mid
        continue
      }
      if mid <= l {
        ptr = rc
        nl = mid
        continue
      }
      // 左の境界: [l, mid)
      var p = lc
      var (a, b) = (nl, mid)
      while true {
        if l <= a {
          allApply(p, f)
          break
        }
        let (pl, pr) = push(p, a, b)
        stack[depth] = p
        depth &+= 1
        let m = a &+ (b &- a) >> 1
        if l < m {
          allApply(pr, f)
          p = pl
          b = m
        } else {
          p = pr
          a = m
        }
      }
      // 右の境界: [mid, r)
      p = rc
      (a, b) = (mid, nr)
      while true {
        if b <= r {
          allApply(p, f)
          break
        }
        let (pl, pr) = push(p, a, b)
        stack[depth] = p
        depth &+= 1
        let m = a &+ (b &- a) >> 1
        if m < r {
          allApply(pl, f)
          p = pr
          a = m
        } else {
          p = pl
          b = m
        }
      }
      break
    }
    updateStack(depth)
  }

  /// 添字の昇順に [l, …) を見ていき、g が偽になる最初の位置を返す（なければ hi）
  @inlinable
  public mutating func max_right(_ l: Int, _ g: (S) -> Bool) -> Int {
    assert(lo <= l && l <= hi)
    assert(g(e()))
    if l == hi { return hi }
    var ptr = rootNode()
    var (nl, nr) = (lo, hi)
    var depth = 0
    // l から始まる部分木まで降りる。右の兄弟は後回しにして積む
    while l > nl {
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      if l < mid {
        stack[depth] = rc
        stackL[depth] = mid
        stackR[depth] = nr
        depth &+= 1
        ptr = lc
        nr = mid
      } else {
        ptr = rc
        nl = mid
      }
    }
    var acc = e()
    if let p = _maxRightIn(ptr, nl, nr, &acc, g) { return p }
    while depth > 0 {
      depth &-= 1
      if let p = _maxRightIn(stack[depth], stackL[depth], stackR[depth], &acc, g) { return p }
    }
    return hi
  }

  /// 添字の降順に […, r) を見ていき、g が偽になる最初の位置 + 1 を返す（なければ lo）
  @inlinable
  public mutating func min_left(_ r: Int, _ g: (S) -> Bool) -> Int {
    assert(lo <= r && r <= hi)
    assert(g(e()))
    if r == lo { return lo }
    var ptr = rootNode()
    var (nl, nr) = (lo, hi)
    var depth = 0
    // r で終わる部分木まで降りる。左の兄弟は後回しにして積む
    while r < nr {
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      if mid < r {
        stack[depth] = lc
        stackL[depth] = nl
        stackR[depth] = mid
        depth &+= 1
        ptr = rc
        nl = mid
      } else {
        ptr = lc
        nr = mid
      }
    }
    var acc = e()
    if let p = _minLeftIn(ptr, nl, nr, &acc, g) { return p }
    while depth > 0 {
      depth &-= 1
      if let p = _minLeftIn(stack[depth], stackL[depth], stackR[depth], &acc, g) { return p }
    }
    return lo
  }
}

// MARK: - 内部

extension DynamicLazySegTree {

  @inlinable
  mutating func rootNode() -> NodePtr {
    if let root { return root }
    let p = makeNode(value: filled(hi &- lo))
    root = p
    return p
  }

  @inlinable
  func allApply(_ p: NodePtr, _ f: F) {
    p.pointee.value = mapping(f, p.pointee.value)
    p.pointee.lazy = composition(f, p.pointee.lazy)
  }

  /// 長さ 2 以上の区間 [nl, nr) のノードの遅延を子へ流す。子がなければ fill で作る
  @inlinable
  mutating func push(_ p: NodePtr, _ nl: Int, _ nr: Int) -> (NodePtr, NodePtr) {
    let mid = nl &+ (nr &- nl) >> 1
    let lc: NodePtr
    if let c = p.pointee.left {
      lc = c
    } else {
      lc = makeNode(value: filled(mid &- nl))
      p.pointee.left = lc
    }
    let rc: NodePtr
    if let c = p.pointee.right {
      rc = c
    } else {
      rc = makeNode(value: filled(nr &- mid))
      p.pointee.right = rc
    }
    let f = p.pointee.lazy
    allApply(lc, f)
    allApply(rc, f)
    p.pointee.lazy = id()
    return (lc, rc)
  }

  /// push 済みのノードの値を子から集約し直す
  @inlinable
  func update(_ p: NodePtr) {
    guard let l = p.pointee.left, let r = p.pointee.right else { return }
    p.pointee.value = op(l.pointee.value, r.pointee.value)
  }

  @inlinable
  func updateStack(_ depth: Int) {
    var depth = depth
    while depth > 0 {
      depth &-= 1
      update(stack[depth])
    }
  }

  /// 部分木 [nl, nr) のうち [l, nr) の積
  @inlinable
  mutating func _prodFrom(_ p: NodePtr, _ nl: Int, _ nr: Int, _ l: Int) -> S {
    var b = e()
    var ptr = p
    var (nl, nr) = (nl, nr)
    while l > nl {
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      if l < mid {
        b = op(rc.pointee.value, b)
        ptr = lc
        nr = mid
      } else {
        ptr = rc
        nl = mid
      }
    }
    return op(ptr.pointee.value, b)
  }

  /// 部分木 [nl, nr) のうち [nl, r) の積
  @inlinable
  mutating func _prodUntil(_ p: NodePtr, _ nl: Int, _ nr: Int, _ r: Int) -> S {
    var a = e()
    var ptr = p
    var (nl, nr) = (nl, nr)
    while r < nr {
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      if mid < r {
        a = op(a, lc.pointee.value)
        ptr = rc
        nl = mid
      } else {
        ptr = lc
        nr = mid
      }
    }
    return op(a, ptr.pointee.value)
  }

  /// 部分木 [nl, nr) 全体を acc の右に足す。g が偽になるならその位置を返す
  @inlinable
  mutating func _maxRightIn(
    _ t: NodePtr, _ nl: Int, _ nr: Int, _ acc: inout S, _ g: (S) -> Bool
  ) -> Int? {
    let whole = op(acc, t.pointee.value)
    if g(whole) {
      acc = whole
      return nil
    }
    var ptr = t
    var (nl, nr) = (nl, nr)
    while nr &- nl > 1 {
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      let v = op(acc, lc.pointee.value)
      if g(v) {
        acc = v
        ptr = rc
        nl = mid
      } else {
        ptr = lc
        nr = mid
      }
    }
    return nl
  }

  /// 部分木 [nl, nr) 全体を acc の左に足す。g が偽になるならその位置 + 1 を返す
  @inlinable
  mutating func _minLeftIn(
    _ t: NodePtr, _ nl: Int, _ nr: Int, _ acc: inout S, _ g: (S) -> Bool
  ) -> Int? {
    let whole = op(t.pointee.value, acc)
    if g(whole) {
      acc = whole
      return nil
    }
    var ptr = t
    var (nl, nr) = (nl, nr)
    while nr &- nl > 1 {
      let (lc, rc) = push(ptr, nl, nr)
      let mid = nl &+ (nr &- nl) >> 1
      let v = op(rc.pointee.value, acc)
      if g(v) {
        acc = v
        ptr = lc
        nr = mid
      } else {
        ptr = rc
        nl = mid
      }
    }
    return nr
  }

  @inlinable
  internal init(_count count: Int) {
    assert(count >= 0)
    // 完全に作ると 2n - 1 ノード
    self.init(indices: 0..<count, fill: nil, reservingCapacity: Swift.max(0, 2 &* count &- 1))
  }

  /// f は添字の昇順に1回ずつ呼ばれる
  @inlinable
  mutating func initialize(_ f: (Int) -> S) {
    if lo == hi { return }
    root = _build(lo, hi, f)
  }

  @inlinable
  mutating func _build(_ nl: Int, _ nr: Int, _ f: (Int) -> S) -> NodePtr {
    if nr &- nl == 1 { return makeNode(value: f(nl)) }
    let mid = nl &+ (nr &- nl) >> 1
    let l = _build(nl, mid, f)
    let r = _build(mid, nr, f)
    let p = makeNode(value: op(l.pointee.value, r.pointee.value))
    p.pointee.left = l
    p.pointee.right = r
    return p
  }
}

// MARK: - 複製

extension DynamicLazySegTree {

  /// src の部分木を塊 b に写し、写した根を返す
  @inlinable
  static func copyTree(_ src: NodePtr, into b: BucketPtr) -> NodePtr {
    let dst = place(b, value: src.pointee.value)
    dst.pointee.lazy = src.pointee.lazy
    if let l = src.pointee.left { dst.pointee.left = copyTree(l, into: b) }
    if let r = src.pointee.right { dst.pointee.right = copyTree(r, into: b) }
    return dst
  }

  @inlinable
  internal init(other: borrowing Self) {
    lo = other.lo
    hi = other.hi
    fill = other.fill
    count = other.count
    stack = .allocate(capacity: Self.stackCapacity)
    stackL = .allocate(capacity: Self.stackCapacity)
    stackR = .allocate(capacity: Self.stackCapacity)
    if let r = other.root {
      let b = Self.createBucket(capacity: Swift.max(16, other.count))
      head = b
      tail = b
      root = Self.copyTree(r, into: b)
    } else {
      head = nil
      tail = nil
      root = nil
    }
  }

  @inlinable
  public func clone() -> Self {
    return .init(other: self)
  }
}

extension DynamicLazySegTree: @unchecked Sendable {}
