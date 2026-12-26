/// A FANZA work as a list or 心愿单 names it: by FANZA's own id, or by
/// 番号, which picks the latest delivered of the works carrying it.
enum FanzaWorkRef: Hashable {
    case cid(String)
    case number(String)
}
