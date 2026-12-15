import SwiftUI

extension CapyUsage {
    var hasDetail: Bool {
        period != nil || [credits, reviewCredits, machineMinutes].contains { $0?.remaining != nil || $0?.unlimited == true }
    }
}

struct CapyOrganizationBadge: View {
    let usage: CapyUsage
    @State private var hover = HoverPopoverState()

    var body: some View {
        Button(action: hover.openDetails) {
            PlanBadge(plan: String(localized: "Organization"), disclosure: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Show details")
        .hoverDetail(hover) {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                CapyOrganizationDetail(usage: usage, now: context.date)
            }
        }
        .onDisappear { hover.dismiss() }
    }
}

struct CapyOrganizationDetail: View {
    let usage: CapyUsage
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let period = usage.period {
                HStack {
                    Text("Current Billing Period").fontWeight(.semibold)
                    Spacer(minLength: 4)
                    Text(verbatim: "\(day(period.start)) – \(day(period.end))")
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            if !balances.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Remaining").fontWeight(.semibold)
                        Spacer()
                        if let sharedReset { resetLabel(sharedReset) }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    ForEach(balances, id: \.title) { entry in
                        HStack {
                            Text(entry.title)
                            Spacer(minLength: 4)
                            VStack(alignment: .trailing, spacing: 2) {
                                entry.amount
                                if sharedReset == nil, let date = entry.balance.resetsAt {
                                    resetLabel(date).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            if let totals = usage.period?.totals {
                if !balances.isEmpty { Divider() }
                HStack(spacing: 16) {
                    UsageSummary(title: String(localized: "Billed by Capy"), figures: [dollars(totals.billedDollars)])
                    Divider()
                    UsageSummary(title: String(localized: "Tokens"), figures: [MetricFormatter.number(Double(totals.tokens), kind: .count, style: .row)])
                }
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(0.65)
                if totals.connectedSubscription != nil || totals.byok != nil {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Est. API Value")
                            Spacer()
                            if let connected = totals.connectedSubscription, let own = totals.byok {
                                Text(dollars(connected + own))
                            }
                        }
                        .fontWeight(.semibold)
                        if let connected = totals.connectedSubscription {
                            HStack { Text("Connected Subscriptions"); Spacer(minLength: 4); Text(dollars(connected)) }
                        }
                        if let own = totals.byok {
                            HStack { Text("Own API Keys"); Spacer(minLength: 4); Text(dollars(own)) }
                        }
                    }
                    Text("Estimates for usage Capy didn't bill. They don't show what other providers charged.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .padding(UsageBreakdownDetail.padding)
        .frame(width: UsageBreakdownDetail.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var balances: [Entry] {
        [
            Entry("Credits", usage.credits, dollars: true),
            Entry("Review Credits", usage.reviewCredits),
            Entry("Machine Minutes", usage.machineMinutes)
        ].compactMap(\.self)
    }

    private var sharedReset: Date? {
        guard let date = balances.first?.balance.resetsAt else { return nil }
        return balances.allSatisfy { $0.balance.resetsAt == date } ? date : nil
    }

    private func resetLabel(_ date: Date) -> Text {
        if let duration = Formatters.duration(from: now, to: date) { return Text("Resets in \(duration)") }
        return Text("Resets soon")
    }

    private func day(_ date: Date) -> String {
        var format = Date.FormatStyle.dateTime.month(.abbreviated).day()
        format.timeZone = .gmt
        return date.formatted(format)
    }

    private func dollars(_ number: Double) -> String {
        MetricFormatter.number(number, kind: .dollars, style: .row)
    }

    private struct Entry {
        let title: String
        let balance: CapyUsage.Balance
        let dollars: Bool

        init?(_ title: LocalizedStringResource, _ balance: CapyUsage.Balance?, dollars: Bool = false) {
            guard let balance, balance.unlimited || balance.remaining != nil else { return nil }
            self.title = String(localized: title)
            self.balance = balance
            self.dollars = dollars
        }

        @ViewBuilder var amount: some View {
            if balance.unlimited {
                Text("Unlimited")
            } else if let remaining = balance.remaining {
                let value = Text(number(remaining)).fontWeight(.semibold)
                if let granted = balance.granted {
                    Text("\(value) of \(number(granted))")
                } else {
                    value
                }
            }
        }

        private func number(_ amount: Double) -> String {
            if dollars {
                let digits = amount == amount.rounded() ? 0 : 2
                return amount.formatted(.currency(code: "USD").precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
            }
            return amount.rounded(.down).formatted(.number.precision(.fractionLength(0)))
        }
    }
}
