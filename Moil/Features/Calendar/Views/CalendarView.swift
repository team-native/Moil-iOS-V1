import SwiftUI

struct CalendarView: View {
    @EnvironmentObject private var groupStore: MoilGroupStore
    @EnvironmentObject private var sessionStore: MoilSessionStore
    @EnvironmentObject private var eventStore: MoilEventStore
    @Environment(\.scenePhase) private var scenePhase
    var onTabSelect: ((MoilTab) -> Void)? = nil
    var onCreateGroup: (() -> Void)? = nil
    var showsTabBar = true
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
    private let calendar = Calendar.current
    @State private var isGroupMenuPresented = false
    @State private var isScheduleComposerPresented = false
    @State private var isDaySchedulePresented = false
    @State private var isScheduleSearchPresented = false
    @State private var scheduleDraftDay = 22
    @State private var scheduleDraftMonth = Date()
    @State private var isMemberViewPresented = false
    @State private var isMyPagePresented = false
    @State private var isCreateGroupPresented = false
    @State private var isJoinGroupPresented = false
    @State private var isJoinProfilePresented = false
    @State private var isEmptyCalendarPresented = false
    @State private var shouldOpenCreateGroupAfterProfile = false
    /// 스크롤로 화면 맨 위에 걸린 달입니다. 아이폰 캘린더 앱처럼 계속 스크롤해서 다음/이전 달로
    /// 넘어가면, 화면 상단에 걸린 달을 기준으로 갱신됩니다(버튼으로 넘길 때도 이 값으로 스크롤).
    @State private var displayedMonth = Date()
    @State private var isMonthYearPickerPresented = false
    @State private var selectedEvent: CalendarEvent?
    @State private var serverError: String?
    /// ScrollView가 지금 어느 달의 상단에 걸려 있는지 나타내는 iOS 17+ 스크롤 포지션입니다.
    /// 값을 프로그램적으로 바꾸면(버튼, 월 선택 등) 해당 달로 스크롤이 이동합니다.
    @State private var scrollPositionMonth: Date?
    /// 스크롤 달력에 한 번에 올려 둘 달의 범위입니다. 월/년 선택 시트가 앞뒤 15년까지
    /// 고를 수 있게 하므로 그 범위를 그대로 맞춥니다. LazyVStack이라 화면 근처 달만
    /// 실제로 그려지므로 범위를 넓게 잡아도 성능에는 영향이 없습니다.
    @State private var monthsWindow: [Date] = CalendarView.makeMonthsWindow()
    /// 앱이 실제로 백그라운드에 다녀왔는지 기억합니다. 제어 센터를 내리는 정도의 잠깐 비활성화에는
    /// 보던 달을 그대로 두고, 앱을 나갔다 다시 들어왔을 때만 오늘로 돌아가게 하기 위함입니다.
    @State private var didEnterBackground = false

    private static func makeMonthsWindow() -> [Date] {
        let calendar = Calendar.current
        let firstOfThisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        return (-180...180).compactMap { calendar.date(byAdding: .month, value: $0, to: firstOfThisMonth) }
    }

    /// 날짜 칸마다 전체 목록을 다시 변환하지 않도록 한 번만 묶어 둡니다.
    @MainActor
    private func eventsByDay(for month: Date) -> [Int: [CalendarEvent]] {
        let events = eventStore.events(groupId: groupStore.selectedGroupId, month: monthRequestValue(for: month))
            .compactMap(CalendarEvent.init(remote:))
        var result: [Int: [CalendarEvent]] = [:]
        for event in events {
            for date in event.dates(in: month) {
                result[calendar.component(.day, from: date), default: []].append(event)
            }
        }
        return result
    }

    /// 참여자 동그라미가 정해진 임의의 색이 아니라 실제 멤버(내 프로필 포함)의 색을
    /// 그대로 보여주도록, 일정의 참여자 ID를 실제 그룹 멤버와 맞춰봅니다.
    private func avatarColors(for event: CalendarEvent) -> [Color] {
        let members = groupStore.members(for: groupStore.selectedGroupId)
        let memberIDStrings = Set(event.memberIDs.map(String.init))
        let matched = members.filter { memberIDStrings.contains($0.id) }
        let resolved = matched.isEmpty ? members : matched
        return resolved.prefix(3).map { MoilAvatarColor.color(for: $0.colorId) }
    }

    private func daysInMonth(for month: Date) -> Int {
        calendar.range(of: .day, in: .month, for: month)?.count ?? 30
    }

    private func leadingBlankDays(for month: Date) -> Int {
        let components = calendar.dateComponents([.year, .month], from: month)
        let firstDay = calendar.date(from: DateComponents(year: components.year, month: components.month, day: 1)) ?? month
        return (calendar.component(.weekday, from: firstDay) - calendar.firstWeekday + 7) % 7
    }

    /// 선택한 달이 실제로 차지하는 주 수만 표시합니다. Figma의 2026년 7월은 다섯 줄입니다.
    private func calendarRowCount(for month: Date) -> Int {
        Int(ceil(Double(leadingBlankDays(for: month) + daysInMonth(for: month)) / 7.0))
    }

    private let dayCellHeight: CGFloat = 108
    /// 날짜 칸 하나에 칩으로 그릴 최대 일정 수입니다. 넘치는 일정은 "+N"으로 줄여 보여줍니다.
    private let maxVisibleEventsPerDay = 6
    @State private var selectedDay = Calendar.current.component(.day, from: Date())
    @State private var selectedDayMonth = Date()

    private var monthTitle: String {
        displayedMonth.formatted(.dateTime.month(.wide).locale(Locale(identifier: "ko_KR")))
    }

    private var yearTitle: String {
        displayedMonth.formatted(.dateTime.year().locale(Locale(identifier: "ko_KR")))
    }

    private func monthLabel(for month: Date) -> String {
        month.formatted(.dateTime.month(.wide).locale(Locale(identifier: "ko_KR")))
    }

