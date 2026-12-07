extension LayoutStore {
    var menuBarPriorityOnly: Bool {
        get { state.menuBarPriorityOnly }
        set {
            guard newValue != menuBarPriorityOnly else { return }
            _ = recordingUndoStep {
                state.menuBarPriorityOnly = newValue
                return true
            }
        }
    }

    var menuBarLimit: MenuBarLimit {
        get { state.menuBarLimit }
        set {
            guard newValue != menuBarLimit else { return }
            _ = recordingUndoStep {
                state.menuBarLimit = newValue
                return true
            }
        }
    }

    /// Until customized, show the preferred readings this plan reports. Only fall back to a
    /// different reading when none are available. Dragging changes display order alone.
    func menuBarIDs(for account: DashboardAccount) -> Set<String> {
        if !account.members.isEmpty {
            return Set(account.members.flatMap { menuBarIDs(for: $0) }).subtracting(state.hiddenMetricIDs)
        }
        if let selected = state.menuBarSelections[account.id] { return selected }
        let candidates = account.lines.filter { line in
            let metric = line.descriptor
            guard line.isVisible, metric.historyRow == nil, !line.data.showsResetExpiries else { return false }
            // Copilot's organization credits are reported as a count without a cap.
            return line.data.isBounded || metric.balance(in: line.data) != nil
                || (metric.providerKind == .copilot && metric.key == "orgCredits")
        }
        let available = Set(candidates.map(\.id))
        if state.menuBarAllLimitsByDefault.contains(account.id) { return available }

        let preferred: [String] = switch account.provider.kind {
        case .claude, .codex, .muse, .zai: ["session", "weekly"]
        case .antigravity: ["geminiPro", "geminiWeekly"]
        case .amp: ["agent", "orbHours"]
        case .devin: ["weekly", "extra"]
        case .opencodeGo: ["session", "weekly", "monthly"]
        case .openrouter: ["balance"]
        case .cursor, .copilot, .grok, .ollama: []
        }
        let matches = candidates.filter { preferred.contains($0.descriptor.key) }
        if !matches.isEmpty { return Set(matches.map(\.id)) }
        guard let first = registry.descriptors(for: account.id).first(where: { available.contains($0.id) }) else { return [] }
        return [first.id]
    }

    /// Editing freezes only the touched accounts' choices, including a deliberately empty list.
    /// A unified checkbox changes the enabled copies together and undoes in one step.
    @discardableResult
    func setMenuBar(_ ids: [String], shown: Bool, in accounts: [DashboardAccount]) -> Bool {
        let members = accounts.flatMap { $0.members.isEmpty ? [$0] : $0.members }
        return recordingUndoStep {
            var changed = false
            for id in ids {
                guard let descriptor = registry.descriptor(id: id), isMetricShown(id),
                      let member = members.first(where: { $0.id == descriptor.providerID }) else { continue }
                var selected = menuBarIDs(for: member)
                if shown { selected.insert(id) } else { selected.remove(id) }
                if state.menuBarSelections[member.id] != selected {
                    state.menuBarSelections[member.id] = selected
                    state.menuBarAllLimitsByDefault.remove(member.id)
                    changed = true
                }
            }
            return changed
        }
    }
}
