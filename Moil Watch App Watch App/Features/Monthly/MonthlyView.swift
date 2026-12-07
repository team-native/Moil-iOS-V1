import SwiftUI
import WatchKit

/// 피그마 "Apple Watch · 월간" 화면입니다.
/// 아이폰 앱(CalendarView)과 동일하게, 달을 하나씩 넘기는 대신 여러 달을 이어붙여
/// 아래로 계속 스크롤할 수 있게 합니다. LazyVStack이라 화면 근처 달만 실제로 그려지고,
/// 각 달의 일정은 화면에 걸릴 때 그 달만 따로 불러옵니다.
struct MonthlyView: View {
    let colorForEvent: (MoilRemoteEvent) -> Color
    let loadEvents: (Date) async -> [MoilRemoteEvent]

    @Environment(\.scenePhase) private var scenePhase
    @State private var monthsWindow: [Date] = MonthlyView.makeMonthsWindow()
    @State private var scrollPositionMonth: Date?
    @State private var eventsByMonthKey: [String: [MoilRemoteEvent]] = [:]
    /// 화면이 다시 활성화될 때마다 올려, 지금 보이는 달들의 일정을 새로 받게 합니다.
    @State private var reloadGeneration = 0
    /// 달마다 몇 번째 새로고침 때 받은 일정인지 기억해 같은 회차에 다시 요청하지 않습니다.
    @State private var loadedGenerationByMonthKey: [String: Int] = [:]

    private let calendar = Calendar.current
    private let weekdaySymbols = ["일", "월", "화", "수", "목", "금", "토"]
    private let weekdayHeaderHeight: CGFloat = 15

    /// 실기기(특히 Ultra처럼 모서리가 많이 둥근 화면)에서는 맨 오른쪽 열(토요일)
    /// 숫자가 곡선 모서리에 걸려 잘려 보였습니다. 화면 양쪽에 살짝 여유를 두고 그
    /// 안에서 7등분해, 맨 왼쪽·오른쪽 칸도 곡선에 닿지 않게 합니다.
    private let horizontalSafetyMargin: CGFloat = 12

    private var cellWidth: CGFloat {
        (WKInterfaceDevice.current().screenBounds.width - horizontalSafetyMargin) / 7
    }

    private var cellHeight: CGFloat {
        let bounds = WKInterfaceDevice.current().screenBounds
        let topInset: CGFloat = 2
        let perMonthTitleHeight: CGFloat = 26
        let weekRowSpacing: CGFloat = 2 * 5
        // 페이지 인디케이터(점)와 화면 아래쪽 곡선 모서리에 마지막 주가 가려지므로 여유를 넉넉히 둡니다.
        let pageIndicatorMargin: CGFloat = 28
        let available = bounds.height - topInset - weekdayHeaderHeight - perMonthTitleHeight - weekRowSpacing - pageIndicatorMargin
        return min(cellWidth, max(16, available / 6))
    }

    private static func makeMonthsWindow() -> [Date] {
        let calendar = Calendar.current
        let firstOfThisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        return (-180...180).compactMap { calendar.date(byAdding: .month, value: $0, to: firstOfThisMonth) }
    }

    var body: some View {
        VStack(spacing: 2) {
            weekdayHeader
                .padding(.top, 2)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(monthsWindow, id: \.self) { month in
                        monthSection(for: month)
                            .id(month)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollPositionMonth, anchor: .top)
        }
        .padding(.horizontal, horizontalSafetyMargin / 2)
        .onAppear {
            guard scrollPositionMonth == nil else { return }
            let today = Date()
            scrollPositionMonth = monthsWindow.first { calendar.isDate($0, equalTo: today, toGranularity: .month) }
        }
        // 예전에는 여기서 캐시를 통째로 비웠는데, 이미 화면에 떠 있는 달은 다시 불러오지 않아
        // 일정 점이 전부 사라졌습니다(앱을 열자마자 활성화되면 처음 불러온 일정까지 지워짐).
        // 캐시는 그대로 두고 새로고침 회차만 올려, 보이는 달이 새 일정으로 바로 교체되게 합니다.
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            reloadGeneration += 1
        }
        .background(WatchColor.background)
        // 맨 위 시간 표시 쪽과 살짝 자연스럽게 이어지도록 아주 얇게 페이드를 줍니다.
        .overlay(alignment: .top) {
            LinearGradient(colors: [WatchColor.background, WatchColor.background.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 10)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func monthSection(for month: Date) -> some View {
        let isFirst = isFirstMonth(month)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(monthTitle(for: month))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(WatchColor.textPrimary)
                Text(yearTitle(for: month))
                    .font(.system(size: 12))
                    .foregroundStyle(WatchColor.textSecondary)
            }
            .padding(.top, isFirst ? 0 : 10)

            VStack(spacing: 2) {
                ForEach(Array(weeks(for: month).enumerated()), id: \.offset) { _, week in
                    HStack(spacing: 0) {
                        ForEach(week) { dayCell($0) }
                    }
                }
            }
        }
        .task(id: "\(monthKey(month))-\(reloadGeneration)") {
            let key = monthKey(month)
            let generation = reloadGeneration
            guard loadedGenerationByMonthKey[key] != generation else { return }
            eventsByMonthKey[key] = await loadEvents(month)
            loadedGenerationByMonthKey[key] = generation
        }
    }