    var body: some View {
        ZStack {
            MoilColor.background
            if groupStore.groups.isEmpty {
                EmptyCalendarView(
                    onJoin: {
                        if let onTabSelect { onTabSelect(.create) }
                        else { isJoinGroupPresented = true }
                    },
                    onCreate: {
                        if let onCreateGroup { onCreateGroup() }
                        else { isCreateGroupPresented = true }
                    }
                )
            } else {
                VStack(spacing: 0) {
                    HStack {
                        Button {
                            withAnimation(MoilMotion.standard) {
                                isGroupMenuPresented.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                HStack(spacing: -7) {
                                    ForEach(groupStore.members(for: groupStore.selectedGroupId).prefix(4)) { member in
                                        MoilAvatar(colorId: member.colorId, imagePath: member.imagePath, size: 24)
                                            .overlay { Circle().stroke(MoilColor.background, lineWidth: 2) }
                                    }
                                }
                                Text(groupStore.selectedGroupName)
                                    .font(MoilTypography.semibold(15))
                                    .foregroundStyle(MoilColor.textPrimary)
                                    .contentTransition(.opacity)
                                // 메뉴가 열려 있으면 화살표를 위로 돌려 지금 펼쳐진 상태임을 보여줍니다.
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(MoilColor.textSecondary)
                                    .rotationEffect(.degrees(isGroupMenuPresented ? 180 : 0))
                            }
                            .contentShape(Rectangle())
                        }
                        // 기본 버튼 스타일은 누를 때 라벨 전체가 옅어져 반짝이는 것처럼 보여 눌림 효과만 씁니다.
                        .buttonStyle(MoilPressableStyle(scale: 0.97))
                        .accessibilityLabel("그룹 바꾸기, 현재 \(groupStore.selectedGroupName)")
                        Spacer()
                        Button { isScheduleSearchPresented = true } label: {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 21, weight: .medium))
                                .foregroundStyle(MoilColor.textPrimary)
                        }
                    }
                    .frame(height: 32)
                    .overlay(alignment: .topLeading) {
                        if isGroupMenuPresented {
                            VStack(spacing: 0) {
                                ForEach(groupStore.groups) { group in
                                    let isCurrent = group.id == groupStore.selectedGroupId
                                    Button {
                                        withAnimation(MoilMotion.standard) {
                                            groupStore.selectGroup(group.id)
                                            isGroupMenuPresented = false
                                        }
                                    } label: {
                                        HStack(spacing: 10) {
                                            Circle().fill(group.color).frame(width: 8, height: 8)
                                            Text(group.name).font(isCurrent ? MoilTypography.bold(14) : MoilTypography.semibold(14))
                                            Spacer()
                                            if isCurrent {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 12, weight: .bold))
                                                    .foregroundStyle(MoilColor.primary)
                                            }
                                        }
                                        .padding(.horizontal, 14)
                                        .frame(height: 46)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(MoilPressableStyle(scale: 0.98))
                                    .foregroundStyle(MoilColor.textPrimary)
                                    if group.id != groupStore.groups.last?.id { Divider() }
                                }
                            }
                            .frame(width: 210)
                            .moilFloatingCard()
                            .offset(y: 42)
                            // 그룹 이름 쪽에서 펼쳐지고 접히는 것처럼 보이게 합니다.
                            .transition(.scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, MoilTabScreenMetrics.horizontalPadding)
                    .safeAreaPadding(.top, MoilTabScreenMetrics.topPadding)
                    .zIndex(1)
                    HStack {
                        Button { isMonthYearPickerPresented = true } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(monthTitle).font(MoilTypography.heavy(32))
                                Text(yearTitle).font(MoilTypography.regular(14)).foregroundStyle(MoilColor.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(MoilColor.textPrimary)
                        Spacer()
                        Button { moveMonth(by: -1) } label: {
                            Image(systemName: "chevron.left")
                            .frame(width: 30, height: 30)
                            .background(MoilColor.surface)
                            .clipShape(Circle())
                        }
                        .foregroundStyle(MoilColor.textPrimary)
                        Button { moveMonth(by: 1) } label: {
                            Image(systemName: "chevron.right")
                            .frame(width: 30, height: 30)
                            .background(MoilColor.surface)
                            .clipShape(Circle())
                        }
                        .foregroundStyle(MoilColor.textPrimary)
                        .padding(.leading, 6)
                    }
                    .padding(.horizontal, MoilTabScreenMetrics.horizontalPadding)
                    .padding(.vertical, 16)
                    LazyVGrid(columns: columns, spacing: 0) {
                        ForEach(["일","월","화","수","목","금","토"], id: \.self) {
                            Text($0)
                                .font(MoilTypography.semibold(12))
                                .foregroundStyle(MoilColor.textSecondary)
                        }
                    }
                    .padding(.horizontal, MoilTabScreenMetrics.horizontalPadding)
                    .padding(.bottom, 9)
                    // 아이폰 캘린더 앱처럼, 달을 하나씩 넘기는 대신 여러 달을 이어붙여
                    // 계속 스크롤할 수 있게 합니다. scrollPosition이 화면 상단에 걸린 달을
                    // 자동으로 추적해 주므로, 제목/이벤트 로딩과 프로그램적 이동(버튼, 월 선택,
                    // 검색 결과 선택) 모두 이 하나의 상태만 바꾸면 됩니다.
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(monthsWindow, id: \.self) { month in
                                monthSection(for: month)
                                    .id(month)
                            }
                        }
                        .scrollTargetLayout()
                        .padding(.bottom, 16)
                    }
                    .scrollPosition(id: $scrollPositionMonth, anchor: .top)
                    .onChange(of: scrollPositionMonth) { _, newValue in
                        guard let newValue, !calendar.isDate(newValue, equalTo: displayedMonth, toGranularity: .month) else { return }
                        displayedMonth = newValue
                    }
                    .onAppear {
                        guard scrollPositionMonth == nil else { return }
                        scrollPositionMonth = monthsWindow.first { calendar.isDate($0, equalTo: displayedMonth, toGranularity: .month) }
                    }
                    .frame(maxHeight: .infinity)
                    .padding(.horizontal, MoilTabScreenMetrics.horizontalPadding)
                }
            }
        }
        .moilTabScreenLayout(selected: .calendar, isTabBarVisible: showsTabBar) { tab in
            if let onTabSelect {
                onTabSelect(tab)
            } else {
                switch tab {
                case .calendar: break
                case .members: isMemberViewPresented = true
                case .create: isJoinGroupPresented = true
                case .profile: isMyPagePresented = true
                }
            }
        }
        .sheet(isPresented: $isMonthYearPickerPresented) {
            MonthYearPickerSheet(
                displayedMonth: displayedMonth,
                onSelect: { date in
                    scrollToMonth(date)
                    isMonthYearPickerPresented = false
                },
                onClose: { isMonthYearPickerPresented = false }
            )
                .presentationDetents([.height(420)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isScheduleComposerPresented) {
            ScheduleComposerView(
                initialDate: scheduleDraftDate,
                members: groupStore.members(for: groupStore.selectedGroupId)
            ) { startDate, endDate, title, isAllDay, startTime, endTime, location, memo, memberIDs in
                createEvent(
                    startDate: startDate,
                    endDate: endDate,
                    title: title,
                    isAllDay: isAllDay,
                    startTime: startTime,
                    endTime: endTime,
                    location: location,
                    memo: memo,
                    sharedMemberIDs: memberIDs
                )
            }
                .presentationDetents([.height(600)])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $isDaySchedulePresented) {
            DayScheduleSheet(
                day: scheduleDraftDay,
                dateTitle: scheduleDraftDateTitle,
                isToday: calendar.isDateInToday(scheduleDraftDate),
                events: eventsByDay(for: scheduleDraftMonth)[scheduleDraftDay] ?? [],
                avatarColors: avatarColors(for:),
                onAdd: {
                    isDaySchedulePresented = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        isScheduleComposerPresented = true
                    }
                },
                onSelect: { event in
                    isDaySchedulePresented = false
                    Task { await selectEvent(event) }
                }
            )
            .presentationDetents([.height(470)])
            .presentationDragIndicator(.visible)
        }
        .task(id: groupStore.pendingNotificationEventId) { await openNotificationEvent() }
        .sheet(item: $selectedEvent) { event in
            EventEditorView(
                event: event,
                avatarColors: avatarColors(for: event),
                onSetAttendance: { await setAttendance(for: event, attending: $0) },
                onLoadAttendees: { await attendeeColors(for: event) }
            ) { edit in
                updateEvent(event, edit: edit)
            } onDelete: {
                deleteEvent(event)
            }
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $isMemberViewPresented) { MemberView(showsTabBar: false) }
        .fullScreenCover(isPresented: $isMyPagePresented, onDismiss: {
            guard shouldOpenCreateGroupAfterProfile else { return }
            shouldOpenCreateGroupAfterProfile = false
            isCreateGroupPresented = true
        }) {
            MyPageView(
                onCreateGroup: {
                    shouldOpenCreateGroupAfterProfile = true
                    isMyPagePresented = false
                },
                onLeaveGroup: {
                    isMyPagePresented = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        isEmptyCalendarPresented = true
                    }
                }
            )
        }
        .fullScreenCover(isPresented: $isCreateGroupPresented) { CreateGroupView() }
        .fullScreenCover(isPresented: $isJoinGroupPresented) {
            GroupJoinCodeView(onNext: {
                isJoinGroupPresented = false
                isJoinProfilePresented = true
            }, showsTabBar: false)
        }
        .fullScreenCover(isPresented: $isJoinProfilePresented) {
            GroupJoinProfileView { isJoinProfilePresented = false }
        }
        .fullScreenCover(isPresented: $isEmptyCalendarPresented) {
            EmptyCalendarView(
                onJoin: {
                    isEmptyCalendarPresented = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        isJoinGroupPresented = true
                    }
                },
                onCreate: {
                    isEmptyCalendarPresented = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        isCreateGroupPresented = true
                    }
                }
            )
        }
        .fullScreenCover(isPresented: $isScheduleSearchPresented) {
            ScheduleSearchView(
                groupId: groupStore.selectedGroupId,
                month: monthRequestValue(for: displayedMonth),
                onSelect: { event in
                    isScheduleSearchPresented = false
                    if let eventMonth = MoilCalendarDate.date(from: event.date) {
                        selectedDay = event.day
                        selectedDayMonth = eventMonth
                        scrollToMonth(eventMonth)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        Task { await selectEvent(event) }
                    }
                }
            )
        }
        .alert("서버 오류", isPresented: Binding(get: { serverError != nil }, set: { if !$0 { serverError = nil } })) {
            Button("확인", role: .cancel) { serverError = nil }
        } message: {
            Text(serverError ?? "")
        }
        .task(id: groupStore.selectedGroupId ?? "") {
            await loadMemberProfiles()
        }
        // 다른 구성원이 일정을 바꿔도 화면을 나갔다 오지 않고 반영되도록, 앱이 켜져 있는 동안
        // 보고 있는 달을 주기적으로 다시 불러옵니다.
        .task(id: "\(groupStore.selectedGroupId ?? "")-\(monthRequestValue(for: displayedMonth))-\(scenePhase == .active)") {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                await refreshVisibleMonth()
            }
        }
        // 앱이 켜져 있을 때 일정 알림이 오면 바로 다시 불러옵니다.
        .onReceive(NotificationCenter.default.publisher(for: .moilRemoteDataChanged)) { _ in
            Task { await refreshVisibleMonth() }
        }
        // 다른 탭에 다녀오면 이 화면이 새로 만들어져 오늘로 시작하지만, 앱을 나갔다 오면 화면이
        // 그대로 남아 있어 전에 보던 날짜에 머물렀습니다. 다시 활성화될 때 오늘로 돌려놓습니다.
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .background:
                didEnterBackground = true
            case .active where didEnterBackground:
                didEnterBackground = false
                returnToToday()
                Task { await refreshVisibleMonth() }
            default:
                break
            }
        }
    }

    private func loadMemberProfiles() async {
        guard let groupId = groupStore.selectedGroupId else { return }
        do {
            _ = try await groupStore.loadMembers(groupId: groupId, using: sessionStore.service())
        } catch {
            guard !error.isRequestCancellation else { return }
            serverError = error.localizedDescription
        }
    }

    private func moveMonth(by value: Int) {
        guard let target = calendar.date(byAdding: .month, value: value, to: displayedMonth) else { return }
        scrollToMonth(target)
    }

    /// 버튼/월 선택 시트에서 특정 달로 넘어갈 때, 이어붙인 스크롤 달력에서 그 달까지 스크롤합니다.
    private func scrollToMonth(_ month: Date) {
        let target = monthsWindow.first { calendar.isDate($0, equalTo: month, toGranularity: .month) } ?? month
        withAnimation(MoilMotion.page) {
            scrollPositionMonth = target
        }
    }

    /// 선택 날짜와 스크롤 위치를 모두 오늘로 되돌립니다.
    private func returnToToday() {
        let today = Date()
        selectedDay = calendar.component(.day, from: today)
        selectedDayMonth = today
        scrollToMonth(today)
    }

    private func monthRequestValue(for month: Date) -> String {
        let components = calendar.dateComponents([.year, .month], from: month)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    private var scheduleDraftDateTitle: String {
        let components = calendar.dateComponents([.month], from: scheduleDraftMonth)
        return "\(components.month ?? 1)월 \(scheduleDraftDay)일"
    }

    private var scheduleDraftDate: Date {
        let first = firstDay(of: scheduleDraftMonth)
        return calendar.date(bySetting: .day, value: scheduleDraftDay, of: first) ?? first
    }

    /// 주기 갱신·알림 갱신용입니다. 실패해도 오류 창을 띄우지 않고 다음 갱신을 기다립니다.
    private func refreshVisibleMonth() async {
        guard let groupId = groupStore.selectedGroupId else { return }
        try? await eventStore.load(groupId: groupId, month: monthRequestValue(for: displayedMonth), using: sessionStore.service())
    }

    private func loadEvents(for month: Date) async {
        guard let groupId = groupStore.selectedGroupId else { return }
        do {
            try await eventStore.load(groupId: groupId, month: monthRequestValue(for: month), using: sessionStore.service())
        } catch {
            guard !error.isRequestCancellation else { return }
            serverError = error.localizedDescription
        }
    }

    private func createEvent(
        startDate: Date,
        endDate: Date,
        title: String,
        isAllDay: Bool,
        startTime: String?,
        endTime: String?,
        location: String?,
        memo: String?,
        sharedMemberIDs: [String]
    ) {
        guard let groupId = groupStore.selectedGroupId, let groupID = Int(groupId) else {
            serverError = "그룹 정보를 불러오지 못했어요."
            return
        }
        let memberIDs = sharedMemberIDs.compactMap(Int.init)
        guard !memberIDs.isEmpty else {
            serverError = "일정을 공유할 구성원을 1명 이상 선택해주세요."
            return
        }
        let startDay = MoilCalendarDate.string(from: startDate)
        let selectedEndDay = MoilCalendarDate.string(from: max(endDate, startDate))
        let requestStartDate = "\(startDay) \(isAllDay ? "00:00" : startTime ?? "09:00")"
        let requestEndDate: String
        if isAllDay {
            guard let nextDate = MoilCalendarDate.nextDayString(from: selectedEndDay) else {
                serverError = "일정 종료 날짜를 만들지 못했어요."
                return
            }
            requestEndDate = "\(nextDate) 00:00"
        } else {
            requestEndDate = "\(selectedEndDay) \(endTime ?? "10:00")"
        }
        Task {
            do {
                _ = try await sessionStore.service().createEvent(CreateEventRequest(
                    groupId: groupID,
                    title: title,
                    startDate: requestStartDate,
                    endDate: requestEndDate,
                    location: location,
                    memo: memo,
                    sharedMemberIds: memberIDs
                ))
                await loadEvents(for: scheduleDraftMonth)
            } catch { serverError = error.localizedDescription }
        }
    }

    private func updateEvent(_ event: CalendarEvent, edit: EventEdit) {
        guard let groupId = groupStore.selectedGroupId else { return }
        let currentUserIDs = groupStore.members(for: groupId).filter(\.isMe).compactMap { Int($0.id) }
        let sharedMemberIDs = event.memberIDs.isEmpty ? currentUserIDs : event.memberIDs
        let startDay = MoilCalendarDate.string(from: edit.startDate)
        let endDay = MoilCalendarDate.string(from: max(edit.endDate, edit.startDate))
        let startDate = "\(startDay) \(edit.isAllDay ? "00:00" : edit.startTime)"
        // 종일 일정은 마지막 날 다음 날 자정을 종료로 저장합니다(만들 때와 같은 규칙).
        let endDate = edit.isAllDay
            ? "\(MoilCalendarDate.nextDayString(from: endDay) ?? endDay) 00:00"
            : "\(endDay) \(edit.endTime)"
        Task {
            do {
                let request = UpdateEventRequest(
                    title: edit.title,
                    startDate: startDate,
                    endDate: endDate,
                    location: event.location,
                    memo: event.memo,
                    sharedMemberIds: sharedMemberIDs
                )
                try await sessionStore.service().updateEvent(id: event.id, request: request)
                // 날짜를 다른 달로 옮겼을 수 있으니 원래 달과 새 달을 모두 다시 불러옵니다.
                let oldMonth = MoilCalendarDate.date(from: event.date) ?? displayedMonth
                await loadEvents(for: oldMonth)
                if !Calendar.current.isDate(oldMonth, equalTo: edit.startDate, toGranularity: .month) {
                    await loadEvents(for: edit.startDate)
                }
            } catch { serverError = error.localizedDescription }
        }
    }

    /// 참석/취소를 서버에 저장하고 성공 여부를 돌려줍니다. 실패하면 알림을 띄웁니다.
    private func setAttendance(for event: CalendarEvent, attending: Bool) async -> Bool {
        do {
            try await sessionStore.service().setAttendance(eventId: event.id, attending: attending)
            await loadEvents(for: MoilCalendarDate.date(from: event.date) ?? displayedMonth)
            return true
        } catch {
            serverError = error.localizedDescription
            return false
        }
    }

    /// 참석을 누른 멤버의 프로필 색을 가져옵니다. 참여자 동그라미와 같은 색이 되도록 그룹 멤버 색을
    /// 먼저 쓰고, 그룹에서 못 찾으면 응답의 색을 씁니다. 불러오지 못하면 nil을 돌려줍니다.
    private func attendeeColors(for event: CalendarEvent) async -> [Color]? {
        guard let attendance = try? await sessionStore.service().attendance(eventId: event.id) else { return nil }
        let members = groupStore.members(for: groupStore.selectedGroupId)
        return attendance.members.filter(\.isAttending).map { attendee in
            MoilAvatarColor.color(for: members.first { $0.id == attendee.id }?.colorId ?? attendee.colorId)
        }
    }

    private func deleteEvent(_ event: CalendarEvent) {
        Task {
            do {
                try await sessionStore.service().deleteEvent(id: event.id)
                await loadEvents(for: MoilCalendarDate.date(from: event.date) ?? displayedMonth)
            } catch { serverError = error.localizedDescription }
        }
    }

    /// 일정 알림을 탭해 들어온 경우 서버에서 일정을 받아 상세를 띄웁니다.
    private func openNotificationEvent() async {
        guard let eventId = groupStore.pendingNotificationEventId else { return }
        groupStore.pendingNotificationEventId = nil
        guard let remoteEvent = try? await sessionStore.service().event(id: eventId),
              let event = CalendarEvent(remote: remoteEvent) else { return }
        selectedEvent = event
    }

    private func selectEvent(_ event: CalendarEvent) async {
        do {
            let remoteEvent = try await sessionStore.service().event(id: event.id)
            selectedEvent = CalendarEvent(remote: remoteEvent) ?? event
        } catch {
            selectedEvent = event
        }
    }

    /// 이어붙인 스크롤 달력에서 달 하나를 나타내는 구간입니다. 첫 달이 아니면 위에
    /// "11월" 같은 인라인 제목을 붙여 아이폰 캘린더 앱의 연속 스크롤과 같은 느낌을 줍니다.
    @ViewBuilder
    private func monthSection(for month: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !calendar.isDate(month, equalTo: monthsWindow.first ?? month, toGranularity: .month) {
                Text(monthLabel(for: month))
                    .font(MoilTypography.heavy(20))
                    .foregroundStyle(MoilColor.textPrimary)
                    .padding(.top, 20)
                    .padding(.bottom, 9)
            }
            let dayEvents = eventsByDay(for: month)
            LazyVGrid(columns: columns, spacing: 9) {
                ForEach(0..<(calendarRowCount(for: month) * 7), id: \.self) { slot in
                    calendarSlot(slot, month: month, events: dayEvents)
                }
            }
        }
        .task(id: "\(groupStore.selectedGroupId ?? "")-\(monthRequestValue(for: month))") {
            await loadEvents(for: month)
        }
    }

    @ViewBuilder
    private func calendarSlot(_ slot: Int, month: Date, events: [Int: [CalendarEvent]]) -> some View {
        let day = slot - leadingBlankDays(for: month) + 1
        if (1...daysInMonth(for: month)).contains(day) {
            calendarDay(day, month: month, events: events[day] ?? [])
        } else {
            let date = calendar.date(byAdding: .day, value: day - 1, to: firstDay(of: month)) ?? month
            // 이번 달 날짜와 같은 글자 크기·32pt 칸을 써야 앞뒤 달 숫자가 같은 줄 높이에 맞춰집니다.
            Text("\(calendar.component(.day, from: date))")
                .font(MoilTypography.regular(15))
                .foregroundStyle(MoilColor.textPrimary.opacity(0.32))
                .frame(width: 32, height: 32, alignment: .center)
                .frame(maxWidth: .infinity, minHeight: dayCellHeight, alignment: .top)
        }
    }

    private func firstDay(of month: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month
    }

    /// 토·일요일과 공휴일은 날짜 숫자를 공휴일 색으로 칠합니다.
    private func dayNumberColor(day: Int, month: Date) -> Color {
        let date = calendar.date(bySetting: .day, value: day, of: firstDay(of: month)) ?? firstDay(of: month)
        let isWeekend = [1, 7].contains(calendar.component(.weekday, from: date))
        return isWeekend || KoreanHoliday.isHoliday(date) ? MoilColor.holiday : MoilColor.textPrimary
    }

    private func calendarDay(_ day: Int, month: Date, events: [CalendarEvent]) -> some View {
        let isSelected = selectedDay == day && calendar.isDate(selectedDayMonth, equalTo: month, toGranularity: .month)
        let isToday = calendar.isDateInToday(calendar.date(bySetting: .day, value: day, of: firstDay(of: month)) ?? firstDay(of: month))
        let hiddenEventCount = max(events.count - maxVisibleEventsPerDay, 0)
        return Button {
            scheduleDraftDay = day
            scheduleDraftMonth = month
            selectedDay = day
            selectedDayMonth = month
            if events.isEmpty {
                isScheduleComposerPresented = true
            } else {
                isDaySchedulePresented = true
            }
        } label: {
            VStack(alignment: .center, spacing: 8) {
                // 오늘은 선택 여부와 상관없이 항상 채운 동그라미로 표시하고,
                // 다른 날을 고르면 그 날에는 테두리 동그라미만 그려 오늘 표시가 사라지지 않게 합니다.
                Text("\(day)")
                    .font(isToday ? MoilTypography.bold(15) : MoilTypography.regular(15))
                    .foregroundStyle(isToday ? Color.white : dayNumberColor(day: day, month: month))
                    .frame(width: 32, height: 32, alignment: .center)
                    .background(isToday ? MoilColor.primary : .clear)
                    .clipShape(Circle())
                    .overlay {
                        if isSelected && !isToday {
                            Circle().strokeBorder(MoilColor.primary, lineWidth: 1.5)
                        }
                    }
                // 일정 칩끼리 너무 붙어 있으면 서로 구분이 어려워, 칩 사이를 조금 띄웁니다.
                VStack(spacing: 4) {
                    ForEach(events.prefix(maxVisibleEventsPerDay)) { event in
                        eventChip(event, day: day, month: month)
                    }
                    if hiddenEventCount > 0 {
                        Text("+\(hiddenEventCount)")
                            .font(MoilTypography.semibold(10))
                            .foregroundStyle(MoilColor.textSecondary)
                            .padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityLabel("일정 \(hiddenEventCount)개 더 있음")
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: dayCellHeight, alignment: .top)
        }
        // 날짜를 탭했을 때 선택 표시는 날짜 동그라미에만 나타나야 하는데, 기본 버튼 스타일은
        // 탭하는 순간 라벨 전체(일정 칩까지)가 같이 옅어지는 눌림 효과를 줘서 일정도
        // "선택된 것처럼" 보였습니다. 눌림 효과를 없애 날짜만 반응하게 합니다.
        .buttonStyle(NoPressHighlightButtonStyle())
    }

    private func eventChip(_ event: CalendarEvent, day: Int, month: Date) -> some View {
        let currentDate = calendar.date(bySetting: .day, value: day, of: firstDay(of: month)) ?? firstDay(of: month)
        let weekday = calendar.component(.weekday, from: currentDate)
        // 기간 일정은 주를 넘길 때마다 새로운 한 줄의 일정 바로 시작합니다.
        let startsSegment = event.starts(on: currentDate) || weekday == calendar.firstWeekday
        let endsSegment = event.ends(on: currentDate) || weekday == 7
        return Text(startsSegment ? event.shortTitle : "")
            .font(MoilTypography.regular(10))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 4)
            // 단일·기간 일정 모두 같은 칩 규격을 사용해 여러 일정이 쌓여도 정렬이 유지됩니다.
            // 하루짜리 일정은 날짜 숫자와 같은 가운데에, 여러 날 일정은 시작 칸 왼쪽에 제목을 둡니다.
            .frame(maxWidth: .infinity, minHeight: 18, maxHeight: 18, alignment: startsSegment && endsSegment ? .center : .leading)
            .background(event.color.opacity(0.45))
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: startsSegment ? 4 : 0,
                    bottomLeadingRadius: startsSegment ? 4 : 0,
                    bottomTrailingRadius: endsSegment ? 4 : 0,
                    topTrailingRadius: endsSegment ? 4 : 0
                )
            )
            // 옆 날짜 칩과 맞붙어 한 덩어리로 보이지 않게, 일정이 시작·끝나는 쪽만 살짝 띄웁니다.
            // 기간 일정이 이어지는 쪽은 붙여 둬서 한 줄로 이어져 보이게 합니다.
            .padding(.leading, startsSegment ? 2 : 0)
            .padding(.trailing, endsSegment ? 2 : 0)
    }

}

