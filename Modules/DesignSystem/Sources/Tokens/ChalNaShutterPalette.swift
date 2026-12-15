import SwiftUI

/// 부팅 화면의 셔터 날개 색. 종이색 화면과 먹색 화면 어느 쪽 위에서도 날개로 읽혀야 해서
/// 두 바탕 사이의 어두운 회색을 쓰고, 이웃한 날개는 밝기를 조금 달리한다.
public enum ChalNaShutterPalette {
    /// 날개 네 장의 색. 마주 보는 날개끼리 같은 색이다.
    public static let bladeHexes: [UInt32] = [0x3B3936, 0x302E2B, 0x3B3936, 0x302E2B]
    /// 날개 모서리에 걸리는 가는 빛.
    public static let edgeHex: UInt32 = 0x67635D

    public static func blade(_ index: Int) -> Color {
        Color(hex: bladeHexes[((index % bladeHexes.count) + bladeHexes.count) % bladeHexes.count])
    }

    public static let edge = Color(hex: edgeHex)
}