    /// 달마다 반복해서 그릴 필요가 없어 스크롤 영역 위에 한 번만 고정해 둡니다.
    private var weekdayHeader: some View {
        HStack(spacing: 0) {
            ForEach(weekdaySymbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WatchColor.textSecondary)
                    .frame(width: cellWidth, height: weekdayHeaderHeight)
            }
        }
    }

    /// 숫자 아래 일정 점(5pt)과 간격(2pt)을 뺀 높이 안에 들어가는 동그라미 지름입니다.
    private var todayCircleSize: CGFloat { max(14, min(cellWidth - 2, cellHeight - 7)) }

    private func dayCell(_ day: MonthDay) -> some View {
        VStack(spacing: 2) {
            if let value = day.day {
                // 아이폰 캘린더와 같게, 오늘은 브랜드색 동그라미, 주말·공휴일은 빨간 숫자로 보여줍니다.
                Text("\(value)")
                    .font(.system(size: 13, weight: day.isToday ? .bold : .regular))
                    .foregroundStyle(day.isToday ? WatchColor.onAccent : (day.isHoliday ? WatchColor.holiday : WatchColor.textPrimary))
                    .frame(width: todayCircleSize, height: todayCircleSize)
                    .background(day.isToday ? WatchColor.brand : Color.clear)
                    .clipShape(Circle())
                // 아이폰 캘린더의 일정 칩처럼, 글자는 못 넣어도 누구 일정인지 색으로 보이게 합니다.
                HStack(spacing: 2) {
                    ForEach(Array(day.eventColors.prefix(3).enumerated()), id: \.offset) { _, color in
                        Circle()
                            .fill(color)
                            .frame(width: 5, height: 5)
                    }
                }
                .frame(height: 5)
            }
        }
        .frame(width: cellWidth, height: cellHeight)
    }

    private func isFirstMonth(_ month: Date) -> Bool {
        calendar.isDate(month, equalTo: monthsWindow.first ?? month, toGranularity: .month)
    }

    private func monthKey(_ month: Date) -> String {
        let components = calendar.dateComponents([.year, .month], from: month)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    private func monthTitle(for month: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월"
        return formatter.string(from: month)
    }

    private func yearTitle(for month: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy"
        return formatter.string(from: month)
    }

    private func weeks(for month: Date) -> [[MonthDay]] {
        guard
            let monthInterval = calendar.dateInterval(of: .month, for: month),
            let daysInMonth = calendar.range(of: .day, in: .month, for: month)?.count
        else { return [] }

        let firstWeekday = calendar.component(.weekday, from: monthInterval.start)
        let leadingBlankDays = (firstWeekday - calendar.firstWeekday + 7) % 7
        let today = Date()
        let todayDay = calendar.isDate(month, equalTo: today, toGranularity: .month)
            ? calendar.component(.day, from: today)
            : -1

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        var colorsByDay: [Int: [Color]] = [:]
        for event in eventsByMonthKey[monthKey(month)] ?? [] {
            // 여러 날에 걸친 일정은 시작일뿐 아니라 겹치는 모든 날짜에 점을 표시합니다.
            for dateString in event.dateStrings() {
                guard let date = dateFormatter.date(from: dateString),
                      calendar.isDate(date, equalTo: month, toGranularity: .month) else { continue }
                let color = colorForEvent(event)
                let day = calendar.component(.day, from: date)
                // 같은 사람 일정이 여러 개여도 색은 한 번만 넣어, 점 개수로 사람 수를 볼 수 있게 합니다.
                if !(colorsByDay[day] ?? []).contains(color) { colorsByDay[day, default: []].append(color) }
            }
        }

        var cells: [MonthDay] = (0..<leadingBlankDays).map { MonthDay(id: -($0 + 1), day: nil, isToday: false, eventColors: []) }
        cells += (1...daysInMonth).map { day in
            let date = calendar.date(byAdding: .day, value: day - 1, to: monthInterval.start) ?? monthInterval.start
            let isWeekend = [1, 7].contains(calendar.component(.weekday, from: date))
            return MonthDay(id: day, day: day, isToday: day == todayDay, isHoliday: isWeekend || KoreanHoliday.isHoliday(date), eventColors: colorsByDay[day] ?? [])
        }
        while cells.count % 7 != 0 {
            cells.append(MonthDay(id: -(1000 + cells.count), day: nil, isToday: false, eventColors: []))
        }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }
}

#Preview {
    MonthlyView(
        colorForEvent: { _ in MoilWatchSampleData.members[0].color },
        loadEvents: { _ in [] }
    )
}
