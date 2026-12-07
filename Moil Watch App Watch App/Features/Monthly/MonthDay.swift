import SwiftUI

struct MonthDay: Identifiable, Hashable {
    let id: Int
    let day: Int?
    let isToday: Bool
    /// 그날 일정 색입니다. 칸이 작아 제목 대신 일정마다 색 점을 최대 3개까지 보여줍니다.
    let eventColors: [Color]
}