/// 기본 Button 눌림 효과(라벨 전체가 옅어짐)를 없애, 날짜 칸을 탭해도 그 안의
/// 일정 칩들은 반응하지 않고 우리가 직접 그리는 선택 표시(날짜 동그라미)만 보이게 합니다.
private struct NoPressHighlightButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct CalendarEvent: Identifiable {
    /// 좁은 날짜 칸에서 말줄임표가 생기지 않도록 공백 포함 앞 여섯 글자만 씁니다.
    var shortTitle: String { String(title.prefix(6)) }

    let id: String
    let day: Int
    let owner: String
    let title: String
    let date: String
    let endDate: String
    let color: Color
    let isAllDay: Bool
    let startTime: String?
    let endTime: String?
    let location: String?
    let memo: String?
    let memberIDs: [Int]
    let isAttending: Bool
    let attendingCount: Int

    init?(remote: MoilRemoteEvent) {
        guard let normalizedDate = MoilCalendarDate.normalizedString(from: remote.date),
              let eventDay = MoilCalendarDate.day(from: normalizedDate) else { return nil }
        id = remote.id
        day = eventDay
        owner = remote.ownerName ?? "나"
        title = remote.title
        date = normalizedDate
        let normalizedEnd = remote.endDate.flatMap(MoilCalendarDate.normalizedString(from:)) ?? normalizedDate
        // 종일 일정의 종료 자정은 API에서 다음 날로 저장되므로 화면에서는 전날까지 표시합니다.
        endDate = remote.isAllDay
            ? (MoilCalendarDate.previousDayString(from: normalizedEnd) ?? normalizedDate)
            : normalizedEnd
        color = MoilAvatarColor.color(for: remote.colorId)
        isAllDay = remote.isAllDay
        startTime = remote.startTime
        endTime = remote.endTime
        location = remote.location
        memo = remote.memo
        memberIDs = remote.members.compactMap { $0.id.flatMap(Int.init) }
        isAttending = remote.myAttendanceStatus == "ATTENDING"
        attendingCount = remote.attendingCount ?? 0
    }

