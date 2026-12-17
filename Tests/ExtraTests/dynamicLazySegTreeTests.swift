import Testing

/// 区間アフィン・区間和（S = (和, 長さ)、F = (a, b) で x -> a x + b）
private enum AffineSum: LazySegTreeOperator {
  static let m = 1_000_003
  struct S: Equatable {
    var sum: Int
    var len: Int
  }
  struct F {
    var a: Int
    var b: Int
  }
  static func op(_ x: S, _ y: S) -> S { S(sum: (x.sum + y.sum) % m, len: x.len + y.len) }
  static var e: S { S(sum: 0, len: 0) }
  static func mapping(_ f: F, _ x: S) -> S {
    S(sum: (f.a * x.sum + f.b * (x.len % m)) % m, len: x.len)
  }
  // f の後に g を作用させる
  static func composition(_ g: F, _ f: F) -> F { F(a: g.a * f.a % m, b: (g.a * f.b + g.b) % m) }
  static var id: F { F(a: 1, b: 0) }
}

/// 区間加算・区間和（mod なし。S = (和, 長さ)）
private enum AddSum: LazySegTreeOperator {
  struct S: Equatable {
    var sum: Int
    var len: Int
  }
  static func op(_ x: S, _ y: S) -> S { S(sum: x.sum + y.sum, len: x.len + y.len) }
  static var e: S { S(sum: 0, len: 0) }
  static func mapping(_ c: Int, _ x: S) -> S { S(sum: x.sum + c * x.len, len: x.len) }
  static func composition(_ g: Int, _ f: Int) -> Int { g + f }
  static var id: Int { 0 }
}

/// 非可換な演算（文字列の連結）に、全文字を k 文字ずらす作用
private enum ShiftConcat: LazySegTreeOperator {
  static func op(_ x: String, _ y: String) -> String { x + y }
  static var e: String { "" }
  static func mapping(_ k: Int, _ s: String) -> String {
    String(String.UnicodeScalarView(s.unicodeScalars.map { UnicodeScalar(97 + ($0.value - 97 + UInt32(k)) % 26)! }))
  }
  static func composition(_ g: Int, _ f: Int) -> Int { (g + f) % 26 }
  static var id: Int { 0 }
}

/// クロージャ版の操作定義（区間加算・区間最小）
private enum AddMin: LazySegTreeOperation {
  static let op: @Sendable (Int, Int) -> Int = { Swift.min($0, $1) }
  static let e: Int = .max
  static let mapping: @Sendable (Int, Int) -> Int = { $1 == .max ? .max : $0 + $1 }
  static let composition: @Sendable (Int, Int) -> Int = { $0 + $1 }
  static let id: Int = 0
}

/// 決定的な疑似乱数
private struct LCG {
  var state: UInt64
  mutating func next(_ n: Int) -> Int {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Int((state >> 33) % UInt64(n))
  }
}

@Suite(.tags(.swiftSpecific))
final class extraDynamicLazySegTreeTests {

  @Test
  func testEmpty() throws {
    var seg = DynamicLazySegTree<AffineSum>()
    #expect(seg.indices == 0..<0)
    #expect(seg.all_prod() == AffineSum.e)
    #expect(seg.prod(0, 0) == AffineSum.e)
    #expect(seg.max_right(0, { _ in true }) == 0)
    #expect(seg.min_left(0, { _ in true }) == 0)
  }

  @Test
  func testUnsetIsIdentityLikeLazySegTree() throws {
    // LazySegTree(n) と同じく、触っていない位置は e。長さ 0 なので加算も効かない
    var seg = DynamicLazySegTree<AffineSum>(10)
    seg.apply(0, 10, .init(a: 1, b: 5))
    #expect(seg.all_prod() == AffineSum.S(sum: 0, len: 0))
    seg.set(3, .init(sum: 7, len: 1))
    seg.apply(0, 10, .init(a: 2, b: 1))
    #expect(seg.prod(0, 10) == AffineSum.S(sum: 15, len: 1))
    #expect(seg.get(4) == AffineSum.e)
  }

