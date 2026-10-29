import Foundation

/// A toolbar button the person defines in Settings but a script makes useful.
///
/// The definition holds what the button looks like and whether it is currently
/// placed in the toolbar. The click handler lives in `ToolbarRegistry`; a button
/// without one is shown disabled.
public struct ToolbarButton: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var title: String
    public var tooltip: String
    public var symbol: String
    /// Changes when the button is added to or removed from the toolbar, so a
    /// script's `show`/`hide` survives the next launch the way dragging it in
    /// Customize Toolbar does.
    public var visible: Bool

    public init(id: String, title: String? = nil, tooltip: String = "",
                symbol: String = "command", visible: Bool = false) {
        self.id = id
        self.title = title ?? id
        self.tooltip = tooltip
        self.symbol = symbol
        self.visible = visible
    }

    /// The label shown in the toolbar and customization palette.
    public var displayTitle: String { title.isEmpty ? id : title }

    public static func isValidID(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, tooltip, symbol, visible
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? id
        tooltip = try values.decodeIfPresent(String.self, forKey: .tooltip) ?? ""
        symbol = try values.decodeIfPresent(String.self, forKey: .symbol) ?? "command"
        visible = try values.decodeIfPresent(Bool.self, forKey: .visible) ?? false
    }
}