    func dates(in month: Date) -> [Date] {
        guard let start = MoilCalendarDate.date(from: date),
              let end = MoilCalendarDate.date(from: endDate) else { return [] }
        let first = Calendar.current.date(from: Calendar.current.dateComponents([.year, .month], from: month)) ?? month
        guard let last = Calendar.current.date(byAdding: DateComponents(month: 1, day: -1), to: first) else { return [] }
        let visibleStart = max(start, first)
        let visibleEnd = min(max(end, start), last)
        guard visibleStart <= visibleEnd else { return [] }
        return stride(from: visibleStart, through: visibleEnd, by: 86_400).map { $0 }
    }

    func starts(on date: Date) -> Bool {
        guard let start = MoilCalendarDate.date(from: self.date) else { return false }
        return Calendar.current.isDate(start, inSameDayAs: date)
    }

    func ends(on date: Date) -> Bool {
        guard let end = MoilCalendarDate.date(from: endDate) else { return false }
        return Calendar.current.isDate(end, inSameDayAs: date)
    }
}

/// API의 `yyyy-MM-dd` 값과 ISO-8601 날짜 시간을 모두 로컬 달력 날짜로 정규화합니다.
/// 서버가 UTC 날짜 시간을 반환해도 화면과 다음 수정 요청에서 하루가 밀리지 않게 합니다.
private enum MoilCalendarDate {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    static func string(year: Int, month: Int, day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func string(from date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return string(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    static func date(from value: String) -> Date? {
        guard let components = dateOnlyComponents(from: value) else { return nil }
        return calendar.date(from: DateComponents(year: components.year, month: components.month, day: components.day))
    }

    static func normalizedString(from value: String) -> String? {
        if let dateOnly = dateOnlyComponents(from: value) {
            return string(year: dateOnly.year, month: dateOnly.month, day: dateOnly.day)
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: value) ?? {
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: value)
        }() ?? localDate(from: value)
        guard let date else { return nil }

        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month, let day = components.day else { return nil }
        return string(year: year, month: month, day: day)
    }

    static func day(from date: String) -> Int? {
        dateOnlyComponents(from: date)?.day
    }

    static func nextDayString(from value: String) -> String? {
        guard let components = dateOnlyComponents(from: value),
              let date = calendar.date(from: DateComponents(year: components.year, month: components.month, day: components.day)),
              let nextDay = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        let nextComponents = calendar.dateComponents([.year, .month, .day], from: nextDay)
        guard let year = nextComponents.year, let month = nextComponents.month, let day = nextComponents.day else { return nil }
        return string(year: year, month: month, day: day)
    }

    static func previousDayString(from value: String) -> String? {
        guard let date = date(from: value), let previous = calendar.date(byAdding: .day, value: -1, to: date) else { return nil }
        return string(from: previous)
    }

    private static func dateOnlyComponents(from value: String) -> (year: Int, month: Int, day: Int)? {
        // 서버가 `yyyy-MM-dd` 또는 `yyyy-MM-ddTHH:mm:ssZ`를 반환해도
        // 원문 날짜를 우선 사용해 UTC 변환으로 전날로 밀리는 일을 막습니다.
        let datePrefix = String(value.prefix(10))
        let parts = datePrefix.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]),
              (1...12).contains(month),
              (1...31).contains(day) else { return nil }
        return (year, month, day)
    }

    private static func localDate(from value: String) -> Date? {
        let formats = ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"]

        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = .autoupdatingCurrent
            formatter.dateFormat = format

            if let date = formatter.date(from: value) {
                return date
            }
        }

        return nil
    }
}

/// 한국 관공서 공휴일(대체공휴일 포함)을 계산합니다. 서버에 공휴일 API가 없어 앱에서 직접 구합니다.
/// 음력 공휴일(설날·부처님오신날·추석)은 기기 달력의 음력 변환을 쓰고, 선거일 같은
/// 임시공휴일은 미리 알 수 없어 포함하지 않습니다.
private enum KoreanHoliday {
    /// 대체공휴일 규칙이 공휴일 종류마다 달라 종류를 함께 들고 다닙니다.
    private enum Kind {
        /// 1월 1일, 현충일: 대체공휴일이 없습니다.
        case plain
        /// 국경일·부처님오신날·성탄절: 토·일요일과 겹치면 대체공휴일이 생깁니다.
        case weekendSubstitute
        /// 어린이날: 토·일요일이나 다른 공휴일과 겹치면 대체공휴일이 생깁니다.
        case childrensDay
        /// 설날·추석 연휴: 일요일이나 다른 공휴일과 겹치면 연휴 다음 날에 대체공휴일이 생깁니다.
        case lunarBreak(id: Int)
    }

