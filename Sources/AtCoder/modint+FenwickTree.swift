// 意味論的に反則だが、赦して欲しい
extension FenwickTreeElement where Self: modint_base {

  @inlinable
  public static func &+= (lhs: inout Self, rhs: Self) {
    lhs += rhs
  }

  @inlinable
  public static func &-= (lhs: inout Self, rhs: Self) {
    lhs -= rhs
  }
}

extension static_modint: FenwickTreeElement {}
extension dynamic_modint: FenwickTreeElement {}
