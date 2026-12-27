//
// Copyright 2026 Gua
//
// SPDX-License-Identifier: AGPL-3.0-only
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

/// The values a service attached to its message, or the current ones once this account is connected to it.
struct ServiceCardView: View {
    let card: ServiceCard
    let presentation: ServiceCardPresentation
    /// When the message was sent, which is how old its own values are.
    let sentAt: Date
    /// Asks for current values: by connecting, or again after a failure.
    let refresh: () -> Void
    
    @Environment(\.serviceCardStrings) private var strings
    @Environment(\.locale) private var locale
    
    private var content: ServiceCardContent {
        isUnavailable ? presentation.content.outdated : presentation.content
    }
    
    private var isUnavailable: Bool {
        presentation.status == .unavailable
    }
    
    /// A card that replaces only a quote follows the message's own text, so it needs no heading of its own.
    private var isInsideMessage: Bool {
        card.replacement != .body
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isInsideMessage {
                header
                    .padding(.horizontal, 4)
            }
            box
        }
        .padding(.top, 2)
        .fixedSize(horizontal: false, vertical: true)
    }
    
    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let eyebrow = card.eyebrow {
                HStack(spacing: 6) {
                    if let icon = eyebrow.icon {
                        CompoundIcon(icon.compoundIcon, size: .custom(18), relativeTo: .compound.bodyMD)
                            .accessibilityHidden(true)
                    }
                    Text(eyebrow.text)
                        .font(.compound.bodyMDSemibold)
                        .serviceTextLine()
                }
                .foregroundStyle(ServiceCardColors.secondaryText)
                .padding(.bottom, 1)
            }
            
            Text(content.title)
                .font(.compound.headingMDBold)
                .tracking(ServiceTextTracking.headingMD)
                .foregroundStyle(.compound.textPrimary)
                .serviceTextLine()
                .accessibilityAddTraits(.isHeader)
            
            if let caption = content.caption {
                Text(caption)
                    .font(.compound.bodyMD)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .serviceTextLine()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    
    // MARK: - Box
    
    private var box: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if isInsideMessage {
                    insideHeader
                        .padding(.bottom, 5)
                        .accessibilitySortPriority(4)
                }
                summary
                
                if !content.rows.isEmpty {
                    rowDivider
                    ForEach(Array(content.rows.enumerated()), id: \.offset) { index, row in
                        if row.isSeparated, index > 0 {
                            rowDivider
                        }
                        rowView(row)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 11)
            // The refresh row brings its own divider and room.
            .padding(.bottom, refreshTitle != nil ? 3 : content.rows.isEmpty ? 11 : 8)
            
            refreshButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .serviceCardBox()
        // Read as title, status, amount and rows, although the status stands below the amount.
        .accessibilityElement(children: .contain)
    }
    
    private var insideHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(content.title)
                .font(.compound.bodyMDSemibold)
                .serviceTextLine()
            if let caption = content.caption {
                Text(caption)
                    .font(.compound.bodyMD)
                    .serviceTextLine()
            }
        }
        .foregroundStyle(ServiceCardColors.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
    
    @ViewBuilder
    private var summary: some View {
        if isUnavailable {
            heading(strings[.unavailable], icon: .info, tone: .neutral)
            ageLine
        } else if let value = content.value {
            valueSummary(value)
        } else {
            if let status = content.status {
                heading(status.text, icon: status.icon, tone: status.tone)
            }
            note
            ageLine
        }
    }
    
    @ViewBuilder
    private func valueSummary(_ value: ServiceCardContent.Value) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ServiceAmountLabel(text: value.label)
            ServiceAmountText(prefix: value.prefix, text: value.text)
            if let detail = value.detail {
                Text(detail)
                    .font(.compound.bodyMD)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .serviceTextLine()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilitySortPriority(2)
        
        ageLine
        statusLine
        progressBar
        if content.note != nil {
            // The progress bar has no room below it of its own.
            note
                .padding(.top, content.progress != nil ? 5 : 0)
        }
    }
    
    // MARK: - Status
    
    private func heading(_ text: String, icon: ServiceCardIcon?, tone: ServiceCardTone) -> some View {
        HStack(spacing: 10) {
            if let icon {
                CompoundIcon(icon.compoundIcon, size: .custom(30), relativeTo: .compound.headingMD)
                    .foregroundStyle(tone == .positive ? ServiceCardColors.positiveIcon : ServiceCardColors.secondaryText)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(tone == .positive ? .compound.headingMDBold : .compound.headingSMSemibold)
                .tracking(tone == .positive ? ServiceTextTracking.headingMD : 0)
                .foregroundStyle(tone == .attention ? ServiceCardColors.attention : .compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 1)
        .padding(.bottom, 3)
        .accessibilityElement(children: .combine)
        .accessibilitySortPriority(3)
    }
    
    @ViewBuilder
    private var statusLine: some View {
        if content.status != nil || content.progressText != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    statusChip
                    Spacer(minLength: 8)
                    progressText
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    statusChip
                    progressText
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 5)
            // The divider of the rows brings its own room.
            .padding(.bottom, content.progress == nil && content.note == nil && !content.rows.isEmpty ? 0 : 2)
            .accessibilityElement(children: .combine)
            .accessibilitySortPriority(3)
        }
    }
    
    @ViewBuilder
    private var statusChip: some View {
        if let status = content.status {
            ServiceStatusChip(status: status)
        }
    }
    
    @ViewBuilder
    private var progressText: some View {
        if let progressText = content.progressText {
            Text(progressText)
                .font(.compound.bodyMDSemibold)
                .monospacedDigit()
                .foregroundStyle(ServiceCardColors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .serviceTextLine()
        }
    }
    
    @ViewBuilder
    private var progressBar: some View {
        if let progress = content.progress {
            Capsule()
                .fill(ServiceCardColors.track)
                .overlay {
                    GeometryReader { geometry in
                        ServiceCardColors.positiveIcon
                            .frame(width: geometry.size.width * CGFloat(progress) / 100)
                    }
                }
                .clipShape(.capsule)
                .overlay { Capsule().strokeBorder(ServiceCardColors.outline) }
                .frame(height: 10)
                .padding(.top, 4)
                .accessibilityElement()
                .accessibilityLabel((Double(progress) / 100).formatted(.percent.locale(locale)))
                // The text beside the status already says it.
                .accessibilityHidden(content.progressText != nil)
        }
    }
    
    @ViewBuilder
    private var note: some View {
        if let note = content.note {
            Text(note)
                .font(.compound.bodyMD)
                .foregroundStyle(.compound.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .serviceTextLine()
        }
    }
    
    // MARK: - Age
    
    @ViewBuilder
    private var ageLine: some View {
        if let ageText {
            HStack(spacing: 8) {
                Text(ageText)
                    .font(.compound.bodyMD)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .serviceTextLine()
                if presentation.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .accessibilityHidden(true)
                }
            }
        }
    }
    
    private var ageText: String? {
        switch presentation.status {
        case .fixed:
            nil
        case .notConnected, .unavailable:
            valuesDate
        case .connected(let asOf, let hasFailed):
            if hasFailed {
                strings(.failed, asOf.map(updateTime) ?? valuesDate)
            } else {
                asOf.map(updateTime) ?? valuesDate
            }
        }
    }
    
    private var valuesDate: String {
        strings(.valuesFrom, sentAt.formattedServiceCardDay(locale: locale))
    }
    
    private func updateTime(_ date: Date) -> String {
        let calendar = Calendar.current
        return if calendar.isDateInToday(date) {
            strings(.updatedToday, date.formattedServiceCardTime(locale: locale))
        } else if calendar.isDateInYesterday(date) {
            strings(.updatedYesterday, date.formattedServiceCardTime(locale: locale))
        } else {
            strings(.updatedOn, date.formattedServiceCardDay(locale: locale))
        }
    }
    
    // MARK: - Rows
    
    private var rowDivider: some View {
        ServiceCardDivider()
            .padding(.top, 9)
            .padding(.bottom, 3)
    }
    
    private func rowView(_ row: ServiceCardContent.Row) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            ServiceCardRowLayout {
                Text(row.label)
                    .font(.compound.bodyLG)
                    .foregroundStyle(isUnavailable ? ServiceCardColors.secondaryText : .compound.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .serviceTextLine()
            } value: {
                Text(row.text)
                    .font(isUnavailable ? .compound.bodyLG : .compound.bodyLGSemibold)
                    .foregroundStyle(isUnavailable ? ServiceCardColors.secondaryText : row.tone.textColor)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .fixedSize(horizontal: false, vertical: true)
                    .serviceTextLine()
            }
            if let detail = row.detail {
                Text(detail)
                    .font(.compound.bodyMD)
                    .foregroundStyle(ServiceCardColors.secondaryText)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .serviceTextLine()
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilitySortPriority(1)
    }
    
    // MARK: - Refreshing
    
    private var refreshTitle: String? {
        switch presentation.status {
        case .notConnected: strings[.seeCurrentValues]
        case .connected(_, hasFailed: true): strings[.tryAgain]
        case .fixed, .connected, .unavailable: nil
        }
    }
    
    @ViewBuilder
    private var refreshButton: some View {
        if let refreshTitle {
            ServiceCardDivider()
            Button(action: refresh) {
                HStack(spacing: 7) {
                    CompoundIcon(\.restart, size: .small, relativeTo: .compound.bodyLG)
                        .accessibilityHidden(true)
                    Text(refreshTitle)
                        .font(.compound.bodyLGSemibold)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.compound.textLinkExternal)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(presentation.isRefreshing)
        }
    }
}

private struct ServiceStatusChip: View {
    @ScaledMetric(relativeTo: .footnote) private var cornerRadius = 14.0
    
    let status: ServiceCardContent.Status
    
    var body: some View {
        Text(status.text)
            .font(.compound.bodySMSemibold)
            .foregroundStyle(status.tone.textColor)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 11)
            .padding(.vertical, 3)
            .background(status.tone.background, in: .rect(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(status.tone == .neutral ? ServiceCardColors.outline : status.tone.textColor)
            }
    }
}

private extension ServiceCardTone {
    var textColor: Color {
        switch self {
        case .neutral: .compound.textPrimary
        case .attention: ServiceCardColors.attention
        case .progress: ServiceCardColors.progress
        case .positive: ServiceCardColors.positive
        }
    }
    
    var background: Color {
        switch self {
        case .neutral: .clear
        case .attention: ServiceCardColors.attentionBackground
        case .progress: ServiceCardColors.progressBackground
        case .positive: ServiceCardColors.positiveBackground
        }
    }
}