  @Test
  func testInitFromValues() throws {
    let values = (0..<13).map { AffineSum.S(sum: $0 * 3 + 1, len: 1) }
    var fromArray = DynamicLazySegTree<AffineSum>(values)
    var fromLazy = DynamicLazySegTree<AffineSum>(values.lazy.map { $0 })
    var next = 0
    var fromClosure = DynamicLazySegTree<AffineSum>(values.count) { () -> AffineSum.S in
      defer { next += 1 }
      return values[next]
    }
    for l in 0...values.count {
      for r in l...values.count {
        let want = values[l..<r].reduce(AffineSum.e, AffineSum.op)
        #expect(fromArray.prod(l, r) == want)
        #expect(fromLazy.prod(l, r) == want)
        #expect(fromClosure.prod(l, r) == want)
      }
    }
    // 完全に作った木は 2n - 1 ノード
    #expect(fromArray.nodeCount == 2 * values.count - 1)
  }

  @Test
  func testAffineSumAgainstNaive() throws {
    var rng = LCG(state: 314)
    for (lo, hi) in [(0, 1), (0, 2), (0, 7), (-5, 11), (0, 64)] {
      let n = hi - lo
      var seg = DynamicLazySegTree<AffineSum>(indices: lo..<hi, fill: { .init(sum: 0, len: $0) })
      var naive = [Int](repeating: 0, count: n)
      let m = AffineSum.m
      for _ in 0..<300 {
        let l = rng.next(n + 1)
        let r = l + rng.next(n - l + 1)
        switch rng.next(4) {
        case 0:
          let f = AffineSum.F(a: rng.next(m), b: rng.next(m))
          seg.apply(lo + l, lo + r, f)
          for i in l..<r { naive[i] = (f.a * naive[i] + f.b) % m }
        case 1:
          let p = rng.next(n)
          let f = AffineSum.F(a: rng.next(m), b: rng.next(m))
          seg.apply(lo + p, f)
          naive[p] = (f.a * naive[p] + f.b) % m
        case 2:
          let p = rng.next(n)
          let x = rng.next(m)
          seg.set(lo + p, .init(sum: x, len: 1))
          naive[p] = x
        default:
          let p = rng.next(n)
          #expect(seg.get(lo + p) == AffineSum.S(sum: naive[p], len: 1))
        }
        let want = naive[l..<r].reduce(0) { ($0 + $1) % m }
        #expect(seg.prod(lo + l, lo + r) == AffineSum.S(sum: want, len: r - l))
        #expect(seg.all_prod() == AffineSum.S(sum: naive.reduce(0) { ($0 + $1) % m }, len: n))
      }
    }
  }

  @Test
  func testHugeRangeWithFill() throws {
    // 10^12 規模の範囲に区間加算（a = 1）だけを行い、加算の重なりから和を求めて突き合わせる
    let lo = -1_000_000_000_000
    let hi = 1_000_000_000_000
    let m = AffineSum.m
    var rng = LCG(state: 2718)
    var seg = DynamicLazySegTree<AffineSum>(indices: lo..<hi, fill: { .init(sum: 0, len: $0) })
    var ops: [(Int, Int, Int)] = []
    func naiveSum(_ l: Int, _ r: Int) -> Int {
      ops.reduce(0) { acc, op in
        let overlap = Swift.max(0, Swift.min(r, op.1) - Swift.max(l, op.0))
        return (acc + overlap % m * op.2) % m
      }
    }
    func point() -> Int { lo + rng.next(hi - lo + 1) }
    for _ in 0..<200 {
      var (l, r) = (point(), point())
      if l > r { swap(&l, &r) }
      let c = rng.next(m)
      seg.apply(l, r, .init(a: 1, b: c))
      ops.append((l, r, c))
      var (ql, qr) = (point(), point())
      if ql > qr { swap(&ql, &qr) }
      #expect(seg.prod(ql, qr) == AffineSum.S(sum: naiveSum(ql, qr), len: qr - ql))
      #expect(seg.all_prod() == AffineSum.S(sum: naiveSum(lo, hi), len: hi - lo))
    }
  }

  @Test
  func testNonCommutativeAgainstNaive() throws {
    // 連結の順序と、作用が子へ正しく流れるかを文字列で確かめる
    var rng = LCG(state: 1618)
    for n in [1, 2, 3, 8, 21] {
      let initial = (0..<n).map { _ in String(UnicodeScalar(97 + rng.next(26))!) }
      var seg = DynamicLazySegTree<ShiftConcat>(initial)
      var naive = initial
      for _ in 0..<200 {
        let l = rng.next(n + 1)
        let r = l + rng.next(n - l + 1)
        switch rng.next(3) {
        case 0:
          let k = rng.next(26)
          seg.apply(l, r, k)
          for i in l..<r { naive[i] = ShiftConcat.mapping(k, naive[i]) }
        case 1:
          let p = rng.next(n)
          let s = String(UnicodeScalar(97 + rng.next(26))!)
          seg.set(p, s)
          naive[p] = s
        default:
          let p = rng.next(n)
          let k = rng.next(26)
          seg.apply(p, k)
          naive[p] = ShiftConcat.mapping(k, naive[p])
        }
        #expect(seg.prod(l, r) == naive[l..<r].joined())
        #expect(seg.all_prod() == naive.joined())
      }
    }
  }

