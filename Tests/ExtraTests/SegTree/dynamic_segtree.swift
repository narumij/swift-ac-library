// 試作: 動的セグメント木（Dynamic Segment Tree）
// 添字範囲 [lo, hi) を広く取り、触れた位置のノードだけを生成する。
// 未生成の部分木はすべて e とみなす。
//
// 使い勝手はAtCoder本体のSegTreeに揃えている。
// - SegTree と同じイニシャライザ（ラベルなしの範囲は「値の列」の意味）は添字 0..<n を扱う
// - init(n) もノードは遅延生成なので、0..<10^18 のような広い範囲もそのまま扱える
// - 0 以外から始まる添字範囲用の init(indices:) は internal（公開は保留）
//
// 課題メモ
// - 操作プロトコルは本体のSegTreeOperator/SegTreeOperationと同じ形。取り込む場合は本体の定義へ寄せる
// - 再帰実装。深さは log2(hi - lo) 程度（Int範囲いっぱいでも64段）
// - hi - lo が Int に収まらない範囲（Int.min..<Int.max 等）は扱わない
// - get は SegTree の O(1) と異なり O(log n)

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

// MARK: -

@frozen
public struct DynamicSegTree<_S_op_e_>: ~Copyable
where _S_op_e_: SegTreeOperator {

  public typealias O = _S_op_e_
  public typealias S = O.S

  /// 子ノードがないことを表す番号
  @usableFromInline static var null: Int { -1 }

  @usableFromInline let lo: Int
  @usableFromInline let hi: Int

  // ノードプール（SoA）。0番が根
  @usableFromInline var left: UnsafeMutablePointer<Int>
  @usableFromInline var right: UnsafeMutablePointer<Int>
  @usableFromInline var value: UnsafeMutablePointer<S>
  @usableFromInline var count: Int
  @usableFromInline var capacity: Int

  deinit {
    left.deallocate()
    right.deallocate()
    value.deinitialize(count: count)
    value.deallocate()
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

  /// 添字 `0..<n`。全要素 e
  @inlinable
  public init(_ n: Int) {
    assert(n >= 0)
    self.init(indices: 0..<n)
  }

  /// 添字 `0..<v.count`。`v` で初期化
  @inlinable
  public init(_ v: [S]) {
    self.init(_count: v.count)
    v.withUnsafeBufferPointer { v in
      initialize { v[$0] }
    }
  }

  @inlinable
  public init<C>(_ v: C) where C: Collection, C.Element == S {
    self.init(Array(v))
  }

  /// SegTreeと同じく、範囲を「値の列」として扱う
  @inlinable
  public init<R>(_ range: __owned R)
  where R: RangeExpression, R: Collection, R.Element == S, S: Comparable {
    assert(range is Range<S> || range is ClosedRange<S>)
    self.init(Array(range))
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

  /// 添字範囲 `indices`。全要素 e で、ノードは set したときに生成する
  /// 公開は保留中（0以外から始まる添字範囲が要るかは未決）
  @inlinable
  internal init(indices: Range<Int>, reservingCapacity reserve: Int = 16) {
    lo = indices.lowerBound
    hi = indices.upperBound
    assert(hi.subtractingReportingOverflow(lo).overflow == false)
    capacity = Swift.max(1, reserve)
    count = 0
    left = .allocate(capacity: capacity)
    right = .allocate(capacity: capacity)
    value = .allocate(capacity: capacity)
    _ = makeNode()
  }

  /// 扱う添字範囲
  @inlinable
  public var indices: Range<Int> { lo..<hi }

  /// 生成済みノード数
  @inlinable
  public var nodeCount: Int { count }
}

// MARK: - 操作（SegTreeと共通）

extension DynamicSegTree {

  @inlinable
  public mutating func set(_ p: Int, _ x: S) {
    assert(lo <= p && p < hi)
    _set(0, lo, hi, p, x)
  }

  /// O(log n)
  @inlinable
  public func get(_ p: Int) -> S {
    assert(lo <= p && p < hi)
    var node = 0
    var (nl, nr) = (lo, hi)
    while nr &- nl > 1 {
      let mid = nl &+ (nr &- nl) >> 1
      if p < mid {
        node = left[node]
        nr = mid
      } else {
        node = right[node]
        nl = mid
      }
      if node == Self.null { return e() }
    }
    return value[node]
  }

  @inlinable
  public func prod(_ l: Int, _ r: Int) -> S {
    assert(lo <= l && l <= r && r <= hi)
    if l == r { return e() }
    return _prod(0, lo, hi, l, r)
  }

  @inlinable
  public func all_prod() -> S { value[0] }

  @inlinable
  public func max_right(_ l: Int, _ f: (S) -> Bool) -> Int {
    assert(lo <= l && l <= hi)
    assert(f(e()))
    if l == hi { return hi }
    var sm = e()
    return _max_right(0, lo, hi, l, f, &sm) ?? hi
  }

  @inlinable
  public func min_left(_ r: Int, _ f: (S) -> Bool) -> Int {
    assert(lo <= r && r <= hi)
    assert(f(e()))
    if r == lo { return lo }
    var sm = e()
    return _min_left(0, lo, hi, r, f, &sm) ?? lo
  }
}

// MARK: - 内部

extension DynamicSegTree {

  /// 添字 `0..<count` の木を、ノードを必要分だけ確保して用意する（根のみ生成済み）
  @inlinable
  internal init(_count count: Int) {
    assert(count >= 0)
    // 完全に構築したときのノード数は 2 * count - 1
    self.init(indices: 0..<count, reservingCapacity: 2 &* count)
  }

  /// 添字範囲全体を f で初期化する。init(_count:) 直後に呼ぶ
  @inlinable
  mutating func initialize(_ f: (Int) -> S) {
    if lo == hi { return }
    _build(0, lo, hi, f)
  }

  @inlinable
  mutating func _build(_ node: Int, _ nl: Int, _ nr: Int, _ f: (Int) -> S) {
    if nr &- nl == 1 {
      value[node] = f(nl)
      return
    }
    let mid = nl &+ (nr &- nl) >> 1
    let l = makeNode()
    left[node] = l
    _build(l, nl, mid, f)
    let r = makeNode()
    right[node] = r
    _build(r, mid, nr, f)
    value[node] = op(value[l], value[r])
  }

  @inlinable
  mutating func makeNode() -> Int {
    if count == capacity { grow() }
    let id = count
    (left + id).initialize(to: Self.null)
    (right + id).initialize(to: Self.null)
    (value + id).initialize(to: e())
    count &+= 1
    return id
  }

  @inlinable
  mutating func grow() {
    let newCapacity = capacity &* 2
    let l = UnsafeMutablePointer<Int>.allocate(capacity: newCapacity)
    let r = UnsafeMutablePointer<Int>.allocate(capacity: newCapacity)
    let v = UnsafeMutablePointer<S>.allocate(capacity: newCapacity)
    l.moveInitialize(from: left, count: count)
    r.moveInitialize(from: right, count: count)
    v.moveInitialize(from: value, count: count)
    left.deallocate()
    right.deallocate()
    value.deallocate()
    (left, right, value, capacity) = (l, r, v, newCapacity)
  }

  @inlinable
  func valueOf(_ node: Int) -> S {
    node == Self.null ? e() : value[node]
  }

  @inlinable
  mutating func _set(_ node: Int, _ nl: Int, _ nr: Int, _ p: Int, _ x: S) {
    if nr &- nl == 1 {
      value[node] = x
      return
    }
    let mid = nl &+ (nr &- nl) >> 1
    if p < mid {
      if left[node] == Self.null {
        let c = makeNode()
        left[node] = c
      }
      _set(left[node], nl, mid, p, x)
    } else {
      if right[node] == Self.null {
        let c = makeNode()
        right[node] = c
      }
      _set(right[node], mid, nr, p, x)
    }
    value[node] = op(valueOf(left[node]), valueOf(right[node]))
  }

  @inlinable
  func _prod(_ node: Int, _ nl: Int, _ nr: Int, _ l: Int, _ r: Int) -> S {
    if node == Self.null || r <= nl || nr <= l { return e() }
    if l <= nl && nr <= r { return value[node] }
    let mid = nl &+ (nr &- nl) >> 1
    return op(
      _prod(left[node], nl, mid, l, r),
      _prod(right[node], mid, nr, l, r))
  }

  /// 失敗位置を返す。区間内で失敗しなければnil（smは更新済み）
  @inlinable
  func _max_right(
    _ node: Int, _ nl: Int, _ nr: Int, _ l: Int,
    _ f: (S) -> Bool, _ sm: inout S
  ) -> Int? {
    // 未生成ノードは e なので sm は変わらず、f(sm) は真のまま
    if node == Self.null || nr <= l { return nil }
    if l <= nl {
      let t = op(sm, value[node])
      if f(t) {
        sm = t
        return nil
      }
      if nr &- nl == 1 { return nl }
    }
    let mid = nl &+ (nr &- nl) >> 1
    if let x = _max_right(left[node], nl, mid, l, f, &sm) { return x }
    return _max_right(right[node], mid, nr, l, f, &sm)
  }

  /// 失敗位置の右端を返す。区間内で失敗しなければnil（smは更新済み）
  @inlinable
  func _min_left(
    _ node: Int, _ nl: Int, _ nr: Int, _ r: Int,
    _ f: (S) -> Bool, _ sm: inout S
  ) -> Int? {
    if node == Self.null || r <= nl { return nil }
    if nr <= r {
      let t = op(value[node], sm)
      if f(t) {
        sm = t
        return nil
      }
      if nr &- nl == 1 { return nr }
    }
    let mid = nl &+ (nr &- nl) >> 1
    if let x = _min_left(right[node], mid, nr, r, f, &sm) { return x }
    return _min_left(left[node], nl, mid, r, f, &sm)
  }
}

// MARK: - 複製

extension DynamicSegTree {

  @inlinable
  internal init(other: borrowing Self) {
    lo = other.lo
    hi = other.hi
    count = other.count
    capacity = other.capacity
    left = .allocate(capacity: capacity)
    right = .allocate(capacity: capacity)
    value = .allocate(capacity: capacity)
    left.initialize(from: other.left, count: count)
    right.initialize(from: other.right, count: count)
    value.initialize(from: other.value, count: count)
  }

  @inlinable
  public func clone() -> Self {
    return .init(other: self)
  }
}

extension DynamicSegTree: @unchecked Sendable {}
