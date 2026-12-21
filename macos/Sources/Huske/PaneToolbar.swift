// The window toolbar, as each pane fills it: the pane's own controls, then
// search where the pane has it, then the record control, always last, at the
// trailing edge. That edge has the same coordinate on every pane and at
// every window width, and it is where macOS puts a window's main action.
//
// Each pane declares the whole toolbar because SwiftUI orders the items of
// nested `.toolbar` modifiers outside-in: a Record declared once around the
// panes would always come first.
//
// No `if #available` inside a toolbar builder: the branch is per view, here.

import AppKit
import SwiftUI

/// A pane's search field in the toolbar.
struct PaneSearch {
    var text: Binding<String>
    var prompt = "Search"
    /// Bumped to put the cursor in the field (⌘F, the palette).
    var focusRequest = 0
}

extension View {
    /// A pane's toolbar with Record alone (and search, if given).
    func paneToolbar(search: PaneSearch? = nil) -> some View {
        modifier(PaneToolbar<EmptyView>(search: search, items: nil))
    }

    /// A pane's toolbar: `items` as one group (shown while `showsItems`),
    /// then search if given, then Record. Hiding the items keeps the
    /// toolbar itself, so Record stays the same control and still morphs.
    func paneToolbar<Items: View>(
        search: PaneSearch? = nil, showsItems: Bool = true, @ViewBuilder items: () -> Items
    ) -> some View {
        modifier(PaneToolbar(search: search, items: showsItems ? items() : nil))
    }
}

private struct PaneToolbar<Items: View>: ViewModifier {
    let search: PaneSearch?
    let items: Items?

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.toolbar {
                ToolbarSpacer(.flexible)
                if let items {
                    ToolbarItemGroup { items }
                    ToolbarSpacer(.fixed)
                }
                if let search {
                    // Its own field, not `.searchable`: the system's search
                    // item always goes last, and Record's place is last.
                    ToolbarItem { ToolbarSearchField(search: search) }
                    ToolbarSpacer(.fixed)
                }
                // The control draws its own glass, so Record can morph into
                // the transport; the toolbar's shared glass would sit under it.
                ToolbarItem { RecordControl() }
                    .sharedBackgroundVisibility(.hidden)
            }
        } else {
            beforeGlass(content)
        }
        #else
        beforeGlass(content)
        #endif
    }

    /// macOS 14 and 15: the same items in the same order; search is the
    /// system's, at the far end.
    private func beforeGlass(_ content: Content) -> some View {
        content.toolbar {
            if let items {
                ToolbarItemGroup { items }
            }
            if let search {
                ToolbarItem { ToolbarSearchField(search: search) }
            }
            ToolbarItem { RecordControl() }
        }
    }
}

// MARK: - search

/// The toolbar's search field: AppKit's own, so it looks and behaves as
/// every Mac search field does (the clear button, Escape, VoiceOver).
private struct ToolbarSearchField: NSViewRepresentable {
    let search: PaneSearch

    func makeCoordinator() -> Coordinator { Coordinator(text: search.text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = search.prompt
        field.delegate = context.coordinator
        field.sendsWholeSearchString = false
        field.translatesAutoresizingMaskIntoConstraints = false
        field.widthAnchor.constraint(equalToConstant: 200).isActive = true
        context.coordinator.focusRequest = search.focusRequest
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = search.text
        if field.stringValue != search.text.wrappedValue {
            field.stringValue = search.text.wrappedValue
        }
        if context.coordinator.focusRequest != search.focusRequest {
            context.coordinator.focusRequest = search.focusRequest
            DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        var focusRequest = 0

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

// MARK: - title

extension View {
    /// The pane's name and a line about it, where a Mac window shows them:
    /// the toolbar's title and subtitle (no 24-point title in the content).
    /// The offscreen renderer, which draws no toolbar, reads them from a
    /// preference.
    func paneTitle(_ title: String, subtitle: String = "") -> some View {
        navigationTitle(title)
            .navigationSubtitle(subtitle)
            .preference(key: PaneTitleKey.self, value: PaneTitle(title: title, subtitle: subtitle))
    }
}

struct PaneTitle: Equatable {
    var title: String
    var subtitle: String
}

struct PaneTitleKey: PreferenceKey {
    static let defaultValue: PaneTitle? = nil

    static func reduce(value: inout PaneTitle?, nextValue: () -> PaneTitle?) {
        value = value ?? nextValue()
    }
}
