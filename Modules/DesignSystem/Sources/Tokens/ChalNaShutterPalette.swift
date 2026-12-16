import SwiftUI

/// 부팅 화면의 조리개 날개 색. 종이색 화면과 먹색 화면 어느 쪽 위에서도 날개로 읽혀야 해서
/// 두 바탕 사이의 어두운 회색을 쓴다. 날개는 끝(구멍 쪽)이 밝고 뿌리 쪽이 어둡다.
public enum ChalNaShutterPalette {
    /// 날개 끝의 색.
    public static let bladeTipHex: UInt32 = 0x4A4743
    /// 날개 뿌리 쪽의 색.
    public static let bladeRootHex: UInt32 = 0x2D2B28
    /// 날개 모서리에 걸리는 가는 빛.
    public static let edgeHex: UInt32 = 0x77726B

    public static let bladeTip = Color(hex: bladeTipHex)
    public static let bladeRoot = Color(hex: bladeRootHex)
    public static let edge = Color(hex: edgeHex)
    /// 날개가 아래 날개와 바탕에 드리우는 그림자.
    public static let shadow = Color(hex: 0x0B0A09)

    /// 날개 끝에서 뿌리 쪽으로 어두워지는 면.
    public static let bladeGradient = Gradient(colors: [bladeTip, bladeRoot])
}
