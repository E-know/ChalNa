/// 여러 사진을 한 번에 추가한 결과. 보관함에서 사진을 다시 조회하지 않는다.
public enum FilmPhotoBatchResult: Equatable, Sendable {
    case saved, denied, failed
}
