import Testing

#if DEBUG
  @testable import AtCoder
#else
  import AtCoder
#endif

extension LibraryTests.fenwickTreeTests {
  @Test(.tags(.swiftSpecific))
  func testWrappingSums() {
    var signed = fenwick_tree<Int8>(2)
    signed.add(0, .max)
    signed.add(1, 1)
    #expect(signed.sum(0, 2) == .min)
    #expect(signed.sum(1, 2) == 1)

    var unsigned = fenwick_tree<UInt8>(2)
    unsigned.add(0, .max)
    unsigned.add(1, 1)
    #expect(unsigned.sum(0, 2) == 0)
    #expect(unsigned.sum(1, 2) == 1)
  }

  @Test(.tags(.swiftSpecific))
  func testModularPrefixDifference() {
    enum Mod11: static_mod_value { static let mod: mod_value = 11 }
    enum Dynamic11: dynamic_mod { nonisolated(unsafe) static var bt = barrett(11) }

    func check<T: modint_base & FenwickTreeElement>(_ type: T.Type) {
      var fw = fenwick_tree<T>(2)
      fw.add(0, T(9))
      fw.add(1, T(4))
      #expect(fw.sum(0, 2).val == 2)
      #expect(fw.sum(1, 2).val == 4)
    }

    check(static_modint<Mod11>.self)
    check(dynamic_modint<Dynamic11>.self)
  }

  @Test(.tags(.swiftSpecific))
  func testInt() throws {
    var fw = fenwick_tree<Int>(20)
    for i in 0..<20 {
      fw.add(i, i)
    }
    for l in 0...20 {
      for r in l...20 {
        var sum = 0
        for i in l..<r {
          sum += i
        }
        #expect(sum == fw.sum(l, r))
      }
    }
  }
  #if DEBUG
    @Test(.tags(.swiftSpecific))
    func testSum() throws {
      var fw = fenwick_tree<Int>(20)
      for i in 0..<20 {
        fw.add(i, i)
      }
      for l in 0...20 {
        var sum = 0
        for i in 0..<l {
          sum += i
        }
        #expect(sum == Int(fw.sum(l)))
      }
    }
  #endif
  @Test(.tags(.swiftSpecific))
  func testHandleUnsigned() throws {
    #expect(4_294_967_295 == CInt(-1).unsigned)
    #expect(18_446_744_073_709_551_615 == CLongLong(-1).unsigned)
    #expect(18_446_744_073_709_551_615 == Int(-1).unsigned)
  }
}
