import Foundation

nonisolated struct CronExpression: Equatable, Sendable {
    nonisolated enum FieldKind: Equatable, Sendable {
        case macro
        case second
        case minute
        case hour
        case dayOfMonth
        case month
        case dayOfWeek
        case year

        @MainActor
        var localizedName: String {
            switch self {
            case .macro:
                return L10n.string("Macro")
            case .second:
                return L10n.string("Second")
            case .minute:
                return L10n.string("Minute")
            case .hour:
                return L10n.string("Hour")
            case .dayOfMonth:
                return L10n.string("Day (Month)")
            case .month:
                return L10n.string("Month")
            case .dayOfWeek:
                return L10n.string("Day (Week)")
            case .year:
                return L10n.string("Year")
            }
        }
    }

    nonisolated struct FieldSummary: Equatable, Sendable {
        let kind: FieldKind
        let rawToken: String
        let meaning: String
        let isAtStartup: Bool

        @MainActor
        var localizedMeaning: String {
            isAtStartup ? L10n.string("At startup") : meaning
        }
    }

    let rawExpression: String
    let humanDescription: String
    let fields: [FieldSummary]

    var includesSecondsField: Bool {
        fields.contains { $0.kind == .second }
    }

    private let schedule: Schedule

    init?(_ text: String) {
        guard text.utf8.count <= 256 else {
            return nil
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) else {
            return nil
        }

        let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        switch tokens.count {
        case 1:
            guard let parsed = Self.parseMacro(tokens[0]) else {
                return nil
            }
            self.rawExpression = trimmed
            self.humanDescription = parsed.description
            self.fields = parsed.fields
            self.schedule = parsed.schedule

        case 5:
            guard let parsed = Self.parseFields(
                secondToken: nil,
                minuteToken: tokens[0],
                hourToken: tokens[1],
                dayOfMonthToken: tokens[2],
                monthToken: tokens[3],
                dayOfWeekToken: tokens[4],
                yearToken: nil
            ) else {
                return nil
            }
            self.rawExpression = trimmed
            self.humanDescription = parsed.description
            self.fields = parsed.fields
            self.schedule = parsed.schedule

        case 6:
            let preferYearForm = Self.containsFourDigitYear(tokens[5])
                || Self.containsMonthName(tokens[3])
                || Self.containsQuartzDOMSyntax(tokens[2])

            let parsed: ParsedCron?
            if preferYearForm {
                parsed = Self.parseFields(
                    secondToken: nil,
                    minuteToken: tokens[0],
                    hourToken: tokens[1],
                    dayOfMonthToken: tokens[2],
                    monthToken: tokens[3],
                    dayOfWeekToken: tokens[4],
                    yearToken: tokens[5]
                ) ?? Self.parseFields(
                    secondToken: tokens[0],
                    minuteToken: tokens[1],
                    hourToken: tokens[2],
                    dayOfMonthToken: tokens[3],
                    monthToken: tokens[4],
                    dayOfWeekToken: tokens[5],
                    yearToken: nil
                )
            } else {
                parsed = Self.parseFields(
                    secondToken: tokens[0],
                    minuteToken: tokens[1],
                    hourToken: tokens[2],
                    dayOfMonthToken: tokens[3],
                    monthToken: tokens[4],
                    dayOfWeekToken: tokens[5],
                    yearToken: nil
                ) ?? (Self.isValidYearToken(tokens[5]) ? Self.parseFields(
                    secondToken: nil,
                    minuteToken: tokens[0],
                    hourToken: tokens[1],
                    dayOfMonthToken: tokens[2],
                    monthToken: tokens[3],
                    dayOfWeekToken: tokens[4],
                    yearToken: tokens[5]
                ) : nil)
            }

            guard let parsed else {
                return nil
            }
            self.rawExpression = trimmed
            self.humanDescription = parsed.description
            self.fields = parsed.fields
            self.schedule = parsed.schedule

        case 7:
            guard let parsed = Self.parseFields(
                secondToken: tokens[0],
                minuteToken: tokens[1],
                hourToken: tokens[2],
                dayOfMonthToken: tokens[3],
                monthToken: tokens[4],
                dayOfWeekToken: tokens[5],
                yearToken: tokens[6]
            ) else {
                return nil
            }
            self.rawExpression = trimmed
            self.humanDescription = parsed.description
            self.fields = parsed.fields
            self.schedule = parsed.schedule

        default:
            return nil
        }
    }

    func nextRuns(after referenceDate: Date = .now, count: Int = 3, calendar inputCalendar: Calendar = .current) -> [Date] {
        guard !schedule.isReboot, count > 0 else {
            return []
        }

        let calendar: Calendar
        if inputCalendar.identifier == .gregorian {
            calendar = inputCalendar
        } else {
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = inputCalendar.timeZone
            calendar = gregorian
        }

        let targetCount = min(count, 1_000)
        let referenceYear = calendar.component(.year, from: referenceDate)
        guard referenceYear <= 2099 else {
            return []
        }

        let maxYear = 2099
        let allowedYears: [Int]
        if let yearSet = schedule.years {
            allowedYears = yearSet.filter { $0 >= referenceYear && $0 <= maxYear }.sorted()
        } else {
            allowedYears = Array(referenceYear...maxYear)
        }
        guard !allowedYears.isEmpty else {
            return []
        }
        let allowedYearsSet = Set(allowedYears)

        let sortedMonths = schedule.months.sorted()
        let sortedHours = schedule.hours.sorted()
        let sortedMinutes = schedule.minutes.sorted()
        let sortedSeconds = schedule.seconds.sorted()

        guard !sortedMonths.isEmpty,
              !sortedHours.isEmpty,
              !sortedMinutes.isEmpty,
              !sortedSeconds.isEmpty else {
            return []
        }

        guard var candidate = Self.initialCandidate(
            after: referenceDate,
            hasSeconds: schedule.hasSeconds,
            calendar: calendar
        ) else {
            return []
        }

        var results: [Date] = []
        results.reserveCapacity(targetCount)

        let maxIterations = 10_000
        var iterations = 0
        var cachedDaysKey: (year: Int, month: Int)?
        var cachedValidDays: [Int] = []

        func advanceToNextMonth(year: Int, month: Int, after reference: Date) -> Date? {
            let nextYear: Int
            let nextMonth: Int
            if let m = sortedMonths.first(where: { $0 > month }) {
                nextYear = year
                nextMonth = m
            } else {
                nextYear = year + 1
                nextMonth = sortedMonths[0]
            }
            guard nextYear <= maxYear else {
                return nil
            }
            return Self.jumpDate(
                year: nextYear,
                month: nextMonth,
                day: 1,
                hour: 0,
                minute: 0,
                second: 0,
                hasSeconds: schedule.hasSeconds,
                after: reference,
                calendar: calendar
            )
        }

        while results.count < targetCount && iterations < maxIterations {
            iterations += 1

            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: candidate)
            guard let year = comps.year,
                  let month = comps.month,
                  let day = comps.day,
                  let hour = comps.hour,
                  let minute = comps.minute,
                  let second = comps.second else {
                break
            }

            if year > maxYear {
                break
            }

            if !allowedYearsSet.contains(year) {
                guard let nextYear = allowedYears.first(where: { $0 >= year }) else {
                    break
                }
                guard let jumped = Self.jumpDate(
                    year: nextYear,
                    month: sortedMonths[0],
                    day: 1,
                    hour: 0,
                    minute: 0,
                    second: 0,
                    hasSeconds: schedule.hasSeconds,
                    after: candidate,
                    calendar: calendar
                ) else {
                    break
                }
                candidate = jumped
                continue
            }

            if !schedule.months.contains(month) {
                guard let jumped = advanceToNextMonth(year: year, month: month, after: candidate) else {
                    break
                }
                candidate = jumped
                continue
            }

            let validDays: [Int]
            if let key = cachedDaysKey, key.year == year, key.month == month {
                validDays = cachedValidDays
            } else {
                validDays = schedule.matchingDays(year: year, month: month, calendar: calendar)
                cachedDaysKey = (year, month)
                cachedValidDays = validDays
            }
            if !validDays.contains(day) {
                if let nextDay = validDays.first(where: { $0 > day }) {
                    guard let jumped = Self.jumpDate(
                        year: year,
                        month: month,
                        day: nextDay,
                        hour: 0,
                        minute: 0,
                        second: 0,
                        hasSeconds: schedule.hasSeconds,
                        after: candidate,
                        calendar: calendar
                    ) else {
                        break
                    }
                    candidate = jumped
                } else {
                    guard let jumped = advanceToNextMonth(year: year, month: month, after: candidate) else {
                        break
                    }
                    candidate = jumped
                }
                continue
            }

            if !schedule.hours.contains(hour) {
                if let nextHour = sortedHours.first(where: { $0 > hour }) {
                    guard let jumped = Self.jumpDate(
                        year: year,
                        month: month,
                        day: day,
                        hour: nextHour,
                        minute: 0,
                        second: 0,
                        hasSeconds: schedule.hasSeconds,
                        after: candidate,
                        calendar: calendar
                    ) else {
                        break
                    }
                    candidate = jumped
                } else {
                    guard let jumped = Self.advanceBy(
                        component: .day,
                        from: DateComponents(year: year, month: month, day: day, hour: 0, minute: 0, second: 0),
                        hasSeconds: schedule.hasSeconds,
                        after: candidate,
                        calendar: calendar
                    ) else {
                        break
                    }
                    candidate = jumped
                }
                continue
            }

            if !schedule.minutes.contains(minute) {
                if let nextMinute = sortedMinutes.first(where: { $0 > minute }) {
                    let deltaSeconds = Double((nextMinute - minute) * 60 - second)
                    candidate = Date(timeIntervalSinceReferenceDate: candidate.timeIntervalSinceReferenceDate + deltaSeconds)
                } else {
                    let deltaSeconds = Double((60 - minute) * 60 - second)
                    candidate = Date(timeIntervalSinceReferenceDate: candidate.timeIntervalSinceReferenceDate + deltaSeconds)
                }
                continue
            }

            if !schedule.seconds.contains(second) {
                if let nextSecond = sortedSeconds.first(where: { $0 > second }) {
                    let deltaSeconds = Double(nextSecond - second)
                    candidate = Date(timeIntervalSinceReferenceDate: candidate.timeIntervalSinceReferenceDate + deltaSeconds)
                } else {
                    let deltaSeconds = Double(60 - second)
                    candidate = Date(timeIntervalSinceReferenceDate: candidate.timeIntervalSinceReferenceDate + deltaSeconds)
                }
                continue
            }

            results.append(candidate)

            let stepSeconds: TimeInterval = schedule.hasSeconds ? 1 : 60
            candidate = Date(timeIntervalSinceReferenceDate: candidate.timeIntervalSinceReferenceDate + stepSeconds)
        }

        return results
    }
}

