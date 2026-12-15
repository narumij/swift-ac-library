import Testing

private enum SumOp: SegTreeOperator {
  static func op(_ x: Int, _ y: Int) -> Int { x &+ y }
  static var e: Int { 0 }
}

private enum MaxOp: SegTreeOperator {
  static func op(_ x: Int, _ y: Int) -> Int { Swift.max(x, y) }
  static var e: Int { .min }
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
    // 完全に構築すると 2n - 1 ノード
    #expect(fromArray.nodeCount == 2 * values.count - 1)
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
    #expect(seg.max_right(0) { $0 > 2 } == 2)
    #expect(seg.min_left(4) { $0 > 2 } == 3)
  }

  @Test
  func testEmpty() throws {
    let seg = DynamicSegTree<SumOp>(0)
    #expect(seg.prod(0, 0) == 0)
    #expect(seg.all_prod() == 0)
    #expect(seg.max_right(0) { _ in true } == 0)
    #expect(seg.min_left(0) { _ in true } == 0)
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
    // 1点あたり高々 log2(2e18) ≒ 61 ノード
    #expect(seg.nodeCount <= 1 + 4 * 62)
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
  func testMaxRightMinLeftAgainstNaive() throws {
    var rng = LCG(state: 7)
    for n in [1, 2, 5, 8, 13, 32] {
      var seg = DynamicSegTree<MaxOp>(n)
      var naive = [Int](repeating: .min, count: n)
      // 一部だけ値を入れ、未生成ノードを残す
      for _ in 0..<(n / 2 + 1) {
        let p = rng.next(n)
        let x = rng.next(50)
        seg.set(p, x)
        naive[p] = x
      }

      for threshold in [-1, 0, 10, 25, 49, 100] {
        let f: (Int) -> Bool = { $0 <= threshold }
        for l in 0...n {
          var r = l
          var acc = Int.min
          while r < n, f(Swift.max(acc, naive[r])) {
            acc = Swift.max(acc, naive[r])
            r += 1
          }
          #expect(seg.max_right(l, f) == r)
        }
        for r in 0...n {
          var l = r
          var acc = Int.min
          while l > 0, f(Swift.max(acc, naive[l - 1])) {
            acc = Swift.max(acc, naive[l - 1])
            l -= 1
          }
          #expect(seg.min_left(r, f) == l)
        }
      }
    }
  }

  @Test
  func testMaxRightOnSparseHugeRange() throws {
    var seg = DynamicSegTree<SumOp>(indices: 0..<1_000_000_000_000)
    seg.set(10, 3)
    seg.set(500_000_000_000, 5)
    seg.set(999_999_999_999, 7)

    #expect(seg.max_right(0) { $0 < 3 } == 10)
    #expect(seg.max_right(0) { $0 < 8 } == 500_000_000_000)
    #expect(seg.max_right(11) { $0 < 12 } == 999_999_999_999)
    #expect(seg.max_right(11) { $0 < 13 } == 1_000_000_000_000)
    #expect(seg.min_left(1_000_000_000_000) { $0 < 7 } == 1_000_000_000_000)
    #expect(seg.min_left(1_000_000_000_000) { $0 < 12 } == 500_000_000_001)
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
    #expect(seg.nodeCount == 2047)
    #expect(seg.all_prod() == 1023 * 1024 / 2)
    #expect(seg.prod(100, 200) == (100..<200).reduce(0, +))
  }
}
