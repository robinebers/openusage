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

    /// New accounts start with one real limit or balance. Declaration order keeps that choice
    /// stable while the user drags rows. Previously unpinned accounts follow all reported limits.
    func menuBarIDs(for account: DashboardAccount) -> Set<String> {
        if !account.members.isEmpty {
            return Set(account.members.flatMap { menuBarIDs(for: $0) }).subtracting(state.hiddenMetricIDs)
        }
        if let selected = state.menuBarSelections[account.id] { return selected }
        let allLimits = state.menuBarAllLimitsByDefault.contains(account.id)
        let candidates = Set(account.lines.filter { line in
            let metric = line.descriptor
            guard line.isVisible, metric.historyRow == nil, !line.data.showsResetExpiries else { return false }
            // Copilot's organization credits are reported as a count without a cap.
            return line.data.isBounded || metric.balance(in: line.data) != nil
                || (metric.providerKind == .copilot && metric.key == "orgCredits")
        }.map(\.id))
        if allLimits { return candidates }
        guard let first = registry.descriptors(for: account.id).first(where: { candidates.contains($0.id) }) else { return [] }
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