  @Test
  func testMaxRightMinLeftAgainstNaive() throws {
    // 文字列中の 'z' の個数が k 以下か（単調）で判定する
    var rng = LCG(state: 4242)
    for n in [1, 2, 5, 16, 30] {
      let initial = (0..<n).map { _ in String(UnicodeScalar(97 + rng.next(26))!) }
      var seg = DynamicLazySegTree<ShiftConcat>(initial)
      var naive = initial
      func zs(_ s: some Sequence<String>) -> Int { s.joined().filter { $0 == "z" }.count }
      for _ in 0..<100 {
        let l = rng.next(n + 1)
        let r = l + rng.next(n - l + 1)
        let k = rng.next(26)
        seg.apply(l, r, k)
        for i in l..<r { naive[i] = ShiftConcat.mapping(k, naive[i]) }
        let limit = rng.next(4)
        let g: (String) -> Bool = { $0.filter { $0 == "z" }.count <= limit }
        for x in 0...n {
          var right = x
          while right < n, zs(naive[x...right]) <= limit { right += 1 }
          #expect(seg.max_right(x, g) == right)
          var left = x
          while left > 0, zs(naive[(left - 1)..<x]) <= limit { left -= 1 }
          #expect(seg.min_left(x, g) == left)
        }
      }
    }
  }

  @Test
  func testMaxRightOnHugeRange() throws {
    // 全体が 0 の大きな範囲に非負の加算をして、「和 <= K」の境界を二分探索の結果と比べる
    let lo = 0
    let hi = 1_000_000_000_000
    var rng = LCG(state: 99)
    var seg = DynamicLazySegTree<AddSum>(indices: lo..<hi, fill: { .init(sum: 0, len: $0) })
    var ops: [(Int, Int, Int)] = []
    func sum(_ l: Int, _ r: Int) -> Int {
      ops.reduce(0) { $0 + Swift.max(0, Swift.min(r, $1.1) - Swift.max(l, $1.0)) * $1.2 }
    }
    for _ in 0..<30 {
      let l = rng.next(hi)
      let r = l + rng.next(Swift.min(hi - l, 1_000_000) + 1)
      let c = 1 + rng.next(3)
      seg.apply(l, r, c)
      ops.append((l, r, c))
    }
    for _ in 0..<30 {
      let x = rng.next(hi + 1)
      let limit = rng.next(1_000_000)
      // sum(x, r) <= limit となる最大の r（和は r について単調）
      var (ok, ng) = (x, hi + 1)
      while ng - ok > 1 {
        let mid = (ok + ng) / 2
        if sum(x, mid) <= limit { ok = mid } else { ng = mid }
      }
      #expect(seg.max_right(x, { $0.sum <= limit }) == ok)
      var (okL, ngL) = (x, lo - 1)
      while okL - ngL > 1 {
        let mid = (okL + ngL) / 2
        if sum(mid, x) <= limit { okL = mid } else { ngL = mid }
      }
      #expect(seg.min_left(x, { $0.sum <= limit }) == okL)
    }
  }

  @Test
  func testLazySegTreeOperation() throws {
    var seg = DynamicLazySegTree<AddMin>([5, 3, 8, 6])
    #expect(seg.all_prod() == 3)
    seg.apply(0, 2, 10)
    #expect(seg.prod(0, 4) == 6)
    #expect(seg.prod(0, 2) == 13)
    seg.set(1, -1)
    #expect(seg.all_prod() == -1)
  }

  @Test
  func testCloneIsIndependent() throws {
    var a = DynamicLazySegTree<AffineSum>(indices: 0..<100, fill: { .init(sum: 0, len: $0) })
    a.apply(10, 20, .init(a: 1, b: 2))
    var b = a.clone()
    a.apply(0, 100, .init(a: 1, b: 1))
    b.apply(15, 30, .init(a: 1, b: 3))
    #expect(a.all_prod() == AffineSum.S(sum: 120, len: 100))
    #expect(b.all_prod() == AffineSum.S(sum: 65, len: 100))
  }
}
