import Testing

private enum SumOp: SegTreeOperator {
  static func op(_ x: Int, _ y: Int) -> Int { x &+ y }
  static var e: Int { 0 }
}

/// 非可換な演算の確認用（一次関数 a x + b の合成。op(l, r) は「l の後に r」）
private enum AffineOp: SegTreeOperator {
  static let m = 1_000_003
  static func op(_ l: Affine, _ r: Affine) -> Affine {
    Affine(a: r.a * l.a % m, b: (r.a * l.b + r.b) % m)
  }
  static var e: Affine { Affine(a: 1, b: 0) }
}

private struct Affine: Equatable {
  var a: Int
  var b: Int
}

/// 非可換な演算の確認用（文字列連結）
private enum ConcatOp: SegTreeOperator {
  static func op(_ x: String, _ y: String) -> String { x + y }
  static var e: String { "" }
}

/// クロージャ版の操作定義
private enum MinOperation: SegTreeOperation {
  static let op: @Sendable (Int, Int) -> Int = { Swift.min($0, $1) }
  static let e: Int = .max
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
final class extraDynamicSegTreeTests {

  @Test
  func testDefaultInit() throws {
    let seg = DynamicSegTree<SumOp>()
    #expect(seg.indices == 0..<0)
    #expect(seg.all_prod() == 0)
  }

  @Test
  func testInitFromValues() throws {
    let values = [3, -1, 4, 1, -5, 9, 2]
    let fromArray = DynamicSegTree<SumOp>(values)
    let fromCollection = DynamicSegTree<SumOp>(values[2...])
    let fromClosure = DynamicSegTree<SumOp>(values.count) { values[$0] }
    let fromConstant = DynamicSegTree<SumOp>(4) { 5 }

    #expect(fromArray.indices == 0..<7)
    #expect(fromCollection.indices == 0..<5)
    for l in 0...values.count {
      for r in l...values.count {
        #expect(fromArray.prod(l, r) == values[l..<r].reduce(0, +))
        #expect(fromClosure.prod(l, r) == values[l..<r].reduce(0, +))
      }
    }
    #expect(fromCollection.all_prod() == values[2...].reduce(0, +))
    #expect(fromCollection.get(0) == 4)
    #expect(fromConstant.all_prod() == 20)
    // 1位置に1ノード
    #expect(fromArray.nodeCount == values.count)
  }

  @Test
  func testInitReadsValuesInOrder() throws {
    // 入力を読みながら作れるよう、要素は添字の昇順に1回ずつ読まれる
    for n in [1, 2, 3, 7, 16, 33, 100] {
      var next = 0
      let fromClosure = DynamicSegTree<ConcatOp>(n) { () -> String in
        defer { next += 1 }
        return "\(next),"
      }
      var reads = 0
      let fromLazy = DynamicSegTree<ConcatOp>(
        (0..<n).lazy.map { _ -> String in
          defer { reads += 1 }
          return "\(reads),"
        })
      let expected = (0..<n).map { "\($0)," }.joined()
      #expect(next == n)
      #expect(reads == n)
      #expect(fromClosure.all_prod() == expected)
      #expect(fromLazy.all_prod() == expected)
    }
  }

  @Test
  func testRangeInitMeansValuesLikeSegTree() throws {
    // SegTree と同じく、ラベルなしの範囲は値の列
    let half = DynamicSegTree<SumOp>(0..<5)
    let closed = DynamicSegTree<SumOp>(1...4)

    #expect(half.indices == 0..<5)
    #expect(half.get(3) == 3)
    #expect(half.all_prod() == 10)
    #expect(closed.indices == 0..<4)
    #expect(closed.all_prod() == 10)
  }

  @Test
  func testSegTreeOperation() throws {
    var seg = DynamicSegTree<MinOperation>([5, 3, 8, 6])
    #expect(seg.all_prod() == 3)
    seg.set(2, 1)
    #expect(seg.prod(2, 4) == 1)
    #expect(seg.prod(0, 2) == 3)
  }

  @Test
  func testEmpty() throws {
    let seg = DynamicSegTree<SumOp>(0)
    #expect(seg.prod(0, 0) == 0)
    #expect(seg.all_prod() == 0)
    let untouched = DynamicSegTree<SumOp>(10)
    #expect(untouched.prod(0, 10) == 0)
    #expect(untouched.get(5) == 0)
    #expect(untouched.nodeCount == 0)
  }

