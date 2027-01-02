//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

@testable import ElementX
import Foundation
import Testing

struct DateTests {
    let calendar = Calendar.current
    var startOfToday: Date {
        Calendar.current.startOfDay(for: .now)
    }
    
    var startOfYesterday: Date {
        // swiftlint: disable:next force_unwrapping
        Calendar.current.startOfDay(for: Calendar.current.date(byAdding: .day, value: -1, to: .now)!)
    }
    
    @Test
    func minimalDateFormatting() throws {
        let today = try #require(calendar.date(byAdding: DateComponents(hour: 9, minute: 30), to: startOfToday))
        #expect(today.formattedMinimal() == today.formatted(date: .omitted, time: .shortened))
        
        let yesterday = try #require(calendar.date(byAdding: .hour, value: 1, to: startOfYesterday))
        #expect(yesterday.formattedMinimal() == "Yesterday")
        
        let nearYesterday = try #require(calendar.date(byAdding: DateComponents(hour: -10), to: today))
        #expect(nearYesterday.formattedMinimal() == "Yesterday")
        
        let threeDaysAgo = try #require(calendar.date(byAdding: .day, value: -3, to: startOfToday))
        #expect(threeDaysAgo.formattedMinimal() == threeDaysAgo.formatted(.dateTime.weekday(.wide)))
        
        let sometimeInTheLastYear = try #require(calendar.date(byAdding: .month, value: -10, to: startOfToday))
        #expect(sometimeInTheLastYear.formattedMinimal() == sometimeInTheLastYear.formatted(.dateTime.day().month()))
        
        let theMillennium = try #require(calendar.date(from: DateComponents(year: 2000, month: 1, day: 1)))
        #expect(theMillennium.formattedMinimal() == theMillennium.formatted(.dateTime.year().day().month()))
    }
    
    @Test
    func expirationDateFormatting() throws {
        // Within 24 hours → show time only
        let in23Hours = try #require(calendar.date(byAdding: .hour, value: 23, to: .now))
        #expect(in23Hours.formattedExpiration() == in23Hours.formatted(date: .omitted, time: .shortened))
        
        // Just over the 24h boundary → show day and month
        let in25Hours = try #require(calendar.date(byAdding: .hour, value: 25, to: .now))
        #expect(in25Hours.formattedExpiration() == in25Hours.formatted(.dateTime.day().month()))
        
        // Several months away → show day and month
        let inSixMonths = try #require(calendar.date(byAdding: .month, value: 6, to: .now))
        #expect(inSixMonths.formattedExpiration() == inSixMonths.formatted(.dateTime.day().month()))
        
        // More than a year away → show year only
        let inTwoYears = try #require(calendar.date(byAdding: .year, value: 2, to: .now))
        #expect(inTwoYears.formattedExpiration() == inTwoYears.formatted(.dateTime.year()))
    }
    
    @Test
    func dateSeparatorFormatting() throws {
        let today = try #require(calendar.date(byAdding: DateComponents(hour: 9, minute: 30), to: startOfToday))
        #expect(today.formattedDateSeparator() == "Today")
        
        let yesterday = try #require(calendar.date(byAdding: .hour, value: 1, to: startOfYesterday))
        #expect(yesterday.formattedDateSeparator() == "Yesterday")
        
        let nearYesterday = try #require(calendar.date(byAdding: DateComponents(hour: -10), to: today))
        #expect(nearYesterday.formattedDateSeparator() == "Yesterday")
        
        let threeDaysAgo = try #require(calendar.date(byAdding: .day, value: -3, to: startOfToday))
        #expect(threeDaysAgo.formattedDateSeparator() == threeDaysAgo.formatted(.dateTime.weekday(.wide)))
        
        let theMillennium = try #require(calendar.date(from: DateComponents(year: 2000, month: 1, day: 1)))
        #expect(theMillennium.formattedDateSeparator() == theMillennium.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
    }
    
    /// The reference dates are in the past, so none of the formatted dates can be today or yesterday.
    @Test(arguments: [
        // The first week of the year
        (DateComponents(year: 2025, month: 1, day: 3), DateComponents(year: 2025, month: 1, day: 1), dayOfTheWeek),
        (DateComponents(year: 2025, month: 1, day: 7), DateComponents(year: 2025, month: 1, day: 1), dayOfTheWeek),
        (DateComponents(year: 2025, month: 1, day: 8), DateComponents(year: 2025, month: 1, day: 1), dayAndMonth),
        // The previous year
        (DateComponents(year: 2025, month: 1, day: 1), DateComponents(year: 2024, month: 12, day: 26), dayOfTheWeek),
        (DateComponents(year: 2025, month: 1, day: 1), DateComponents(year: 2024, month: 12, day: 25, hour: 23, minute: 59), dayMonthAndYear),
        // The same year and a date less than a year ago
        (DateComponents(year: 2025, month: 12, day: 31), DateComponents(year: 2025, month: 1, day: 1), dayAndMonth),
        (DateComponents(year: 2025, month: 12, day: 30), DateComponents(year: 2024, month: 12, day: 31), dayMonthAndYear)
    ])
    func dateSeparatorFormattingAroundTheNewYear(now: DateComponents, date: DateComponents, style: Date.FormatStyle) throws {
        let now = try #require(calendar.date(from: now)?.addingTimeInterval(12 * 60 * 60))
        let date = try #require(calendar.date(from: date))
        #expect(date.formattedDateSeparator(now: now) == date.formatted(style))
    }
    
    private nonisolated static let dayOfTheWeek = Date.FormatStyle.dateTime.weekday(.wide)
    private nonisolated static let dayAndMonth = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide)
    private nonisolated static let dayMonthAndYear = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).year()
}