    /// 한 해치 계산에 음력 변환이 365번 들어가므로 연도별로 한 번만 계산해 둡니다.
    private static var cache: [Int: Set<DateComponents>] = [:]

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    /// 한국 음력(단기) 달력을 씁니다. 중국 음력은 기준 시간대가 한 시간 달라 가끔 하루씩
    /// 어긋나므로(예: 2027년 설날), `Calendar.Identifier.dangi`가 없는 iOS 26 미만에서도
    /// 식별자로 단기 달력을 찾고, 그래도 없을 때만 중국 음력으로 대신합니다.
    private static var lunarCalendar: Calendar {
        var lunar = NSCalendar(identifier: NSCalendar.Identifier("dangi")).map { $0 as Calendar }
            ?? Calendar(identifier: .chinese)
        lunar.timeZone = .autoupdatingCurrent
        return lunar
    }

    static func isHoliday(_ date: Date) -> Bool {
        let key = dayKey(date)
        guard let year = key.year else { return false }
        return holidays(in: year).contains(key)
    }

    static func holidays(in year: Int) -> Set<DateComponents> {
        if let cached = cache[year] { return cached }
        let calendar = calendar
        func date(_ month: Int, _ day: Int) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        func adding(_ days: Int, to date: Date) -> Date? {
            calendar.date(byAdding: .day, value: days, to: date)
        }

        var entries: [(date: Date, kind: Kind)] = []
        for (month, day) in [(1, 1), (6, 6)] {
            if let value = date(month, day) { entries.append((value, .plain)) }
        }
        for (month, day) in [(3, 1), (8, 15), (10, 3), (10, 9), (12, 25)] {
            if let value = date(month, day) { entries.append((value, .weekendSubstitute)) }
        }
        if let value = date(5, 5) { entries.append((value, .childrensDay)) }

        let lunar = lunarDates(in: year)
        if let buddha = lunar.buddha { entries.append((buddha, .weekendSubstitute)) }
        for (id, center) in [lunar.seollal, lunar.chuseok].enumerated() {
            guard let center else { continue }
            for offset in -1...1 {
                if let value = adding(offset, to: center) { entries.append((value, .lunarBreak(id: id))) }
            }
        }

        var result = Set(entries.map { dayKey($0.date) })
        func isWeekend(_ date: Date) -> Bool { [1, 7].contains(calendar.component(.weekday, from: date)) }
        func isSunday(_ date: Date) -> Bool { calendar.component(.weekday, from: date) == 1 }
        /// 같은 날짜에 다른 종류의 공휴일이 또 있는지 봅니다. 설날 연휴처럼 같은 묶음끼리는 겹침으로 치지 않습니다.
        func overlapsOtherHoliday(_ index: Int) -> Bool {
            let entry = entries[index]
            return entries.indices.contains { other in
                guard other != index, calendar.isDate(entries[other].date, inSameDayAs: entry.date) else { return false }
                if case .lunarBreak(let a) = entry.kind, case .lunarBreak(let b) = entries[other].kind { return a != b }
                return true
            }
        }

        // 대체공휴일은 "다음 첫 번째 비공휴일"이라 앞에서 정한 대체공휴일도 피해야 하므로 날짜순으로 정합니다.
        var substituteBases: [Date] = []
        for index in entries.indices.sorted(by: { entries[$0].date < entries[$1].date }) {
            let entry = entries[index]
            switch entry.kind {
            case .plain:
                break
            case .weekendSubstitute:
                if isWeekend(entry.date) { substituteBases.append(entry.date) }
            case .childrensDay:
                if isWeekend(entry.date) || overlapsOtherHoliday(index) { substituteBases.append(entry.date) }
            case .lunarBreak(let id):
                // 연휴 중 여러 날이 겹쳐도 겹친 날 수만큼 연휴 끝 다음에 이어 붙입니다.
                if isSunday(entry.date) || overlapsOtherHoliday(index) {
                    let lastDay = entries.filter {
                        if case .lunarBreak(let other) = $0.kind { return other == id }
                        return false
                    }.map(\.date).max() ?? entry.date
                    substituteBases.append(lastDay)
                }
            }
        }
        for base in substituteBases.sorted() {
            var candidate = adding(1, to: base)
            while let value = candidate, isWeekend(value) || result.contains(dayKey(value)) {
                candidate = adding(1, to: value)
            }
            if let candidate { result.insert(dayKey(candidate)) }
        }

        cache[year] = result
        return result
    }

    /// 양력 한 해를 하루씩 음력으로 바꿔 설날(1/1)·부처님오신날(4/8)·추석(8/15)을 찾습니다.
    private static func lunarDates(in year: Int) -> (seollal: Date?, buddha: Date?, chuseok: Date?) {
        let calendar = calendar
        let lunar = lunarCalendar
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let dayCount = calendar.range(of: .day, in: .year, for: start)?.count else { return (nil, nil, nil) }
        var seollal: Date?, buddha: Date?, chuseok: Date?
        for offset in 0..<dayCount {
            guard let value = calendar.date(byAdding: .day, value: offset, to: start) else { continue }
            let parts = lunar.dateComponents([.month, .day, .isLeapMonth], from: value)
            guard parts.isLeapMonth != true else { continue }
            switch (parts.month, parts.day) {
            case (1, 1): seollal = value
            case (4, 8): buddha = value
            case (8, 15): chuseok = value
            default: break
            }
        }
        return (seollal, buddha, chuseok)
    }

    private static func dayKey(_ date: Date) -> DateComponents {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return DateComponents(year: parts.year, month: parts.month, day: parts.day)
    }
}

#Preview("캘린더") {
    CalendarView()
        .environmentObject(MoilGroupStore())
        .environmentObject(MoilSessionStore())
        .environmentObject(MoilEventStore())
}

private struct DayScheduleSheet: View {
    let day: Int
    let dateTitle: String
    /// 고른 날짜가 오늘일 때만 '오늘' 표시를 붙입니다(전에는 어느 날짜든 항상 붙었습니다).
    let isToday: Bool
    let events: [CalendarEvent]
    let avatarColors: (CalendarEvent) -> [Color]
    let onAdd: () -> Void
    let onSelect: (CalendarEvent) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // 다른 팝업과 같은 피라미드 배치: 날짜는 위 가운데, 추가 버튼은 아래 줄 오른쪽입니다.
            MoilSheetHeader(
                title: dateTitle,
                subtitle: isToday ? "오늘" : nil,
                trailing: .add(action: onAdd)
            )