// MARK: - Internal Schedule & Stepping

private nonisolated extension CronExpression {
    struct NthWeekday: Hashable, Sendable {
        let weekday: Int // 0 (Sun) ... 6 (Sat)
        let nth: Int     // 1 ... 5
    }

    struct DayOfMonthSpec: Equatable, Sendable {
        var isUnconstrained: Bool
        var days: Set<Int>
        var lastDay: Bool
        var lastWeekday: Bool
        var lastDayOffsets: Set<Int>
        var nearestWeekdays: Set<Int>

        static let unconstrained = DayOfMonthSpec(
            isUnconstrained: true,
            days: Set(1...31),
            lastDay: false,
            lastWeekday: false,
            lastDayOffsets: [],
            nearestWeekdays: []
        )

        func matchingDays(year: Int, month: Int, daysInMonth: Int, calendar: Calendar) -> Set<Int> {
            if isUnconstrained {
                return Set(1...daysInMonth)
            }
            var matched = days.filter { $0 <= daysInMonth }
            if lastDay {
                matched.insert(daysInMonth)
            }
            if lastWeekday {
                var day = daysInMonth
                while day >= 1 {
                    let wd = Self.calendarWeekday(year: year, month: month, day: day, calendar: calendar)
                    if wd >= 2 && wd <= 6 {
                        matched.insert(day)
                        break
                    }
                    day -= 1
                }
            }
            for offset in lastDayOffsets {
                let target = daysInMonth - offset
                if target >= 1 {
                    matched.insert(target)
                }
            }
            for targetDay in nearestWeekdays where targetDay <= daysInMonth {
                let wd = Self.calendarWeekday(year: year, month: month, day: targetDay, calendar: calendar)
                if wd >= 2 && wd <= 6 {
                    matched.insert(targetDay)
                } else if wd == 7 { // Saturday
                    if targetDay == 1 {
                        if 3 <= daysInMonth {
                            matched.insert(3)
                        }
                    } else {
                        matched.insert(targetDay - 1)
                    }
                } else if wd == 1 { // Sunday
                    if targetDay == daysInMonth {
                        if targetDay - 2 >= 1 {
                            matched.insert(targetDay - 2)
                        }
                    } else {
                        matched.insert(targetDay + 1)
                    }
                }
            }
            return matched
        }

        private static func calendarWeekday(year: Int, month: Int, day: Int, calendar: Calendar) -> Int {
            let comps = DateComponents(year: year, month: month, day: day, hour: 12)
            guard let date = calendar.date(from: comps) else { return 0 }
            return calendar.component(.weekday, from: date)
        }
    }

    struct DayOfWeekSpec: Equatable, Sendable {
        var isUnconstrained: Bool
        var weekdays: Set<Int>       // 0...6
        var lastWeekdays: Set<Int>   // 0...6
        var nthWeekdays: Set<NthWeekday>

        static let unconstrained = DayOfWeekSpec(
            isUnconstrained: true,
            weekdays: Set(0...6),
            lastWeekdays: [],
            nthWeekdays: []
        )

        func matchingDays(year: Int, month: Int, daysInMonth: Int, calendar: Calendar) -> Set<Int> {
            if isUnconstrained {
                return Set(1...daysInMonth)
            }
            var matched: Set<Int> = []
            if !weekdays.isEmpty {
                for day in 1...daysInMonth {
                    let wd = Self.cronWeekday(year: year, month: month, day: day, calendar: calendar)
                    if weekdays.contains(wd) {
                        matched.insert(day)
                    }
                }
            }
            for targetWd in lastWeekdays {
                var day = daysInMonth
                while day >= 1 {
                    if Self.cronWeekday(year: year, month: month, day: day, calendar: calendar) == targetWd {
                        matched.insert(day)
                        break
                    }
                    day -= 1
                }
            }
            for nthSpec in nthWeekdays {
                var firstDay: Int?
                for day in 1...min(7, daysInMonth) {
                    if Self.cronWeekday(year: year, month: month, day: day, calendar: calendar) == nthSpec.weekday {
                        firstDay = day
                        break
                    }
                }
                if let firstDay {
                    let target = firstDay + (nthSpec.nth - 1) * 7
                    if target <= daysInMonth {
                        matched.insert(target)
                    }
                }
            }
            return matched
        }

        private static func cronWeekday(year: Int, month: Int, day: Int, calendar: Calendar) -> Int {
            let comps = DateComponents(year: year, month: month, day: day, hour: 12)
            guard let date = calendar.date(from: comps) else { return -1 }
            // Calendar weekday: 1 = Sunday ... 7 = Saturday -> 0 = Sunday ... 6 = Saturday
            return calendar.component(.weekday, from: date) - 1
        }
    }

    struct Schedule: Equatable, Sendable {
        let isReboot: Bool
        let hasSeconds: Bool
        let seconds: Set<Int>
        let minutes: Set<Int>
        let hours: Set<Int>
        let dayOfMonth: DayOfMonthSpec
        let months: Set<Int>
        let dayOfWeek: DayOfWeekSpec
        let years: Set<Int>?

        func matchingDays(year: Int, month: Int, calendar: Calendar) -> [Int] {
            guard let firstOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1, hour: 12)),
                  let range = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
                return []
            }
            let daysInMonth = range.count

            let domRestricted = !dayOfMonth.isUnconstrained
            let dowRestricted = !dayOfWeek.isUnconstrained

            if domRestricted && dowRestricted {
                let domDays = dayOfMonth.matchingDays(year: year, month: month, daysInMonth: daysInMonth, calendar: calendar)
                let dowDays = dayOfWeek.matchingDays(year: year, month: month, daysInMonth: daysInMonth, calendar: calendar)
                return domDays.union(dowDays).sorted()
            } else if domRestricted {
                return dayOfMonth.matchingDays(year: year, month: month, daysInMonth: daysInMonth, calendar: calendar).sorted()
            } else if dowRestricted {
                return dayOfWeek.matchingDays(year: year, month: month, daysInMonth: daysInMonth, calendar: calendar).sorted()
            } else {
                return Array(1...daysInMonth)
            }
        }
    }

    struct ParsedCron {
        let description: String
        let fields: [FieldSummary]
        let schedule: Schedule
    }

    static func initialCandidate(after referenceDate: Date, hasSeconds: Bool, calendar: Calendar) -> Date? {
        let floored = floor(referenceDate.timeIntervalSinceReferenceDate)
        let candidate: Date
        if hasSeconds {
            candidate = Date(timeIntervalSinceReferenceDate: floored + 1)
        } else {
            let flooredDate = Date(timeIntervalSinceReferenceDate: floored)
            let sec = Double(calendar.component(.second, from: flooredDate))
            candidate = Date(timeIntervalSinceReferenceDate: floored - sec + 60)
        }
        return candidate > referenceDate ? candidate : Date(timeIntervalSinceReferenceDate: floored + (hasSeconds ? 1 : 60))
    }

    static func jumpDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int,
        hasSeconds: Bool = false,
        after reference: Date,
        calendar: Calendar
    ) -> Date? {
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        if let date = calendar.date(from: comps), date > reference {
            return date
        }
        // Fallback across DST gaps / repeated hours: step monotonically past reference
        let step: TimeInterval = hasSeconds ? 1 : 60
        return Date(timeIntervalSinceReferenceDate: reference.timeIntervalSinceReferenceDate + step)
    }

    static func advanceBy(
        component: Calendar.Component,
        from baseComponents: DateComponents,
        hasSeconds: Bool = false,
        after reference: Date,
        calendar: Calendar
    ) -> Date? {
        if component == .day,
           let year = baseComponents.year,
           let month = baseComponents.month,
           let day = baseComponents.day,
           let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12, minute: 0, second: 0)),
           let nextNoon = calendar.date(byAdding: .day, value: 1, to: noon) {
            let nextComps = calendar.dateComponents([.year, .month, .day], from: nextNoon)
            if let ny = nextComps.year, let nm = nextComps.month, let nd = nextComps.day {
                return jumpDate(
                    year: ny,
                    month: nm,
                    day: nd,
                    hour: 0,
                    minute: 0,
                    second: 0,
                    hasSeconds: hasSeconds,
                    after: reference,
                    calendar: calendar
                )
            }
        }
        if let base = calendar.date(from: baseComponents),
           let next = strictlyAdvance(from: base, component: component, calendar: calendar, minimumDate: reference) {
            return next
        }
        let step: TimeInterval = hasSeconds ? 1 : 60
        return Date(timeIntervalSinceReferenceDate: reference.timeIntervalSinceReferenceDate + step)
    }

    static func strictlyAdvance(
        from date: Date,
        component: Calendar.Component,
        calendar: Calendar,
        minimumDate: Date? = nil
    ) -> Date? {
        let floor = minimumDate ?? date
        var current = date
        for _ in 0..<10 {
            guard let next = calendar.date(byAdding: component, value: 1, to: current) else {
                return nil
            }
            if next > floor {
                return next
            }
            current = next
        }
        return nil
    }
}