  @Test
  func testHugeRangeCreatesFewNodes() throws {
    let lo = -1_000_000_000_000_000_000
    let hi = 1_000_000_000_000_000_000
    var seg = DynamicSegTree<SumOp>(indices: lo..<hi)

    seg.set(lo, 1)
    seg.set(hi - 1, 2)
    seg.set(0, 4)
    seg.set(-1, 8)

    #expect(seg.get(lo) == 1)
    #expect(seg.get(hi - 1) == 2)
    #expect(seg.get(12345) == 0)
    #expect(seg.all_prod() == 15)
    #expect(seg.prod(-1, 1) == 12)
    #expect(seg.prod(lo + 1, hi - 1) == 12)
    #expect(seg.prod(lo, 0) == 9)
    // set した相異なる位置の数だけ
    #expect(seg.nodeCount == 4)
  }

  @Test
  func testRandomAgainstNaive() throws {
    var rng = LCG(state: 42)
    for n in [1, 2, 3, 7, 16, 33] {
      let offset = rng.next(100) - 50
      var seg = DynamicSegTree<SumOp>(indices: offset..<(offset + n))
      var naive = [Int](repeating: 0, count: n)

      for _ in 0..<200 {
        let p = rng.next(n)
        let x = rng.next(201) - 100
        seg.set(offset + p, x)
        naive[p] = x

        let l = rng.next(n + 1)
        let r = l + rng.next(n - l + 1)
        #expect(seg.prod(offset + l, offset + r) == naive[l..<r].reduce(0, +))
        #expect(seg.get(offset + p) == x)
      }
      #expect(seg.all_prod() == naive.reduce(0, +))
    }
  }

  @Test
  func testNonCommutative() throws {
    var seg = DynamicSegTree<ConcatOp>(5)
    for (i, c) in ["a", "b", "c", "d", "e"].enumerated() {
      seg.set(i, c)
    }
    #expect(seg.all_prod() == "abcde")
    #expect(seg.prod(1, 4) == "bcd")
    seg.set(2, "X")
    #expect(seg.prod(0, 5) == "abXde")
  }

  @Test
  func testNonCommutativeRandomAgainstNaive() throws {
    // 降りる途中でノードの中身を入れ替えるので、順序が保たれるかを非可換な演算で確かめる
    var rng = LCG(state: 12345)
    let ranges = [
      0..<1, 0..<2, 0..<7, -5..<11, 0..<64, -1000..<1000,
      -1_000_000_000_000..<1_000_000_000_000,
    ]
    for range in ranges {
      for _ in 0..<10 {
        let (lo, hi) = (range.lowerBound, range.upperBound)
        var seg = DynamicSegTree<AffineOp>(indices: range, reservingCapacity: 1)
        var naive: [Int: Affine] = [:]
        // 位置は狭い候補から選び、同じ位置への上書きも起こす
        let span = Swift.min(hi - lo, 40)
        let base = lo + (hi - lo > 40 ? rng.next(hi - lo - 40 + 1) : 0)
        func naiveProd(_ l: Int, _ r: Int) -> Affine {
          naive.keys.sorted().filter { l <= $0 && $0 < r }
            .reduce(AffineOp.e) { AffineOp.op($0, naive[$1]!) }
        }
        for _ in 0..<60 {
          let p = base + rng.next(span)
          let v = Affine(a: 1 + rng.next(AffineOp.m - 1), b: rng.next(AffineOp.m))
          seg.set(p, v)
          naive[p] = v
          let l = base + rng.next(span + 1)
          let r = l + rng.next(Swift.min(hi, base + span) - l + 1)
          #expect(seg.prod(l, r) == naiveProd(l, r))
          let wl = lo + rng.next(hi - lo + 1)
          let wr = wl + rng.next(hi - wl + 1)
          #expect(seg.prod(wl, wr) == naiveProd(wl, wr))
          #expect(seg.all_prod() == naiveProd(lo, hi))
          let q = base + rng.next(span)
          #expect(seg.get(q) == naive[q] ?? AffineOp.e)
        }
        #expect(seg.nodeCount == naive.count)
      }
    }
  }

  @Test
  func testNonCommutativeExhaustive() throws {
    // 小さい範囲で、ランダム順に全位置を set しながら全区間を確かめる
    var rng = LCG(state: 99)
    for n in 1...16 {
      var seg = DynamicSegTree<AffineOp>(n)
      var naive = [Affine](repeating: AffineOp.e, count: n)
      var order = Array(0..<n)
      for i in stride(from: n - 1, to: 0, by: -1) { order.swapAt(i, rng.next(i + 1)) }
      for p in order {
        let v = Affine(a: 1 + rng.next(AffineOp.m - 1), b: rng.next(AffineOp.m))
        seg.set(p, v)
        naive[p] = v
        for l in 0...n {
          for r in l...n {
            #expect(seg.prod(l, r) == naive[l..<r].reduce(AffineOp.e, AffineOp.op))
          }
        }
      }
    }
  }

