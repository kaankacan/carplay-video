import Foundation

struct IPTVBrowser: Sendable {
    enum Kind: Equatable, Sendable { case all, live, movies }
    struct Group: Sendable {
        let name: String?
        let count: Int
        var title: String { name.map { $0.isEmpty ? String(localized: "Diğer") : $0 } ?? String(localized: "Tüm kanallar") }
    }

    let recent: [IPTVChannel]
    let groups: [Group]
    let channels: [IPTVChannel]

    static func browse(_ source: [IPTVChannel], kind: Kind, group: String?, query: String,
                       favorites: Set<String>?, history: [String], includeGroups: Bool = true) throws -> IPTVBrowser {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let overview = group == nil && query.isEmpty && favorites == nil
        let all = overview && kind == .all
        if all, !includeGroups, history.isEmpty {
            return IPTVBrowser(recent: [], groups: [], channels: source)
        }
        let wanted = Set(history)
        var recent: [String: IPTVChannel] = [:]
        var counts: [String: Int] = [:]
        var channels: [IPTVChannel] = []
        for (i, channel) in source.enumerated() {
            if i % 256 == 0 { try Task.checkCancellation() }
            if let favorites, !favorites.contains(channel.id) { continue }
            if kind != .all && (kind == .movies) != channel.isOnDemand { continue }
            if let group, group != channel.group { continue }
            if !query.isEmpty && !channel.name.localizedStandardContains(query)
                && !channel.group.localizedStandardContains(query) { continue }
            if overview {
                if includeGroups { counts[channel.group, default: 0] += 1 }
                if wanted.contains(channel.id) { recent[channel.id] = channel }
            }
            if !all { channels.append(channel) }
        }
        if all { channels = source }
        let groups: [Group]
        if counts.count > 1 {
            groups = [Group(name: nil, count: channels.count)] +
                counts.map { Group(name: $0.key, count: $0.value) }.sorted {
                    if $0.count != $1.count { return $0.count > $1.count }
                    return $0.title < $1.title
                }
        } else { groups = [] }
        return IPTVBrowser(recent: history.compactMap { recent[$0] }, groups: groups, channels: channels)
    }
}