// MARK: - Parsing

private nonisolated extension CronExpression {
    static let monthNames: [String: Int] = [
        "JAN": 1, "FEB": 2, "MAR": 3, "APR": 4,
        "MAY": 5, "JUN": 6, "JUL": 7, "AUG": 8,
        "SEP": 9, "OCT": 10, "NOV": 11, "DEC": 12
    ]

    static let fullMonthNames: [Int: String] = [
        1: "January", 2: "February", 3: "March", 4: "April",
        5: "May", 6: "June", 7: "July", 8: "August",
        9: "September", 10: "October", 11: "November", 12: "December"
    ]

    static let weekdayNames: [String: Int] = [
        "SUN": 0, "MON": 1, "TUE": 2, "WED": 3,
        "THU": 4, "FRI": 5, "SAT": 6
    ]

    static let fullWeekdayNames: [Int: String] = [
        0: "Sunday", 1: "Monday", 2: "Tuesday", 3: "Wednesday",
        4: "Thursday", 5: "Friday", 6: "Saturday"
    ]

    static func parseMacro(_ raw: String) -> ParsedCron? {
        let lower = raw.lowercased()
        switch lower {
        case "@yearly", "@annually":
            return ParsedCron(
                description: "Once a year, at 12:00 AM on January 1",
                fields: [FieldSummary(kind: .macro, rawToken: raw, meaning: "0 0 1 1 *", isAtStartup: false)],
                schedule: Schedule(
                    isReboot: false,
                    hasSeconds: false,
                    seconds: [0],
                    minutes: [0],
                    hours: [0],
                    dayOfMonth: DayOfMonthSpec(isUnconstrained: false, days: [1], lastDay: false, lastWeekday: false, lastDayOffsets: [], nearestWeekdays: []),
                    months: [1],
                    dayOfWeek: .unconstrained,
                    years: nil
                )
            )
        case "@monthly":
            return ParsedCron(
                description: "Once a month, at 12:00 AM on day 1",
                fields: [FieldSummary(kind: .macro, rawToken: raw, meaning: "0 0 1 * *", isAtStartup: false)],
                schedule: Schedule(
                    isReboot: false,
                    hasSeconds: false,
                    seconds: [0],
                    minutes: [0],
                    hours: [0],
                    dayOfMonth: DayOfMonthSpec(isUnconstrained: false, days: [1], lastDay: false, lastWeekday: false, lastDayOffsets: [], nearestWeekdays: []),
                    months: Set(1...12),
                    dayOfWeek: .unconstrained,
                    years: nil
                )
            )
        case "@weekly":
            return ParsedCron(
                description: "Once a week, at 12:00 AM on Sunday",
                fields: [FieldSummary(kind: .macro, rawToken: raw, meaning: "0 0 * * 0", isAtStartup: false)],
                schedule: Schedule(
                    isReboot: false,
                    hasSeconds: false,
                    seconds: [0],
                    minutes: [0],
                    hours: [0],
                    dayOfMonth: .unconstrained,
                    months: Set(1...12),
                    dayOfWeek: DayOfWeekSpec(isUnconstrained: false, weekdays: [0], lastWeekdays: [], nthWeekdays: []),
                    years: nil
                )
            )
        case "@daily", "@midnight":
            return ParsedCron(
                description: "Every day at 12:00 AM",
                fields: [FieldSummary(kind: .macro, rawToken: raw, meaning: "0 0 * * *", isAtStartup: false)],
                schedule: Schedule(
                    isReboot: false,
                    hasSeconds: false,
                    seconds: [0],
                    minutes: [0],
                    hours: [0],
                    dayOfMonth: .unconstrained,
                    months: Set(1...12),
                    dayOfWeek: .unconstrained,
                    years: nil
                )
            )
        case "@hourly":
            return ParsedCron(
                description: "Every hour, on the hour",
                fields: [FieldSummary(kind: .macro, rawToken: raw, meaning: "0 * * * *", isAtStartup: false)],
                schedule: Schedule(
                    isReboot: false,
                    hasSeconds: false,
                    seconds: [0],
                    minutes: [0],
                    hours: Set(0...23),
                    dayOfMonth: .unconstrained,
                    months: Set(1...12),
                    dayOfWeek: .unconstrained,
                    years: nil
                )
            )
        case "@reboot":
            return ParsedCron(
                description: "At system startup (reboot)",
                fields: [FieldSummary(kind: .macro, rawToken: raw, meaning: "At startup", isAtStartup: true)],
                schedule: Schedule(
                    isReboot: true,
                    hasSeconds: false,
                    seconds: [0],
                    minutes: [0],
                    hours: [0],
                    dayOfMonth: .unconstrained,
                    months: Set(1...12),
                    dayOfWeek: .unconstrained,
                    years: nil
                )
            )
        default:
            return nil
        }
    }

    static func containsFourDigitYear(_ token: String) -> Bool {
        let parts = token.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "," || $0 == "-" || $0 == "/" })
        return parts.contains { part in
            part.count == 4 && part.allSatisfy(\.isASCII) && part.allSatisfy(\.isNumber)
                && (1970...2099).contains(Int(part) ?? 0)
        }
    }

    static func containsMonthName(_ token: String) -> Bool {
        let upper = token.uppercased()
        return monthNames.keys.contains { upper.contains($0) }
    }

    static func containsQuartzDOMSyntax(_ token: String) -> Bool {
        let upper = token.uppercased()
        return upper.contains("W") || upper.contains("L-") || upper == "LW"
    }

    static func isValidYearToken(_ token: String) -> Bool {
        parseNumericField(token, min: 1970, max: 2099, names: [:]) != nil
    }

    static func parseFields(
        secondToken: String?,
        minuteToken: String,
        hourToken: String,
        dayOfMonthToken: String,
        monthToken: String,
        dayOfWeekToken: String,
        yearToken: String?
    ) -> ParsedCron? {
        let seconds: Set<Int>
        if let secondToken {
            guard let parsed = parseNumericField(secondToken, min: 0, max: 59, names: [:]) else {
                return nil
            }
            seconds = parsed
        } else {
            seconds = [0]
        }

        guard let minutes = parseNumericField(minuteToken, min: 0, max: 59, names: [:]),
              let hours = parseNumericField(hourToken, min: 0, max: 23, names: [:]),
              let domSpec = parseDayOfMonth(dayOfMonthToken),
              let months = parseNumericField(monthToken, min: 1, max: 12, names: monthNames),
              let dowSpec = parseDayOfWeek(dayOfWeekToken) else {
            return nil
        }

        let years: Set<Int>?
        if let yearToken {
            if yearToken == "*" {
                years = nil
            } else {
                guard let parsed = parseNumericField(yearToken, min: 1970, max: 2099, names: [:]) else {
                    return nil
                }
                years = parsed
            }
        } else {
            years = nil
        }

        let schedule = Schedule(
            isReboot: false,
            hasSeconds: secondToken != nil,
            seconds: seconds,
            minutes: minutes,
            hours: hours,
            dayOfMonth: domSpec,
            months: months,
            dayOfWeek: dowSpec,
            years: years
        )

        var fieldSummaries: [FieldSummary] = []
        if let secondToken {
            fieldSummaries.append(FieldSummary(
                kind: .second,
                rawToken: secondToken,
                meaning: describeNumericField(secondToken, values: seconds, min: 0, max: 59, singular: "second", plural: "seconds"),
                isAtStartup: false
            ))
        }
        fieldSummaries.append(FieldSummary(
            kind: .minute,
            rawToken: minuteToken,
            meaning: describeNumericField(minuteToken, values: minutes, min: 0, max: 59, singular: "minute", plural: "minutes"),
            isAtStartup: false
        ))
        fieldSummaries.append(FieldSummary(
            kind: .hour,
            rawToken: hourToken,
            meaning: describeHourField(hourToken, hours: hours),
            isAtStartup: false
        ))
        fieldSummaries.append(FieldSummary(
            kind: .dayOfMonth,
            rawToken: dayOfMonthToken,
            meaning: describeDayOfMonthField(dayOfMonthToken, spec: domSpec),
            isAtStartup: false
        ))
        fieldSummaries.append(FieldSummary(
            kind: .month,
            rawToken: monthToken,
            meaning: describeMonthField(monthToken, months: months),
            isAtStartup: false
        ))
        fieldSummaries.append(FieldSummary(
            kind: .dayOfWeek,
            rawToken: dayOfWeekToken,
            meaning: describeDayOfWeekField(dayOfWeekToken, spec: dowSpec),
            isAtStartup: false
        ))
        if let yearToken {
            fieldSummaries.append(FieldSummary(
                kind: .year,
                rawToken: yearToken,
                meaning: describeYearField(yearToken, years: years),
                isAtStartup: false
            ))
        }

        let description = buildHumanDescription(
            secondToken: secondToken,
            seconds: seconds,
            minuteToken: minuteToken,
            minutes: minutes,
            hourToken: hourToken,
            hours: hours,
            dayOfMonthToken: dayOfMonthToken,
            domSpec: domSpec,
            monthToken: monthToken,
            months: months,
            dayOfWeekToken: dayOfWeekToken,
            dowSpec: dowSpec,
            yearToken: yearToken,
            years: years
        )

        return ParsedCron(description: description, fields: fieldSummaries, schedule: schedule)
    }

    static func parseASCIIInt(_ token: String) -> Int? {
        guard !token.isEmpty,
              token.allSatisfy(\.isASCII),
              token.allSatisfy(\.isNumber) else {
            return nil
        }
        return Int(token)
    }

    static func parseValue(_ token: String, min: Int, max: Int, names: [String: Int]) -> Int? {
        if let intVal = parseASCIIInt(token) {
            return (min...max).contains(intVal) ? intVal : nil
        }
        let upper = token.uppercased()
        if let named = names[upper], (min...max).contains(named) {
            return named
        }
        return nil
    }

    static func parseNumericField(_ token: String, min: Int, max: Int, names: [String: Int]) -> Set<Int>? {
        let items = token.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !items.isEmpty else { return nil }

        var result: Set<Int> = []
        for item in items {
            guard !item.isEmpty else { return nil }
            let slashParts = item.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard slashParts.count == 1 || slashParts.count == 2 else { return nil }

            let base = slashParts[0]
            let step: Int
            if slashParts.count == 2 {
                guard let parsedStep = parseASCIIInt(slashParts[1]),
                      parsedStep >= 1,
                      parsedStep <= max else {
                    return nil
                }
                step = parsedStep
            } else {
                step = 1
            }

            if base == "*" {
                for v in stride(from: min, through: max, by: step) {
                    result.insert(v)
                }
            } else if base.contains("-") {
                let dashParts = base.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                guard dashParts.count == 2,
                      let start = parseValue(dashParts[0], min: min, max: max, names: names),
                      let end = parseValue(dashParts[1], min: min, max: max, names: names),
                      start <= end else {
                    return nil
                }
                for v in stride(from: start, through: end, by: step) {
                    result.insert(v)
                }
            } else {
                guard let single = parseValue(base, min: min, max: max, names: names) else {
                    return nil
                }
                if slashParts.count == 2 {
                    for v in stride(from: single, through: max, by: step) {
                        result.insert(v)
                    }
                } else {
                    result.insert(single)
                }
            }
        }
        return result.isEmpty ? nil : result
    }

    static func parseDayOfMonth(_ token: String) -> DayOfMonthSpec? {
        if token == "?" || token == "*" {
            return .unconstrained
        }

        let items = token.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !items.isEmpty else { return nil }

        var spec = DayOfMonthSpec(
            isUnconstrained: false,
            days: [],
            lastDay: false,
            lastWeekday: false,
            lastDayOffsets: [],
            nearestWeekdays: []
        )

        for item in items {
            guard !item.isEmpty else { return nil }
            let upper = item.uppercased()
            if upper == "L" {
                spec.lastDay = true
            } else if upper == "LW" {
                spec.lastWeekday = true
            } else if upper.hasPrefix("L-") {
                let offsetStr = String(upper.dropFirst(2))
                guard let offset = parseASCIIInt(offsetStr), (1...30).contains(offset) else {
                    return nil
                }
                spec.lastDayOffsets.insert(offset)
            } else if upper.hasSuffix("W") && !upper.contains("/") && !upper.contains("-") {
                let dayStr = String(upper.dropLast())
                guard let day = parseASCIIInt(dayStr), (1...31).contains(day) else {
                    return nil
                }
                spec.nearestWeekdays.insert(day)
            } else {
                guard let parsed = parseNumericField(item, min: 1, max: 31, names: [:]) else {
                    return nil
                }
                spec.days.formUnion(parsed)
            }
        }
        return spec
    }

    static func parseDayOfWeek(_ token: String) -> DayOfWeekSpec? {
        if token == "?" || token == "*" {
            return .unconstrained
        }

        let items = token.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !items.isEmpty else { return nil }

        var spec = DayOfWeekSpec(
            isUnconstrained: false,
            weekdays: [],
            lastWeekdays: [],
            nthWeekdays: []
        )

        for item in items {
            guard !item.isEmpty else { return nil }
            let upper = item.uppercased()

            if upper == "L" {
                spec.weekdays.insert(6) // Saturday
                continue
            }

            if upper.hasSuffix("L") && !upper.contains("/") && !upper.contains("-") && !upper.contains("#") {
                let prefix = String(upper.dropLast())
                guard let rawDay = parseValue(prefix, min: 0, max: 7, names: weekdayNames) else {
                    return nil
                }
                spec.lastWeekdays.insert(rawDay == 7 ? 0 : rawDay)
                continue
            }

            if upper.contains("#") {
                let parts = upper.split(separator: "#", omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 2,
                      let rawDay = parseValue(parts[0], min: 0, max: 7, names: weekdayNames),
                      let nth = parseASCIIInt(parts[1]),
                      (1...5).contains(nth) else {
                    return nil
                }
                spec.nthWeekdays.insert(NthWeekday(weekday: rawDay == 7 ? 0 : rawDay, nth: nth))
                continue
            }

            let slashParts = upper.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard slashParts.count == 1 || slashParts.count == 2 else { return nil }

            let base = slashParts[0]
            let step: Int
            if slashParts.count == 2 {
                guard let parsedStep = parseASCIIInt(slashParts[1]),
                      parsedStep >= 1,
                      parsedStep <= 7 else {
                    return nil
                }
                step = parsedStep
            } else {
                step = 1
            }

            if base == "*" {
                for v in stride(from: 0, through: 6, by: step) {
                    spec.weekdays.insert(v)
                }
            } else if base.contains("-") {
                let dashParts = base.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
                guard dashParts.count == 2,
                      let start = parseValue(dashParts[0], min: 0, max: 7, names: weekdayNames),
                      let parsedEnd = parseValue(dashParts[1], min: 0, max: 7, names: weekdayNames) else {
                    return nil
                }
                let end = (dashParts[1] == "SUN" && start > 0) ? 7 : parsedEnd
                guard start <= end else { return nil }
                for v in stride(from: start, through: end, by: step) {
                    spec.weekdays.insert(v == 7 ? 0 : v)
                }
            } else {
                guard let single = parseValue(base, min: 0, max: 7, names: weekdayNames) else {
                    return nil
                }
                if slashParts.count == 2 {
                    let norm = single == 7 ? 0 : single
                    for v in stride(from: norm, through: 6, by: step) {
                        spec.weekdays.insert(v)
                    }
                } else {
                    spec.weekdays.insert(single == 7 ? 0 : single)
                }
            }
        }
        return spec
    }
}

