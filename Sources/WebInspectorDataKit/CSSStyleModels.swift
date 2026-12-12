import WebInspectorProxyKit

/// A display section in the CSS style sidebar for a DOM element.
public struct CSSStyleSection: Sendable, Identifiable {
    /// The source of a style section.
    public enum Kind: Hashable, Sendable {
        /// The element's inline `style` declaration.
        case inlineStyle

        /// A matched CSS rule.
        case rule

        /// The style synthesized from presentational HTML attributes.
        case attributesStyle

        /// A pseudo-element style section.
        case pseudoElement(String)

        /// An inherited inline style section for an ancestor.
        case inheritedInlineStyle(ancestorIndex: Int)

        /// An inherited matched rule section for an ancestor.
        case inheritedRule(ancestorIndex: Int)
    }

    /// Stable identity for a CSS style section.
    public struct ID: Hashable, Sendable {
        /// The section kind.
        public let kind: Kind

        /// The ordinal used to disambiguate repeated section kinds.
        public let ordinal: Int
    }

    /// The stable section identity.
    public let id: ID

    /// The source of the section.
    public var kind: Kind { id.kind }

    /// The display title for the section.
    public var title: String {
        switch content {
        case let .rule(rule): rule.selectorList.text
        case let .declaration(title, _): title
        }
    }

    /// The matched rule represented by the section, if any.
    public var rule: CSS.Rule? {
        guard case let .rule(rule) = content else { return nil }
        return rule
    }

    /// The declaration block displayed in the section.
    public var style: CSS.Style {
        switch content {
        case let .rule(rule): rule.style
        case let .declaration(_, style): style
        }
    }

    /// A Boolean value indicating whether the section accepts edits.
    public var isEditable: Bool { style.isEditable }

    enum Content: Sendable {
        case rule(CSS.Rule)
        case declaration(title: String, style: CSS.Style)
    }

    let content: Content

    func replacingStyle(with style: CSS.Style) -> Self {
        switch content {
        case .rule(var rule):
            rule.style = style
            return Self(id: id, content: .rule(rule))
        case let .declaration(title, _):
            return Self(id: id, content: .declaration(title: title, style: style))
        }
    }
}