            if events.isEmpty {
                VStack(spacing: 8) {
                    Text("등록된 일정이 없어요")
                        .font(MoilTypography.semibold(16))
                        .foregroundStyle(MoilColor.textPrimary)
                    Text("오른쪽 위 + 버튼으로 일정을 추가해보세요")
                        .font(MoilTypography.regular(13))
                        .foregroundStyle(MoilColor.textSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 40)
            }

            // 한 줄 높이가 커서 일정이 몇 개만 넘어도 고정 높이 시트 밖으로 잘렸습니다.
            // 목록만 스크롤되게 해 날짜 제목과 추가 버튼은 위에 고정합니다.
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(events) { event in
                        Button { onSelect(event) } label: {
                            HStack(spacing: 14) {
                                Circle().fill(event.color).frame(width: 10, height: 10)
                                Text(event.isAllDay ? "하루 종일" : "\(event.startTime ?? "09:00")\n\(event.endTime ?? "")")
                                    .font(MoilTypography.regular(13))
                                    .foregroundStyle(MoilColor.textSecondary)
                                    .multilineTextAlignment(.leading)
                                    .frame(width: 46, alignment: .leading)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(event.title)
                                        .font(MoilTypography.bold(16))
                                        .foregroundStyle(MoilColor.textPrimary)
                                        .lineLimit(2)
                                    if let summary = summary(for: event) {
                                        Text(summary)
                                            .font(MoilTypography.regular(13))
                                            .foregroundStyle(MoilColor.textSecondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 8)
                                AvatarDots(colors: avatarColors(event))
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(MoilColor.textPrimary)
                            }
                            .padding(.horizontal, 28)
                            .frame(minHeight: 110)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.horizontal, 28)
                    }
                }
            }
        }
        .moilSheetBackground()
    }

    /// 상세를 열지 않아도 알 수 있게 위치와 메모 첫 줄을 한 줄로 이어 보여줍니다. 둘 다 없으면 생략합니다.
    private func summary(for event: CalendarEvent) -> String? {
        let memoFirstLine = event.memo?
            .split(whereSeparator: \.isNewline)
            .first
            .map(String.init)?
            .nilIfBlank
        let parts = [event.location?.nilIfBlank, memoFirstLine].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// 일정 참여자를 색 동그라미 대신 프로필 얼굴(MoilAvatar)로 겹쳐 보여줍니다.
private struct AvatarDots: View {
    let colors: [Color]
    var body: some View {
        HStack(spacing: -6) {
            ForEach(Array(colors.prefix(3).enumerated()), id: \.offset) { _, color in
                MoilAvatar(color: color, size: 26)
                    .overlay { Circle().stroke(MoilColor.surface, lineWidth: 2) }
            }
        }
    }
}

private struct ScheduleComposerView: View {
    @Environment(\.dismiss) private var dismiss
    let members: [MoilRemoteMember]
    let onSave: (Date, Date, String, Bool, String?, String?, String?, String?, [String]) -> Void
    @State private var title = ""
    @State private var isAllDay = false
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var startTime: Date
    @State private var endTime: Date
    @State private var location = ""
    @State private var memo = ""
    /// 날짜·시간·위치·메모 입력을 별도 시트로 새로 띄우면 그 시트 높이가 더 작아서 팝업이 순간
    /// 낮아지는 것처럼 보였습니다. 대신 같은 고정 높이 시트 안에서 내용만 바꿔 보여줍니다.
    @State private var composerMode: ComposerMode = .form
    @State private var selectedMemberIDs: Set<String>

    init(
        initialDate: Date,
        members: [MoilRemoteMember],
        onSave: @escaping (Date, Date, String, Bool, String?, String?, String?, String?, [String]) -> Void
    ) {
        self.members = members
        self.onSave = onSave
        let currentUser = members.filter(\.isMe).map(\.id)
        _selectedMemberIDs = State(initialValue: Set(currentUser.isEmpty ? members.prefix(1).map(\.id) : currentUser))
        _startTime = State(initialValue: Self.time(hour: 9))
        _endTime = State(initialValue: Self.time(hour: 10))
        _startDate = State(initialValue: initialDate)
        _endDate = State(initialValue: initialDate)
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !trimmedTitle.isEmpty && !selectedMemberIDs.isEmpty
    }

    var body: some View {
        ZStack {
            switch composerMode {
            case .form:
                formContent
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(x: -24)),
                        removal: .opacity.combined(with: .offset(x: -24))
                    ))
            case .date:
                ScheduleDateRangeInputSheet(
                    startDate: $startDate,
                    endDate: $endDate,
                    onClose: { composerMode = .form }
                )
                .transition(.opacity.combined(with: .offset(x: 24)))
            case .time:
                ScheduleTimeInputSheet(
                    startTime: $startTime,
                    endTime: $endTime,
                    onClose: { composerMode = .form }
                )
                .transition(.opacity.combined(with: .offset(x: 24)))
            case .location:
                ScheduleTextInputSheet(
                    title: "위치",
                    placeholder: "위치를 입력하세요",
                    text: $location,
                    allowsMultipleLines: false,
                    onClose: { composerMode = .form }
                )
                .transition(.opacity.combined(with: .offset(x: 24)))
            case .memo:
                ScheduleTextInputSheet(
                    title: "메모",
                    placeholder: "메모를 입력하세요",
                    text: $memo,
                    allowsMultipleLines: true,
                    onClose: { composerMode = .form }
                )
                .transition(.opacity.combined(with: .offset(x: 24)))
            }
        }
        // 폼과 날짜·시간·위치·메모 입력 화면이 툭 바뀌지 않도록, 옆으로 살짝 밀리며 겹쳐 전환합니다.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .transition(.identity)
        .animation(MoilMotion.page, value: composerMode)
        .moilSheetBackground()
        // 입력 화면도 같은 시트 안이라, 쓸어내리면 작성 중인 일정 전체가 닫혔습니다.
        // 폼이 아닐 때는 취소/완료로만 돌아가게 막습니다.
        .interactiveDismissDisabled(composerMode != .form)
    }

    private var formContent: some View {
        VStack(spacing: 0) {
            MoilSheetHeader(
                title: "새 일정",
                leading: .cancel(action: dismiss.callAsFunction),
                trailing: .confirm("저장", isEnabled: canSave) {
                    onSave(
                        startDate,
                        endDate,
                        trimmedTitle,
                        isAllDay,
                        isAllDay ? nil : Self.timeString(startTime),
                        isAllDay ? nil : Self.timeString(endTime),
                        location.nilIfBlank,
                        memo.nilIfBlank,
                        Array(selectedMemberIDs)
                    )
                    dismiss()
                }
            )

            ScrollView {
                VStack(spacing: 0) {
                    TextField("일정 제목", text: $title)
                        .moilField(background: MoilColor.popupField)
                        .padding(.bottom, 8)

                    ScheduleRow(title: "날짜", value: Self.displayDateRange(start: startDate, end: endDate))
                        .contentShape(Rectangle())
                        .onTapGesture {
                            composerMode = .date
                        }
                    HStack {
                        Text("하루 종일").font(MoilTypography.regular(15))
                        Spacer()
                        Toggle("하루 종일", isOn: $isAllDay)
                            .labelsHidden()
                            .tint(MoilColor.primary)
                    }
                    .frame(height: 46)
                    .overlay(alignment: .bottom) { Divider() }

                    if !isAllDay {
                        ScheduleRow(title: "시간", value: Self.displayTimeRange(start: startTime, end: endTime))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                composerMode = .time
                            }
                    }

                    ScheduleRow(title: "위치", value: location.nilIfBlank ?? "추가", secondary: location.nilIfBlank == nil)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            composerMode = .location
                        }

                    ScheduleRow(title: "메모", value: memo.nilIfBlank ?? "추가", secondary: memo.nilIfBlank == nil)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            composerMode = .memo
                        }

                    VStack(alignment: .leading, spacing: 18) {
                        Text("누구와 공유할까요")
                            .font(MoilTypography.semibold(13))
                            .foregroundStyle(MoilColor.textSecondary)
                        HStack(spacing: 14) {
                            ForEach(members) { member in
                                Button { toggle(member.id) } label: {
                                    VStack(spacing: 6) {
                                        MoilAvatar(colorId: member.colorId, imagePath: member.imagePath, size: 44)
                                            .overlay { Circle().stroke(selectedMemberIDs.contains(member.id) ? MoilColor.primary : .clear, lineWidth: 3).padding(-4) }
                                        Text(member.nickname).font(MoilTypography.regular(11)).foregroundStyle(MoilColor.textSecondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 24)
                }
                .padding(.horizontal, MoilSheetHeader.horizontalPadding)
            }
        }
    }

    private func toggle(_ memberID: String) {
        if selectedMemberIDs.contains(memberID) { selectedMemberIDs.remove(memberID) } else { selectedMemberIDs.insert(memberID) }
    }

    private static func time(hour: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
    }

    private static func timeString(_ date: Date) -> String {
        date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    private static func displayTimeRange(start: Date, end: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "a h:mm"
        let endFormatter = DateFormatter()
        endFormatter.locale = Locale(identifier: "ko_KR")
        endFormatter.dateFormat = "h:mm"
        return "\(formatter.string(from: start)) – \(endFormatter.string(from: end))"
    }

    private static func displayDateRange(start: Date, end: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월 d일"
        let normalizedEnd = max(start, end)
        return Calendar.current.isDate(start, inSameDayAs: normalizedEnd)
            ? formatter.string(from: start)
            : "\(formatter.string(from: start)) – \(formatter.string(from: normalizedEnd))"
    }
}

/// 캘린더 팝업 머리 영역 여백입니다. 끌기 표시줄과 취소/완료 줄, 그리고 첫 입력칸 사이를 띄웁니다.
private enum ComposerMode {
    case form
    case date
    case time
    case location
    case memo
}

/// 위치·메모 입력 화면입니다. 날짜·시간 입력과 같은 머리 영역과 여백을 쓰고,
/// 완료를 눌렀을 때만 입력한 내용을 반영해 취소하면 이전 값이 그대로 남습니다.
private struct ScheduleTextInputSheet: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let allowsMultipleLines: Bool
    let onClose: () -> Void
    @State private var draft: String
    @FocusState private var isFocused: Bool

    init(title: String, placeholder: String, text: Binding<String>, allowsMultipleLines: Bool, onClose: @escaping () -> Void) {
        self.title = title
        self.placeholder = placeholder
        _text = text
        self.allowsMultipleLines = allowsMultipleLines
        self.onClose = onClose
        _draft = State(initialValue: text.wrappedValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            MoilSheetHeader(
                title: title,
                leading: .cancel(action: onClose),
                trailing: .confirm {
                    text = draft
                    onClose()
                }
            )

            TextField(placeholder, text: $draft, axis: allowsMultipleLines ? .vertical : .horizontal)
                .lineLimit(allowsMultipleLines ? 3...6 : 1...1)
                // 여러 줄 입력칸은 글자가 칸 위쪽에 붙어 보여, 한 줄 입력칸과 같은 위아래 여백을 줍니다.
                .padding(.vertical, allowsMultipleLines ? 16 : 0)
                .moilField(background: MoilColor.popupField)
                .padding(.horizontal, MoilSheetHeader.horizontalPadding)
                .focused($isFocused)
                .onAppear { isFocused = true }
            Spacer()
        }
        .moilSheetBackground()
    }
}

private struct MonthYearPickerSheet: View {
    let onSelect: (Date) -> Void
    let onClose: () -> Void
    @State private var selectedYear: Int
    @State private var selectedMonth: Int

    private let calendar: Calendar
    private let years: [Int]

    init(displayedMonth: Date, onSelect: @escaping (Date) -> Void, onClose: @escaping () -> Void) {
        self.onSelect = onSelect
        self.onClose = onClose
        var koreanCalendar = Calendar(identifier: .gregorian)
        koreanCalendar.locale = Locale(identifier: "ko_KR")
        koreanCalendar.timeZone = .autoupdatingCurrent
        calendar = koreanCalendar
        let year = koreanCalendar.component(.year, from: displayedMonth)
        _selectedYear = State(initialValue: year)
        _selectedMonth = State(initialValue: koreanCalendar.component(.month, from: displayedMonth))
        years = Array((year - 15)...(year + 15))
    }

    var body: some View {
        VStack(spacing: 0) {
            MoilSheetHeader(
                title: "연도 및 월",
                leading: .cancel(action: onClose),
                trailing: .confirm {
                    if let date = calendar.date(from: DateComponents(year: selectedYear, month: selectedMonth, day: 1)) {
                        onSelect(date)
                    }
                }
            )

            HStack(spacing: 0) {
                Picker("연도", selection: $selectedYear) {
                    ForEach(years, id: \.self) { year in
                        Text(String(year) + "년").tag(year)
                    }
                }
                .pickerStyle(.wheel)
                Picker("월", selection: $selectedMonth) {
                    ForEach(1...12, id: \.self) { month in
                        Text(String(month) + "월").tag(month)
                    }
                }
                .pickerStyle(.wheel)
            }
            .labelsHidden()

            Spacer()
        }
        .moilSheetBackground()
    }
}

private struct ScheduleDateRangeInputSheet: View {
    @Binding var startDate: Date
    @Binding var endDate: Date
    let onClose: () -> Void
    @State private var displayedMonth: Date
    @State private var selectedDates: Set<DateComponents>

    private let calendar: Calendar
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    init(startDate: Binding<Date>, endDate: Binding<Date>, onClose: @escaping () -> Void) {
        _startDate = startDate
        _endDate = endDate
        self.onClose = onClose
        var koreanCalendar = Calendar(identifier: .gregorian)
        koreanCalendar.locale = Locale(identifier: "ko_KR")
        koreanCalendar.timeZone = .autoupdatingCurrent
        calendar = koreanCalendar
        let start = koreanCalendar.dateComponents([.year, .month, .day], from: startDate.wrappedValue)
        let end = koreanCalendar.dateComponents([.year, .month, .day], from: endDate.wrappedValue)
        _selectedDates = State(initialValue: Set([start, end]))
        _displayedMonth = State(initialValue: startDate.wrappedValue)
    }

    private var selectedDays: [Date] {
        selectedDates.compactMap { calendar.date(from: $0) }.sorted()
    }

    private var monthDays: Int {
        calendar.range(of: .day, in: .month, for: displayedMonth)?.count ?? 30
    }

    private var leadingBlankDays: Int {
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: displayedMonth)) ?? displayedMonth
        return (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
    }

    private var slotCount: Int {
        Int(ceil(Double(leadingBlankDays + monthDays) / 7)) * 7
    }

    var body: some View {
        VStack(spacing: 0) {
            MoilSheetHeader(
                title: "날짜",
                leading: .cancel(action: onClose),
                trailing: .confirm {
                    let days = selectedDays
                    if let first = days.first {
                        startDate = first
                        endDate = days.last ?? first
                    }
                    onClose()
                }
            )

            HStack {
                Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .frame(width: 40, height: 40)
                Spacer()
                Text(displayedMonth.formatted(.dateTime.year().month(.wide).locale(Locale(identifier: "ko_KR"))))
                    .font(MoilTypography.semibold(17))
                Spacer()
                Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                    .frame(width: 40, height: 40)
            }
            .foregroundStyle(MoilColor.textPrimary)
            .padding(.horizontal, 24)

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(["일", "월", "화", "수", "목", "금", "토"], id: \.self) { weekday in
                    Text(weekday)
                        .font(MoilTypography.semibold(12))
                        .foregroundStyle(MoilColor.textSecondary)
                }
                ForEach(0..<slotCount, id: \.self) { slot in
                    let day = slot - leadingBlankDays + 1
                    if (1...monthDays).contains(day), let date = date(for: day) {
                        dayButton(date: date, day: day)
                    } else {
                        Color.clear.frame(height: 38)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 12)

            Text(selectionHint)
                .font(MoilTypography.regular(13))
                .foregroundStyle(MoilColor.textSecondary)
                .padding(.top, 18)
            Spacer()
        }
        .moilSheetBackground()
    }

    private var selectionHint: String {
        switch selectedDays.count {
        case 0: "날짜를 선택해주세요"
        case 1: "다른 날짜를 선택하면 기간 일정이 됩니다"
        default: "선택된 날짜를 다시 누르면 선택이 해제됩니다"
        }
    }

    private func date(for day: Int) -> Date? {
        calendar.date(bySetting: .day, value: day, of: displayedMonth)
    }

    private func dayButton(date: Date, day: Int) -> some View {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let isSelected = selectedDates.contains(components)
        let isInRange = selectedDays.count == 2 && date >= selectedDays[0] && date <= selectedDays[1]
        return Button { toggle(date) } label: {
            Text("\(day)")
                .font(MoilTypography.regular(15))
                .foregroundStyle(isSelected ? Color.white : MoilColor.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(isSelected ? MoilColor.primary : (isInRange ? MoilColor.primary.opacity(0.18) : .clear))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ date: Date) {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        if selectedDates.contains(components) {
            selectedDates.remove(components)
        } else if selectedDates.count < 2 {
            selectedDates.insert(components)
        } else {
            selectedDates = [components]
        }
    }

    private func moveMonth(_ value: Int) {
        displayedMonth = calendar.date(byAdding: .month, value: value, to: displayedMonth) ?? displayedMonth
    }
}

private struct ScheduleTimeInputSheet: View {
    @Binding var startTime: Date
    @Binding var endTime: Date
    let onClose: () -> Void
    @State private var isEditingEndTime = false

    var body: some View {
        VStack(spacing: 0) {
            MoilSheetHeader(title: "시간", leading: .cancel(action: onClose), trailing: .confirm(action: onClose))

            HStack(spacing: 10) {
                timeOption(title: "시작 시간", value: displayTime(startTime), isSelected: !isEditingEndTime) {
                    isEditingEndTime = false
                }
                timeOption(title: "종료 시간", value: displayTime(endTime), isSelected: isEditingEndTime) {
                    isEditingEndTime = true
                }
            }
            .padding(.horizontal, MoilSheetHeader.horizontalPadding)

            Group {
                if isEditingEndTime {
                    DatePicker("종료 시간", selection: $endTime, in: startTime..., displayedComponents: .hourAndMinute)
                } else {
                    DatePicker("시작 시간", selection: $startTime, displayedComponents: .hourAndMinute)
                }
            }
            .labelsHidden()
            .datePickerStyle(.wheel)
            .frame(height: 180)
            .clipped()
            .padding(.top, 16)
            Spacer()
        }
        .moilSheetBackground()
    }

    private func timeOption(title: String, value: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(MoilTypography.regular(13))
                Text(value).font(MoilTypography.semibold(17))
            }
            .foregroundStyle(isSelected ? MoilColor.textPrimary : MoilColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(isSelected ? MoilColor.textPrimary.opacity(0.12) : MoilColor.textPrimary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? MoilColor.textSecondary.opacity(0.45) : .clear, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func displayTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "a h:mm"
        return formatter.string(from: date)
    }
}

private extension String {
    var nilIfBlank: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

private struct EventEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let event: CalendarEvent
    let avatarColors: [Color]
    /// 참석(true)/취소(false)를 서버에 저장하고 성공 여부를 돌려줍니다.
    let onSetAttendance: (Bool) async -> Bool
    /// 참석을 누른 멤버들의 프로필 색을 불러옵니다. 실패하면 nil입니다.
    let onLoadAttendees: () async -> [Color]?
    let onSave: (EventEdit) -> Void
    let onDelete: () -> Void
    @State private var title: String
    @State private var isEditing = false
    @State private var editIsAllDay: Bool
    @State private var editStartDate: Date
    @State private var editEndDate: Date
    @State private var editStartTime: Date
    @State private var editEndTime: Date
    /// 수정 모드에서는 날짜·시간 입력이 늘어나 시트를 키웁니다.
    @State private var detent: PresentationDetent = EventEditorView.viewDetent
    private static let viewDetent = PresentationDetent.height(520)
    private static let editDetent = PresentationDetent.height(660)
    @State private var isAttending: Bool
    @State private var attendingCount: Int
    @State private var isSubmittingAttendance = false
    @State private var attendeeColors: [Color] = []
    @State private var isConfirmingDelete = false

    init(
        event: CalendarEvent,
        avatarColors: [Color],
        onSetAttendance: @escaping (Bool) async -> Bool,
        onLoadAttendees: @escaping () async -> [Color]?,
        onSave: @escaping (EventEdit) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.event = event
        self.avatarColors = avatarColors
        self.onSetAttendance = onSetAttendance
        self.onLoadAttendees = onLoadAttendees
        self.onSave = onSave
        self.onDelete = onDelete
        _title = State(initialValue: event.title)
        let start = MoilCalendarDate.date(from: event.date) ?? .now
        _editIsAllDay = State(initialValue: event.isAllDay)
        _editStartDate = State(initialValue: start)
        _editEndDate = State(initialValue: MoilCalendarDate.date(from: event.endDate) ?? start)
        _editStartTime = State(initialValue: EventEdit.time(from: event.startTime ?? "09:00"))
        _editEndTime = State(initialValue: EventEdit.time(from: event.endTime ?? "10:00"))
        _isAttending = State(initialValue: event.isAttending)
        _attendingCount = State(initialValue: event.attendingCount)
    }

    /// 화면은 바로 바꾸고 서버 저장은 뒤에서 합니다. 실패하면 원래 상태로 되돌리고,
    /// 저장 중에는 추가 탭을 무시해 요청이 겹치지 않게 합니다.
    private func toggleAttendance() {
        guard !isSubmittingAttendance else { return }
        isSubmittingAttendance = true
        let target = !isAttending
        isAttending = target
        attendingCount = max(0, attendingCount + (target ? 1 : -1))
        Task {
            let succeeded = await onSetAttendance(target)
            if succeeded {
                await reloadAttendees()
            } else {
                isAttending = !target
                attendingCount = max(0, attendingCount + (target ? -1 : 1))
            }
            isSubmittingAttendance = false
        }
    }

    /// 서버에서 참석자를 다시 받아 얼굴과 "참석 N명"을 같은 기준으로 맞춥니다.
    /// 불러오지 못하면 지금 보이는 얼굴과 숫자를 그대로 둡니다.
    private func reloadAttendees() async {
        guard let colors = await onLoadAttendees() else { return }
        attendeeColors = colors
        attendingCount = colors.count
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 시작이 끝보다 늦으면 저장할 수 없습니다(같은 날이면 시간까지 비교).
    private var isEditRangeValid: Bool {
        let calendar = Calendar.current
        let startDay = calendar.startOfDay(for: editStartDate)
        let endDay = calendar.startOfDay(for: editEndDate)
        if endDay < startDay { return false }
        if editIsAllDay || endDay > startDay { return true }
        return EventEdit.string(from: editEndTime) > EventEdit.string(from: editStartTime)
    }

    private var editForm: some View {
        VStack(spacing: 0) {
            Toggle("하루 종일", isOn: $editIsAllDay)
                .font(MoilTypography.regular(15))
                .tint(MoilColor.primary)
                .padding(.vertical, 8)
            Divider()
            editDateRow("시작", date: $editStartDate, time: $editStartTime)
            Divider()
            editDateRow("종료", date: $editEndDate, time: $editEndTime)
            if !isEditRangeValid {
                Text("종료가 시작보다 빠를 수 없어요.")
                    .font(MoilTypography.regular(12))
                    .foregroundStyle(MoilColor.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
            }
        }
        .onChange(of: editStartDate) { _, newValue in
            // 시작 날짜를 종료 뒤로 옮기면 종료도 같이 따라가게 합니다.
            if Calendar.current.startOfDay(for: editEndDate) < Calendar.current.startOfDay(for: newValue) {
                editEndDate = newValue
            }
        }
    }

    private func editDateRow(_ label: String, date: Binding<Date>, time: Binding<Date>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(MoilTypography.regular(15))
            Spacer()
            DatePicker(label, selection: date, displayedComponents: .date)
                .labelsHidden()
            if !editIsAllDay {
                DatePicker(label, selection: time, displayedComponents: .hourAndMinute)
                    .labelsHidden()
            }
        }
        .environment(\.locale, Locale(identifier: "ko_KR"))
        .padding(.vertical, 6)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label(event.owner, systemImage: "circle.fill")
                    .font(MoilTypography.regular(13))
                    .foregroundStyle(event.color)
                Spacer()
                Button(action: dismiss.callAsFunction) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MoilPressableStyle())
                .foregroundStyle(MoilColor.textSecondary)
                .accessibilityLabel("닫기")
            }
            .padding(.bottom, 18)

            if isEditing {
                TextField("일정 제목", text: $title)
                    .moilField(background: MoilColor.popupField)
                    .padding(.bottom, 12)
            } else {
                Text(event.title)
                    .font(MoilTypography.bold(24))
                    .foregroundStyle(MoilColor.textPrimary)
                    .padding(.bottom, 20)
            }

            if isEditing {
                editForm
                    .padding(.bottom, 8)
            } else {
                DetailRow(icon: "calendar", title: formattedDate, value: event.isAllDay ? "하루 종일" : timeTitle)
            }
            DetailRow(icon: "location", title: event.location ?? "위치 없음", value: event.location == nil ? nil : "지도")
            HStack(spacing: 10) {
                Image(systemName: "person.2")
                    .foregroundStyle(MoilColor.textSecondary)
                Text("참여자 \(max(event.memberIDs.count, 1))명")
                    .font(MoilTypography.regular(15))
                Spacer()
                AvatarDots(colors: avatarColors)
            }
            .padding(.vertical, 16)
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(MoilColor.textSecondary)
                Text("참석 \(attendingCount)명")
                    .font(MoilTypography.regular(15))
                Spacer()
                if !attendeeColors.isEmpty {
                    AvatarDots(colors: attendeeColors)
                }
                Button(action: toggleAttendance) {
                    Text(isAttending ? "취소하기" : "참석하기")
                        .font(MoilTypography.semibold(13))
                        .foregroundStyle(isAttending ? MoilColor.textPrimary : Color.white)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(isAttending ? MoilColor.textPrimary.opacity(0.1) : MoilColor.primary)
                        .clipShape(Capsule())
                }
                // 기본 버튼 스타일은 손을 뗄 때 눌림 표시를 애니메이션으로 되돌리는데, 같은 순간
                // 바뀌는 글자·배경색까지 그 애니메이션에 섞여 서서히 바뀝니다. 즉시 바뀌도록 뺍니다.
                .buttonStyle(NoPressHighlightButtonStyle())
            }
            .padding(.bottom, 16)
            Divider()
            Text("메모")
                .font(MoilTypography.regular(15))
                .foregroundStyle(MoilColor.textSecondary)
                .padding(.top, 18)
            Text(event.memo ?? "등록된 메모가 없어요.")
                .font(MoilTypography.regular(14))
                .foregroundStyle(event.memo == nil ? MoilColor.textTertiary : MoilColor.textPrimary)
                .padding(.top, 8)
            Spacer(minLength: 16)
            HStack(spacing: 12) {
                Button(isEditing ? "저장" : "수정") {
                    if isEditing {
                        onSave(EventEdit(
                            title: trimmedTitle,
                            isAllDay: editIsAllDay,
                            startDate: editStartDate,
                            endDate: editEndDate,
                            startTime: EventEdit.string(from: editStartTime),
                            endTime: EventEdit.string(from: editEndTime)
                        ))
                        dismiss()
                    } else {
                        withAnimation(MoilMotion.standard) {
                            isEditing = true
                            detent = Self.editDetent
                        }
                    }
                }
                .disabled(isEditing && (trimmedTitle.isEmpty || !isEditRangeValid))
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(MoilColor.textPrimary.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius: 12))
                .buttonStyle(MoilPressableStyle(scale: 0.98))
                // 한 번 잘못 눌러도 일정이 바로 지워지지 않도록 한 번 더 묻습니다.
                Button("삭제", role: .destructive) { isConfirmingDelete = true }
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(MoilColor.error.opacity(0.25)).clipShape(RoundedRectangle(cornerRadius: 12))
                    .buttonStyle(MoilPressableStyle(scale: 0.98))
            }
        }
        .confirmationDialog("이 일정을 삭제할까요?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("삭제", role: .destructive) { onDelete(); dismiss() }
            Button("취소", role: .cancel) { }
        } message: {
            Text("삭제한 일정은 되돌릴 수 없어요.")
        }
        .foregroundStyle(MoilColor.textPrimary)
        .padding(24)
        .moilSheetBackground()
        .presentationDetents(isEditing ? [Self.editDetent] : [Self.viewDetent], selection: $detent)
        .task { await reloadAttendees() }
    }

    private var formattedDate: String {
        let start = event.date.replacingOccurrences(of: "-", with: ".")
        guard event.endDate != event.date else { return start }
        return "\(start) – \(event.endDate.replacingOccurrences(of: "-", with: "."))"
    }
    private var timeTitle: String { "\(event.startTime ?? "09:00") – \(event.endTime ?? "10:00")" }
}