// MARK: - Human Descriptions & Field Summaries

private nonisolated extension CronExpression {
    static func stepInterval(token: String, min: Int, max: Int) -> Int? {
        let parts = token.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "*",
              let step = parseASCIIInt(String(parts[1])),
              step >= 1, step <= max else {
            return nil
        }
        return step
    }

    static func contiguousRange(in values: Set<Int>) -> ClosedRange<Int>? {
        guard let minVal = values.min(), let maxVal = values.max(),
              values.count == (maxVal - minVal + 1) else {
            return nil
        }
        return minVal...maxVal
    }

    static func formatTime(hour: Int, minute: Int, second: Int? = nil) -> String {
        let period = hour < 12 ? "AM" : "PM"
        let displayHour = hour % 12 == 0 ? 12 : hour % 12
        let minStr = minute < 10 ? "0\(minute)" : "\(minute)"
        if let second {
            let secStr = second < 10 ? "0\(second)" : "\(second)"
            return "\(displayHour):\(minStr):\(secStr) \(period)"
        }
        return "\(displayHour):\(minStr) \(period)"
    }

    static func formatOrdinal(_ n: Int) -> String {
        switch n {
        case 1: return "1st"
        case 2: return "2nd"
        case 3: return "3rd"
        default: return "\(n)th"
        }
    }

    static func joinList(_ items: [String], conjunction: String = "and") -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) \(conjunction) \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", \(conjunction) \(items.last!)"
        }
    }

    static func buildHumanDescription(
        secondToken: String?,
        seconds: Set<Int>,
        minuteToken: String,
        minutes: Set<Int>,
        hourToken: String,
        hours: Set<Int>,
        dayOfMonthToken: String,
        domSpec: DayOfMonthSpec,
        monthToken: String,
        months: Set<Int>,
        dayOfWeekToken: String,
        dowSpec: DayOfWeekSpec,
        yearToken: String?,
        years: Set<Int>?
    ) -> String {
        let dateUnconstrained = domSpec.isUnconstrained
            && months.count == 12
            && dowSpec.isUnconstrained
            && years == nil

        var clauses: [String] = []

        // Time clause
        if let secondToken, seconds.count > 1 || secondToken != "0" {
            if seconds.count == 60 && minutes.count == 60 && hours.count == 24 {
                clauses.append("Every second")
            } else if let step = stepInterval(token: secondToken, min: 0, max: 59), minutes.count == 60 && hours.count == 24 {
                clauses.append(step == 1 ? "Every second" : "Every \(step) seconds")
            } else if seconds.count == 1, let s = seconds.first,
                      hours.count == 1, let h = hours.first,
                      minutes.count == 1, let m = minutes.first {
                let timeStr = formatTime(hour: h, minute: m, second: s)
                clauses.append(dateUnconstrained ? "Every day at \(timeStr)" : "At \(timeStr)")
            } else if let step = stepInterval(token: minuteToken, min: 0, max: 59), hours.count == 24 {
                let base = step == 1 ? "Every minute" : "Every \(step) minutes"
                if seconds.count == 60 {
                    clauses.append("Every second, \(base.lowercased())")
                } else if let secStep = stepInterval(token: secondToken, min: 0, max: 59) {
                    let secPart = secStep == 1 ? "Every second" : "Every \(secStep) seconds"
                    clauses.append("\(secPart), \(base.lowercased())")
                } else if seconds.count == 1, let s = seconds.first, s != 0 {
                    clauses.append("\(base), at second \(s)")
                } else if seconds.count > 1 {
                    let sortedS = seconds.sorted().map(String.init)
                    clauses.append("\(base), at second \(joinList(sortedS))")
                } else {
                    clauses.append(base)
                }
            } else if hours.count == 24 && minutes.count == 60 && seconds.count == 1, let s = seconds.first {
                clauses.append("Every minute, at second \(s)")
            } else if hours.count == 24 && minutes.count == 1, let m = minutes.first, seconds.count == 1, let s = seconds.first {
                let mUnit = m == 1 ? "minute" : "minutes"
                let sUnit = s == 1 ? "second" : "seconds"
                clauses.append("Every hour, at \(m) \(mUnit) and \(s) \(sUnit) past the hour")
            } else if seconds.count == 60, hours.count == 1, let h = hours.first, minutes.count == 1, let m = minutes.first {
                let timeStr = formatTime(hour: h, minute: m)
                clauses.append(dateUnconstrained ? "Every second, every day at \(timeStr)" : "Every second, at \(timeStr)")
            } else {
                clauses.append(describeGenericTime(seconds: seconds, minutes: minutes, hours: hours, includeSeconds: true))
            }
        } else {
            // 5-field or second == 0
            if minutes.count == 60 && hours.count == 24 {
                clauses.append("Every minute")
            } else if let step = stepInterval(token: minuteToken, min: 0, max: 59), hours.count == 24 {
                clauses.append(step == 1 ? "Every minute" : "Every \(step) minutes")
            } else if minutes.count == 1, let m = minutes.first, hours.count == 24 {
                if m == 0 {
                    clauses.append("Every hour, on the hour")
                } else {
                    let unit = m == 1 ? "minute" : "minutes"
                    clauses.append("Every hour, at \(m) \(unit) past the hour")
                }
            } else if hours.count == 1, let h = hours.first, minutes.count == 1, let m = minutes.first {
                let timeStr = formatTime(hour: h, minute: m)
                clauses.append(dateUnconstrained ? "Every day at \(timeStr)" : "At \(timeStr)")
            } else if let hourRange = contiguousRange(in: hours), hourRange.lowerBound < hourRange.upperBound {
                let startTime = formatTime(hour: hourRange.lowerBound, minute: 0)
                let endTime = formatTime(hour: hourRange.upperBound, minute: 59)
                if minutes.count == 60 {
                    clauses.append("Every minute, between \(startTime) and \(endTime)")
                } else if let step = stepInterval(token: minuteToken, min: 0, max: 59) {
                    let minPart = step == 1 ? "Every minute" : "Every \(step) minutes"
                    clauses.append("\(minPart), between \(startTime) and \(endTime)")
                } else if minutes.count == 1, let m = minutes.first {
                    let minPart = m == 0 ? "Every hour, on the hour" : "Every hour, at \(m) \(m == 1 ? "minute" : "minutes") past the hour"
                    clauses.append("\(minPart), between \(startTime) and \(endTime)")
                } else {
                    let sortedMinutes = minutes.sorted().map(String.init)
                    clauses.append("At minute \(joinList(sortedMinutes)), between \(startTime) and \(endTime)")
                }
            } else {
                clauses.append(describeGenericTime(seconds: seconds, minutes: minutes, hours: hours, includeSeconds: false))
            }
        }

        // Day of Month clause
        if !domSpec.isUnconstrained {
            if let domClause = describeDayOfMonthClause(domSpec) {
                clauses.append(domClause)
            }
        }

        // Day of Week clause
        if !dowSpec.isUnconstrained {
            if let dowClause = describeDayOfWeekClause(dowSpec) {
                clauses.append(dowClause)
            }
        }

        // Month clause
        if months.count < 12 {
            if let monthClause = describeMonthClause(months) {
                clauses.append(monthClause)
            }
        }

        // Year clause
        if let years {
            if let yearClause = describeYearClause(years) {
                clauses.append(yearClause)
            }
        }

        return clauses.joined(separator: ", ")
    }

    static func describeGenericTime(seconds: Set<Int>, minutes: Set<Int>, hours: Set<Int>, includeSeconds: Bool) -> String {
        let hourPart: String
        if hours.count == 24 {
            hourPart = "every hour"
        } else {
            let sorted = hours.sorted()
            hourPart = "hour " + joinList(sorted.map(String.init))
        }

        let minPart: String
        if minutes.count == 60 {
            minPart = "Every minute"
        } else {
            let sorted = minutes.sorted()
            minPart = "At minute " + joinList(sorted.map(String.init))
        }

        if includeSeconds && seconds != [0] {
            if seconds.count == 60 {
                return "\(minPart), every second, \(hourPart)"
            }
            let sortedS = seconds.sorted()
            return "\(minPart), second \(joinList(sortedS.map(String.init))), \(hourPart)"
        }
        return "\(minPart), \(hourPart)"
    }

    static func describeDayOfMonthClause(_ spec: DayOfMonthSpec) -> String? {
        var parts: [String] = []
        if !spec.days.isEmpty {
            let sorted = spec.days.sorted().map(String.init)
            if sorted.count == 1 {
                parts.append("on day \(sorted[0]) of the month")
            } else {
                parts.append("on days \(joinList(sorted)) of the month")
            }
        }
        if spec.lastDay {
            parts.append("on the last day of the month")
        }
        if spec.lastWeekday {
            parts.append("on the last weekday of the month")
        }
        for offset in spec.lastDayOffsets.sorted() {
            let unit = offset == 1 ? "day" : "days"
            parts.append("\(offset) \(unit) before the last day of the month")
        }
        for day in spec.nearestWeekdays.sorted() {
            parts.append("on the weekday nearest day \(day) of the month")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func describeDayOfWeekClause(_ spec: DayOfWeekSpec) -> String? {
        var parts: [String] = []
        if !spec.weekdays.isEmpty {
            if let range = contiguousRange(in: spec.weekdays), range.count >= 3,
               let startName = fullWeekdayNames[range.lowerBound],
               let endName = fullWeekdayNames[range.upperBound] {
                parts.append("\(startName) through \(endName)")
            } else {
                let ordered = spec.weekdays.sorted().compactMap { fullWeekdayNames[$0] }
                parts.append("only on \(joinList(ordered))")
            }
        }
        for wd in spec.lastWeekdays.sorted() {
            if let name = fullWeekdayNames[wd] {
                parts.append("on the last \(name) of the month")
            }
        }
        for nth in spec.nthWeekdays.sorted(by: { ($0.nth, $0.weekday) < ($1.nth, $1.weekday) }) {
            if let name = fullWeekdayNames[nth.weekday] {
                parts.append("on the \(formatOrdinal(nth.nth)) \(name) of the month")
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func describeMonthClause(_ months: Set<Int>) -> String? {
        if let range = contiguousRange(in: months), range.count >= 3,
           let startName = fullMonthNames[range.lowerBound],
           let endName = fullMonthNames[range.upperBound] {
            return "\(startName) through \(endName)"
        }
        let ordered = months.sorted().compactMap { fullMonthNames[$0] }
        return ordered.isEmpty ? nil : "only in \(joinList(ordered))"
    }

    static func describeYearClause(_ years: Set<Int>) -> String? {
        if let range = contiguousRange(in: years), range.count >= 3 {
            return "in \(range.lowerBound) through \(range.upperBound)"
        }
        let ordered = years.sorted().map(String.init)
        return ordered.isEmpty ? nil : "in \(joinList(ordered))"
    }

    static func describeNumericField(
        _ token: String,
        values: Set<Int>,
        min: Int,
        max: Int,
        singular: String,
        plural: String
    ) -> String {
        if token == "*" || values.count == (max - min + 1) {
            return "Every \(singular)"
        }
        if let step = stepInterval(token: token, min: min, max: max) {
            return step == 1 ? "Every \(singular)" : "Every \(step) \(plural)"
        }
        let sorted = values.sorted().map(String.init)
        if sorted.count == 1 {
            return "\(singular.capitalized) \(sorted[0])"
        }
        if let range = contiguousRange(in: values), range.count >= 3 {
            return "\(plural.capitalized) \(range.lowerBound)–\(range.upperBound)"
        }
        return "\(plural.capitalized) \(sorted.prefix(6).joined(separator: ", "))" + (sorted.count > 6 ? "…" : "")
    }

    static func describeHourField(_ token: String, hours: Set<Int>) -> String {
        if token == "*" || hours.count == 24 {
            return "Every hour"
        }
        if let step = stepInterval(token: token, min: 0, max: 23) {
            return step == 1 ? "Every hour" : "Every \(step) hours"
        }
        if hours.count == 1, let h = hours.first {
            return formatTime(hour: h, minute: 0)
        }
        if let range = contiguousRange(in: hours), range.count >= 2 {
            return "\(formatTime(hour: range.lowerBound, minute: 0))–\(formatTime(hour: range.upperBound, minute: 0))"
        }
        let sorted = hours.sorted().map { formatTime(hour: $0, minute: 0) }
        return sorted.prefix(4).joined(separator: ", ") + (sorted.count > 4 ? "…" : "")
    }

    static func describeDayOfMonthField(_ token: String, spec: DayOfMonthSpec) -> String {
        if token == "?" {
            return "Any (unspecified)"
        }
        if spec.isUnconstrained {
            return "Every day"
        }
        var parts: [String] = []
        if !spec.days.isEmpty {
            let sorted = spec.days.sorted().map(String.init)
            if sorted.count == 1 {
                parts.append("Day \(sorted[0])")
            } else if let range = contiguousRange(in: spec.days), range.count >= 3 {
                parts.append("Days \(range.lowerBound)–\(range.upperBound)")
            } else {
                parts.append("Days \(sorted.prefix(6).joined(separator: ", "))" + (sorted.count > 6 ? "…" : ""))
            }
        }
        if spec.lastDay {
            parts.append("Last day")
        }
        if spec.lastWeekday {
            parts.append("Last weekday")
        }
        for offset in spec.lastDayOffsets.sorted() {
            parts.append("\(offset) \(offset == 1 ? "day" : "days") before last day")
        }
        for day in spec.nearestWeekdays.sorted() {
            parts.append("Nearest weekday to day \(day)")
        }
        return parts.joined(separator: ", ")
    }

    static func describeMonthField(_ token: String, months: Set<Int>) -> String {
        if token == "*" || months.count == 12 {
            return "Every month"
        }
        if let step = stepInterval(token: token, min: 1, max: 12) {
            return step == 1 ? "Every month" : "Every \(step) months"
        }
        if let range = contiguousRange(in: months), range.count >= 3,
           let start = fullMonthNames[range.lowerBound],
           let end = fullMonthNames[range.upperBound] {
            return "\(start)–\(end)"
        }
        let ordered = months.sorted().compactMap { fullMonthNames[$0] }
        return ordered.prefix(4).joined(separator: ", ") + (ordered.count > 4 ? "…" : "")
    }

    static func describeDayOfWeekField(_ token: String, spec: DayOfWeekSpec) -> String {
        if token == "?" {
            return "Any (unspecified)"
        }
        if spec.isUnconstrained {
            return "Every day"
        }
        var parts: [String] = []
        if !spec.weekdays.isEmpty {
            if let range = contiguousRange(in: spec.weekdays), range.count >= 3,
               let start = fullWeekdayNames[range.lowerBound],
               let end = fullWeekdayNames[range.upperBound] {
                parts.append("\(start)–\(end)")
            } else {
                let ordered = spec.weekdays.sorted().compactMap { fullWeekdayNames[$0] }
                parts.append(ordered.joined(separator: ", "))
            }
        }
        for wd in spec.lastWeekdays.sorted() {
            if let name = fullWeekdayNames[wd] {
                parts.append("Last \(name)")
            }
        }
        for nth in spec.nthWeekdays.sorted(by: { ($0.nth, $0.weekday) < ($1.nth, $1.weekday) }) {
            if let name = fullWeekdayNames[nth.weekday] {
                parts.append("\(formatOrdinal(nth.nth)) \(name)")
            }
        }
        return parts.joined(separator: ", ")
    }

    static func describeYearField(_ token: String, years: Set<Int>?) -> String {
        guard let years else {
            return "Every year"
        }
        if let range = contiguousRange(in: years), range.count >= 3 {
            return "\(range.lowerBound)–\(range.upperBound)"
        }
        let sorted = years.sorted().map(String.init)
        return sorted.prefix(4).joined(separator: ", ") + (sorted.count > 4 ? "…" : "")
    }
}
