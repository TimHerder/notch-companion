import Foundation

struct RuntimeModelChoice: Codable, Hashable, Identifiable {
    var model: String
    var provider: String? = nil
    var reasoningEffort: String? = nil
    /// Claude Code's Ultracode, beside any effort; nil keeps the profile's own.
    var ultracode: Bool? = nil
    var id: String { (provider ?? "") + ":" + model }

    /// Hermes accepts a slash-command argument string. Catalog values must not
    /// inject flags such as --global into that string.
    var hermesSessionValue: String? {
        let tokens = [model] + [provider].compactMap { $0 }
        guard tokens.allSatisfy({ !$0.isEmpty && !$0.hasPrefix("-") &&
            $0.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._/:@+[]")).contains($0) }
        }) else { return nil }
        // A bare model lets Hermes auto-detect another provider (including an
        // unauthenticated aggregator). The adapter waits for the live agent
        // before passing this explicit, session-only provider selection.
        guard let provider else { return nil }
        return model + " --provider " + provider + " --session"
    }
}

struct RuntimeModelOption: Identifiable, Equatable {
    var choice: RuntimeModelChoice
    var title: String
    /// The provider's display name, where a catalog lists several.
    var providerTitle: String? = nil
    var reasoningEfforts: [String] = []
    var defaultReasoningEffort: String? = nil
    var offersUltracode = false
    /// Claude Code's Auto permission mode works with this model and its settings do not turn it off.
    var offersAuto = false
    var id: String { choice.id }
    var provider: String { providerTitle ?? choice.provider ?? "" }

    static func effortTitle(_ effort: String) -> String { effort == "xhigh" ? "Extra high" : effort.capitalized }
}

struct ModelCatalogKey: Hashable {
    var route: RuntimeRoute
    var cwd: String
}

struct RuntimeModelCatalog: Equatable {
    var defaultModel: RuntimeModelChoice?
    var models: [RuntimeModelOption] = []
    var configuredContextWindow: Int? = nil
    var note: String? = nil

