/// What a view is, in words, for people who cannot see or point at it. Screen
/// readers speak it, and voice control and automated tests act on it.
///
/// Every control describes itself. An app only adds what cannot be known:
/// `accessibilityLabel` for a picture or a button without a title.
public struct Accessibility: Equatable, Sendable {
    public enum Role: Sendable {
        case group, label, heading, image, scrollArea, splitter, toolbar, alert
        case button, checkBox, radioButton, radioGroup, popUpButton, switchButton, slider, progress
        case tab, tabList, menuBar, menu, menuItem, list, listItem, columnHeader
        case textField, secureField, textArea, terminal, link
    }
    /// `adjust` is one step up or down, as with a slider.
    public enum Action: Sendable { case press, adjust }
    public enum Toggle: Sendable { case off, on, mixed }
    public enum Sort: Sendable { case ascending, descending }

    public var role: Role
    /// Its name, such as a button's title.
    public var label: String?
    /// What it holds, such as a label's text.
    public var value: String?
    /// More about it, read after the name.
    public var description: String?
    public var placeholder: String?
    public var isEnabled = true
    public var actions: Set<Action> = []
    public var text: Text?
    public var scroll: Scroll?
    public var toggle: Toggle?
    public var isSelected: Bool?
    public var allowsMultipleSelection = false
    public var opensMenu = false
    public var isExpanded: Bool?
    public var number: Number?
    public var position: Position?
    /// How many there are in a list or group, found from what is in it.
    var setSize: Int?
    public var shortcut: String?
    public var sort: Sort?
    /// Screen readers say its value at once when it changes.
    public var isAnnounced = false

    public struct Scroll: Equatable, Sendable { public var x, y, maxX, maxY: Double }
    /// The amount a slider or progress bar shows. Without a value it is not known.
    public struct Number: Equatable, Sendable {
        public var value: Double?, minimum, maximum, step: Double
        public init(_ value: Double?, _ range: ClosedRange<Double>, step: Double = 0) {
            (self.value, minimum, maximum, self.step) = (value, range.lowerBound, range.upperBound, step)
        }
    }
    /// Its place in a list, of which only the visible part may be reported.
    public struct Position: Equatable, Sendable {
        public var index, count: Int
        public init(_ index: Int, _ count: Int) { self.index = index; self.count = count }
    }

    public init(_ role: Role, label: String? = nil, value: String? = nil) {
        self.role = role; self.label = label; self.value = value
    }

    /// Text that can be read by character, word and line. Counts characters as
    /// people do: an emoji or an accented letter is one.
    public struct Text: Equatable, Sendable {
        public struct Character: Equatable, Sendable {
            public var string: String
            /// Where it is drawn, in the view's coordinates.
            public var x, width: Double
            public var startsWord: Bool
            public init(string: String, x: Double, width: Double, startsWord: Bool) { (self.string, self.x, self.width, self.startsWord) = (string, x, width, startsWord) }
        }
        public struct Line: Equatable, Sendable {
            /// With the line break at its end, if it has one.
            public var characters: [Character]
            public var isRightToLeft: Bool
            /// Its top and height within the view.
            public var y, height: Double
            public init(characters: [Character], isRightToLeft: Bool, y: Double, height: Double) {
                (self.characters, self.isRightToLeft, self.y, self.height) = (characters, isRightToLeft, y, height)
            }
        }
        /// Never empty; an empty text has one empty line.
        public var lines: [Line]
        public var anchor, caret: Int
        public init(lines: [Line], anchor: Int, caret: Int) { (self.lines, self.anchor, self.caret) = (lines, anchor, caret) }
    }
}

public enum AccessibilityScroll: Sendable { case up, down, left, right }

/// A request from assistive software, in characters as in `Accessibility.Text`.
public enum AccessibilityTextEdit: Sendable {
    case select(anchor: Int, caret: Int)
    case replaceSelection(String)
    case setValue(String)
}
