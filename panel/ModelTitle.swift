import Foundation
import SwiftUI

enum ModelTitle {
    private static let vendors = [
        "chatgpt", "gpt", "claude", "gemini", "deepseek", "minimax",
        "mistral", "qwen", "grok", "kimi", "llama", "glm"
    ]
    private static let deploymentLabels: Set<String> = ["preview", "experimental", "latest"]

    static func compact(_ identifier: String) -> String {
        let leaf = identifier.split(separator: "/").last.map(String.init) ?? identifier
        let normalized = leaf.lowercased()
        guard let vendor = vendors.first(where: { normalized.hasPrefix($0 + "-") })
                ?? ["qwen", "glm"].first(where: {
                    normalized.hasPrefix($0) && normalized.dropFirst($0.count).first?.isNumber == true
                }) else {
            return leaf
        }
        let body = leaf.dropFirst(vendor.count).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard !body.isEmpty else { return leaf }

        let sourceParts = body.split(separator: "-").map(String.init)
        var parts = sourceParts.filter {
            !deploymentLabels.contains($0.lowercased()) &&
            !($0.count == 8 && $0.hasPrefix("20") && $0.allSatisfy { $0.isNumber })
        }
        if parts.isEmpty { parts = sourceParts }
        if let tier = parts.firstIndex(where: { $0.lowercased() == "tiered" }), tier > 0 {
            parts = Array(parts.prefix(tier))
        }
        var version: String?
        if let index = parts.firstIndex(where: isVersion) {
            var value = parts.remove(at: index)
            if vendor == "claude", !value.contains("."), parts.indices.contains(index),
               parts[index].count <= 2, parts[index].allSatisfy({ $0.isNumber }) {
                value += "." + parts.remove(at: index)
            }
            version = value.hasPrefix("v") ? "V" + value.dropFirst() : value
        }
        return (parts.map { $0.prefix(1).uppercased() + $0.dropFirst() } + [version].compactMap { $0 })
            .joined(separator: " ")
    }

    private static func isVersion(_ token: String) -> Bool {
        let value = token.lowercased().hasPrefix("v") ? token.dropFirst() : token[...]
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        return !components.isEmpty && components.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isNumber }
        }
    }
}

struct FittingModelTitle: View {
    let name: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(name).fixedSize(horizontal: true, vertical: false)
            Text(ModelTitle.compact(name))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.system(size: WidgetDesignTokens.dashboardRowLabelSize, weight: .semibold))
        .accessibilityLabel(name)
        .help(name)
    }
}
