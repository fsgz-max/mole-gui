import SwiftUI

/// `@State` is a compiler macro in the macOS 27 SDK and its plugin ships only with
/// full Xcode. This wrapper stores a plain `State` so the app builds with the
/// Command Line Tools alone; SwiftUI finds the nested `State` like any dynamic property.
@propertyWrapper
struct UIState<Value>: DynamicProperty {
    private let storage: State<Value>

    init(wrappedValue: Value) { storage = State(initialValue: wrappedValue) }

    var wrappedValue: Value {
        get { storage.wrappedValue }
        nonmutating set { storage.wrappedValue = newValue }
    }

    var projectedValue: Binding<Value> { storage.projectedValue }
}

extension Text {
    /// Text whose content comes from a variable but is still looked up in Localizable.strings
    /// (screen titles, tab names, row captions). Unknown strings show as they are.
    init(loc s: String) {
        // A "%" would be read as a format sign: such text (names from outside) is shown as it is.
        if s.contains("%") { self.init(verbatim: s) } else { self.init(LocalizedStringKey(s)) }
    }
}