    func matchingModels(_ search: String) -> [RuntimeModelOption] {
        models.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.choice.model.localizedCaseInsensitiveContains(search)
            || $0.provider.localizedCaseInsensitiveContains(search) }
    }

    struct Section: Identifiable {
        var title: String
        var options: [RuntimeModelOption]
        var id: String { title }
    }

    /// The models under their providers' names, both in the catalog's order.
    static func sections(_ options: [RuntimeModelOption]) -> [Section] {
        options.reduce(into: []) { sections, option in
            if let index = sections.firstIndex(where: { $0.title == option.provider }) { sections[index].options.append(option) }
            else { sections.append(Section(title: option.provider, options: [option])) }
        }
    }
    var listsSeveralProviders: Bool { models.contains { $0.provider != models[0].provider } }

    /// How an agent names a model when it delegates: with its provider where the catalog has several, since they can share names.
    func delegationName(_ choice: RuntimeModelChoice) -> String { listsSeveralProviders ? choice.id : choice.model }

    /// The models a delegating agent can mean by a name; more than one when it left out a provider it needed to name.
    func models(named name: String) -> [RuntimeModelOption] {
        if let exact = models.first(where: { $0.id == name }) { return [exact] }
        return models.filter { $0.choice.model == name }
    }

    func option(for choice: RuntimeModelChoice) -> RuntimeModelOption? {
        if let exact = models.first(where: { $0.choice.id == choice.id }) { return exact }
        let matching = models.filter { $0.choice.model == choice.model && ($0.choice.provider == nil || choice.provider == nil) }
        return matching.count == 1 ? matching.first : nil
    }

    func title(for choice: RuntimeModelChoice) -> String { option(for: choice)?.title ?? choice.model }

    func contains(_ choice: RuntimeModelChoice) -> Bool {
        guard option(for: choice) != nil || defaultModel?.id == choice.id else { return false }
        guard choice.ultracode != true || option(for: choice)?.offersUltracode == true else { return false }
        return choice.reasoningEffort.map { option(for: choice)?.reasoningEfforts.contains($0) == true } ?? true
    }

    static func hermes(_ payload: [String: Any]) -> Self {
        let provider = nonempty(payload["provider"])
        let defaultModel = nonempty(payload["model"]).map { RuntimeModelChoice(model: $0, provider: provider) }
        // The frontend lists only providers its read-only sign-in guard can run. The configured one leads.
        func isConfigured(_ row: [String: Any]) -> Bool {
            row["slug"] as? String == provider || (row["aliases"] as? [String] ?? []).contains(provider ?? "")
        }
        let listed = payload["providers"] as? [[String: Any]] ?? []
        let rows = listed.filter(isConfigured) + listed.filter { !isConfigured($0) }
        var seen = Set<String>()
        let efforts = payload["reasoning_efforts"] as? [String] ?? []
        let models = rows.flatMap { row -> [RuntimeModelOption] in
            let capabilities = row["capabilities"] as? [String: [String: Any]] ?? [:]
            let slug = isConfigured(row) ? provider : nonempty(row["slug"])
            return (row["models"] as? [String] ?? []).compactMap { name in
                let choice = RuntimeModelChoice(model: name, provider: slug)
                guard choice.hermesSessionValue != nil, seen.insert(choice.id).inserted else { return nil }
                let caps = capabilities[name] ?? [:]
                let supported = caps["reasoning"] as? Bool == false ? [] : efforts.filter {
                    ($0 != "none" || caps["can_disable_reasoning"] as? Bool != false)
                        && ($0 != "persistent" || caps["persistent_reasoning"] as? Bool == true)
                }
                return RuntimeModelOption(choice: choice, title: name, providerTitle: nonempty(row["name"]) ?? slug, reasoningEfforts: supported)
            }
        }
        return Self(defaultModel: defaultModel, models: models,
                    note: "Models from the providers you set up in Hermes. Provider sign-in stays in Hermes.")
    }

    static func codex(config: [String: Any], rows: [[String: Any]]) -> Self {
        let provider = nonempty(config["model_provider"])
        // isDefault is a catalog recommendation, not the user's config override.
        let name = nonempty(config["model"]) ?? rows.first { $0["isDefault"] as? Bool == true }.flatMap { nonempty($0["model"]) }
        var seen = Set<String>()
        let models = rows.compactMap { row -> RuntimeModelOption? in
            guard row["hidden"] as? Bool != true, let model = nonempty(row["model"]), seen.insert(model).inserted else { return nil }
            return RuntimeModelOption(choice: RuntimeModelChoice(model: model, provider: provider),
                                      title: nonempty(row["displayName"]) ?? model,
                                      reasoningEfforts: (row["supportedReasoningEfforts"] as? [[String: Any]] ?? []).compactMap { nonempty($0["reasoningEffort"]) },
                                      defaultReasoningEffort: nonempty(row["defaultReasoningEffort"]))
        }
        var defaultChoice = name.map { RuntimeModelChoice(model: $0, provider: provider) }
        if let option = models.first(where: { $0.choice.model == name }),
           let effort = nonempty(config["model_reasoning_effort"]) ?? option.defaultReasoningEffort,
           option.reasoningEfforts.contains(effort) {
            defaultChoice?.reasoningEffort = effort
        }
        return Self(defaultModel: defaultChoice, models: models,
                    configuredContextWindow: positive(config["model_context_window"]))
    }
}

struct RuntimeContextUsage: Codable, Equatable {
    var used: Int?
    var limit: Int?
    var estimated: Bool = false
    var reportedAt = Date()