/// 일정 수정 화면에서 고친 값입니다. 시간은 서버 형식(`HH:mm`)으로 둡니다.
private struct EventEdit {
    let title: String
    let isAllDay: Bool
    let startDate: Date
    let endDate: Date
    let startTime: String
    let endTime: String

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func string(from time: Date) -> String { formatter.string(from: time) }

    static func time(from value: String) -> Date {
        formatter.date(from: String(value.prefix(5))) ?? .now
    }
}

private struct DetailRow: View {
    let icon: String
    let title: String
    let value: String?
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(MoilColor.textSecondary)
            Text(title).font(MoilTypography.regular(15)).foregroundStyle(MoilColor.textSecondary)
            Spacer()
            if let value { Text(value).font(MoilTypography.regular(14)).foregroundStyle(MoilColor.textTertiary) }
        }
        .padding(.vertical, 15)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct ScheduleRow: View {
    let title: String
    let value: String
    var secondary = false

    var body: some View {
        HStack {
            Text(title).font(MoilTypography.regular(15))
            Spacer()
            Text(value).font(MoilTypography.regular(15)).foregroundStyle(secondary ? MoilColor.textTertiary : MoilColor.textSecondary)
        }
        // 목록이 이미 좌우 18 여백 안에 있어, 여기서 여백을 또 주면 제목 입력칸·공유 문구보다
        // 글자가 안쪽으로 밀려 보였습니다. 바깥 여백 하나로 왼쪽 시작선을 맞춥니다.
        .frame(height: 46)
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct ScheduleSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var eventStore: MoilEventStore
    @EnvironmentObject private var sessionStore: MoilSessionStore
    let groupId: String?
    let month: String
    var onSelect: (CalendarEvent) -> Void = { _ in }
    @State private var query = ""
    @State private var errorMessage: String?
    /// fullScreenCover로 뜬 화면은 루트(MoilApp)의 preferredColorScheme를 항상 물려받지 않을 수 있어,
    /// 여기서도 같은 설정값을 직접 적용합니다.
    @AppStorage("moilDarkMode") private var isDarkMode = false

    private var events: [CalendarEvent] {
        eventStore.events(groupId: groupId, month: month).compactMap(CalendarEvent.init(remote:))
    }

    private var filteredEvents: [CalendarEvent] {
        guard !query.isEmpty else { return events }
        return events.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.owner.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                MoilSheetHeader(title: "일정 검색", leading: .back(action: dismiss.callAsFunction))
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(MoilColor.textTertiary)
                    TextField("제목·장소·이름으로 찾기", text: $query)
                }
                .moilField()
                .padding(.horizontal, MoilSheetHeader.horizontalPadding)

                if filteredEvents.isEmpty {
                    Spacer()
                    Image(systemName: "calendar.badge.exclamationmark")
                        .font(.system(size: 36, weight: .light))
                        .foregroundStyle(MoilColor.textTertiary)
                    Text("검색 결과가 없어요")
                        .font(MoilTypography.semibold(16))
                        .padding(.top, 12)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(filteredEvents) { event in
                                Button { onSelect(event) } label: {
                                    HStack(spacing: 12) {
                                        Circle().fill(event.color).frame(width: 10, height: 10)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(event.title).font(MoilTypography.semibold(16))
                                            Text("\(event.date) · \(event.owner)")
                                                .font(MoilTypography.regular(13))
                                                .foregroundStyle(MoilColor.textSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(MoilColor.textTertiary)
                                    }
                                    .padding(16)
                                    .background(MoilColor.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 16))
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(MoilColor.textPrimary)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .background(MoilColor.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(isDarkMode ? .dark : .light)
        .task(id: "\(groupId ?? "")-\(month)") {
            guard let groupId else { return }
            do {
                try await eventStore.load(groupId: groupId, month: month, using: sessionStore.service())
            } catch {
                guard !error.isRequestCancellation else { return }
                errorMessage = error.localizedDescription
            }
        }
        .alert("서버 오류", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("확인", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }
}