  @Test
  func testNonCommutativeInitFromValues() throws {
    var rng = LCG(state: 7)
    for n in [1, 2, 3, 5, 8, 13, 31, 64] {
      let values = (0..<n).map { _ in Affine(a: 1 + rng.next(AffineOp.m - 1), b: rng.next(AffineOp.m)) }
      let seg = DynamicSegTree<AffineOp>(values)
      for l in 0...n {
        for r in l...n {
          #expect(seg.prod(l, r) == values[l..<r].reduce(AffineOp.e, AffineOp.op))
        }
      }
      for i in 0..<n {
        #expect(seg.get(i) == values[i])
      }
    }
  }

  @Test
  func testMaxRightMinLeftAgainstNaive() throws {
    // 非負の和に対して「和 <= k」を判定する。疎な set と広い範囲（負の添字含む）で突き合わせる
    var rng = LCG(state: 2024)
    for (lo, hi) in [(0, 1), (0, 7), (-5, 11), (0, 64), (-1_000_000_000_000, 1_000_000_000_000)] {
      for _ in 0..<5 {
        var seg = DynamicSegTree<SumOp>(indices: lo..<hi, reservingCapacity: 1)
        var naive: [Int: Int] = [:]
        let span = Swift.min(hi - lo, 40)
        let base = lo + (hi - lo > 40 ? rng.next(hi - lo - 40 + 1) : 0)
        func sum(_ l: Int, _ r: Int) -> Int {
          naive.filter { l <= $0.key && $0.key < r }.values.reduce(0, +)
        }
        // 単調な f に対する答えの定義どおりに求める
        func naiveMaxRight(_ l: Int, _ k: Int) -> Int {
          for p in naive.keys.sorted() where p >= l {
            if sum(l, p + 1) > k { return p }
          }
          return hi
        }
        func naiveMinLeft(_ r: Int, _ k: Int) -> Int {
          for p in naive.keys.sorted(by: >) where p < r {
            if sum(p, r) > k { return p + 1 }
          }
          return lo
        }
        for _ in 0..<40 {
          let p = base + rng.next(span)
          let v = rng.next(10)
          seg.set(p, v)
          naive[p] = v
          let k = rng.next(60)
          for x in [lo, hi, base + rng.next(span + 1), lo + rng.next(hi - lo + 1)] {
            #expect(seg.max_right(x, { $0 <= k }) == naiveMaxRight(x, k))
            #expect(seg.min_left(x, { $0 <= k }) == naiveMinLeft(x, k))
          }
        }
      }
    }
  }

  @Test
  func testMaxRightMinLeftNonCommutative() throws {
    // 連結の長さで判定し、要素を正しい順で合成しているかを確かめる
    let n = 20
    var rng = LCG(state: 77)
    var seg = DynamicSegTree<ConcatOp>(n)
    var naive = [String](repeating: "", count: n)
    for _ in 0..<60 {
      let p = rng.next(n)
      let s = String(repeating: Character(UnicodeScalar(97 + rng.next(26))!), count: rng.next(3))
      seg.set(p, s)
      naive[p] = s
      let k = rng.next(12)
      for x in 0...n {
        var r = x
        while r < n, naive[x...r].joined().count <= k { r += 1 }
        #expect(seg.max_right(x, { $0.count <= k }) == r)
        // 返した位置までの積が f を満たすこと（順序が崩れていれば中身が変わる）
        #expect(seg.prod(x, r) == naive[x..<r].joined())
        var l = x
        while l > 0, naive[(l - 1)..<x].joined().count <= k { l -= 1 }
        #expect(seg.min_left(x, { $0.count <= k }) == l)
      }
    }
  }

  @Test
  func testCloneIsIndependent() throws {
    var original = DynamicSegTree<SumOp>(100)
    original.set(3, 10)

    var cloned = original.clone()
    original.set(50, 1)
    cloned.set(3, -5)
    cloned.set(99, 2)

    #expect(original.all_prod() == 11)
    #expect(cloned.all_prod() == -3)
    #expect(original.get(99) == 0)
    #expect(cloned.get(50) == 0)
  }

  @Test
  func testGrowKeepsValues() throws {
    var seg = DynamicSegTree<SumOp>(indices: 0..<1024, reservingCapacity: 1)
    for i in 0..<1024 {
      seg.set(i, i)
    }
    #expect(seg.nodeCount == 1024)
    #expect(seg.all_prod() == 1023 * 1024 / 2)
    #expect(seg.prod(100, 200) == (100..<200).reduce(0, +))
  }
}