    /// Used over the window, unclamped, so an over-limit report reads as one.
    var ratio: Double? {
        guard let used, let limit, limit > 0 else { return nil }
        return Double(used) / Double(limit)
    }
    var fraction: Double? { ratio.map { min(1, max(0, $0)) } }
    var label: String {
        let prefix = estimated ? "≈" : ""
        if let used, let limit { return "\(prefix)\(Self.tokens(used)) / \(Self.tokens(limit))" }
        if let used { return "\(prefix)\(Self.tokens(used)) used" }
        if let limit { return "\(Self.tokens(limit)) window" }
        return "Not reported yet"
    }
    var detail: String {
        let count = used.map { "\($0.formatted()) tokens used" } ?? "Usage not reported"
        let maximum = limit.map { " of \($0.formatted())" } ?? "; context window not reported"
        return (estimated ? "Runtime estimate: " : "Last runtime report: ") + count + maximum + ". Updated \(reportedAt.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .app)))."
    }
    static func tokens(_ value: Int) -> String {
        if value >= 1_000_000 { return String(format: "%.1fM", Double(value) / 1_000_000).replacingOccurrences(of: ".0M", with: "M") }
        if value >= 1_000 { return String(format: "%.1fk", Double(value) / 1_000).replacingOccurrences(of: ".0k", with: "k") }
        return String(value)
    }
    static func hermes(_ payload: [String: Any]) -> Self? {
        let used = nonnegative(payload["context_used"]), limit = positive(payload["context_max"])
        guard used != nil || limit != nil else { return nil }
        return Self(used: used, limit: limit, estimated: payload["context_estimated"] as? Bool ?? false)
    }
    static func codex(_ payload: [String: Any]) -> Self? {
        let last = payload["last"] as? [String: Any] ?? [:]
        let used = nonnegative(last["totalTokens"]), limit = positive(payload["modelContextWindow"])
        guard used != nil || limit != nil else { return nil }
        return Self(used: used, limit: limit)
    }
}

struct RuntimeSessionInfo: Codable, Equatable {
    var model: String? = nil
    var provider: String? = nil
    var context: RuntimeContextUsage? = nil
    var capabilities: RuntimeCapabilities? = nil
    var capabilityNote: String? = nil
    var nativeInterface: String? = nil
    /// Claude Code's own Ultracode for this profile, applied when a conversation has no choice.
    var profileUltracode: Bool? = nil
    /// The harness's own permission mode, which Default permissions uses: a `PermissionMode` raw value or a native title.
    var profilePermission: String? = nil
    var profilePermissionMode: PermissionMode? { profilePermission.flatMap(PermissionMode.init(rawValue:)) }
    var profilePermissionTitle: String? { profilePermissionMode?.title ?? profilePermission }

    mutating func merge(_ payload: [String: Any], runtime: RuntimeKind) {
        if let value = payload["interface"] as? String { nativeInterface = value }
        if let values = payload["capabilities"] as? [String: Any] {
            var supported = capabilities ?? runtime.capabilities
            supported.merge(values)
            capabilities = supported
        }
        if let note = payload["capability_note"] as? String { capabilityNote = note }
        if let value = payload["profile_ultracode"] as? Bool { profileUltracode = value }
        // Present but null: the process could not report it, so a saved mode no longer holds.
        if payload.keys.contains("profile_permission_mode") { profilePermission = nonempty(payload["profile_permission_mode"]) }
        if payload["context_reset"] as? Bool == true { context = nil }
        let usage = payload["usage"] as? [String: Any]
        if let value = nonempty(payload["model"]) ?? nonempty(usage?["model"]), value != model {
            model = value
            context = nil // The previous model's limit must not follow a switch.
        }
        if let value = nonempty(payload["provider"]) { provider = value }
        if let usage {
            // New adapters normalize occupancy themselves. Never parse their
            // cumulative billing totals as Codex's last-turn context snapshot.
            if let sample = runtime == .codex ? RuntimeContextUsage.codex(usage) : RuntimeContextUsage.hermes(usage) { context = sample }
        }
    }
}

private func nonempty(_ value: Any?) -> String? {
    guard let value = value as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return value
}
private func nonnegative(_ value: Any?) -> Int? {
    guard let value = value as? Int, value >= 0 else { return nil }
    return value
}
private func positive(_ value: Any?) -> Int? {
    guard let value = nonnegative(value), value > 0 else { return nil }
    return value
}
