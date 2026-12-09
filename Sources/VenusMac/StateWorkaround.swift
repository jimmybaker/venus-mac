import SwiftUI

/// SwiftUI's `@State` is now a macro whose plugin ships only with Xcode, so a
/// Command Line Tools build can't expand it. Spelling the attribute through
/// this alias selects the underlying `State` property wrapper instead, which
/// behaves identically.
typealias ViewState<Value> = SwiftUI.State<Value>
