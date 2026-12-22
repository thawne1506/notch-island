//
//  NotchSortPicker.swift
//  DynamicIsland
//
//  The sort menu the Home pages share: what to order by, which way round,
//  and a button that keeps the order picked as the page's default.
//

import Defaults
import SwiftUI

/// An order for a page's list: a key the page knows, and a direction.
struct NotchSort: Equatable {
    var key: String
    var ascending: Bool
}

/// Each page's order for the rest of the session, by page. It starts from
/// the page's saved default and goes back to it at the next launch.
@MainActor
final class NotchSortSession: ObservableObject {
    static let shared = NotchSortSession()

    @Published private var orders: [String: NotchSort] = [:]

    func sort(for page: String, default fallback: NotchSort) -> NotchSort {
        orders[page] ?? fallback
    }

    func set(_ sort: NotchSort, for page: String) {
        orders[page] = sort
    }
}

/// Sorts `items` by `value`, smallest first when ascending. Items without a
/// value go last either way, and ties keep their order.
func notchSorted<Item, Value: Comparable>(
    _ items: [Item],
    ascending: Bool,
    by value: (Item) -> Value?
) -> [Item] {
    let keyed = items.enumerated().map { (offset: $0.offset, item: $0.element, value: value($0.element)) }
    return keyed.sorted { a, b in
        switch (a.value, b.value) {
        case (nil, nil): return a.offset < b.offset
        case (nil, _): return false
        case (_, nil): return true
        case let (x?, y?):
            if x == y { return a.offset < b.offset }
            return ascending ? x < y : x > y
        }
    }.map(\.item)
}

/// The sort button of a page's header: tinted while the order isn't the default.
struct NotchSortButton: View {
    let options: [(id: String, title: String)]
    let sort: NotchSort
    let defaultSort: NotchSort
    let change: (NotchSort) -> Void
    let setDefault: () -> Void
    @Binding var isPresented: Bool

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(sort == defaultSort ? Color.white.opacity(0.6) : Color.accentColor)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(String(localized: "Sort by \(options.first { $0.id == sort.key }?.title ?? "")"))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            NotchSortPicker(
                options: options,
                sort: sort,
                defaultSort: defaultSort,
                change: change,
                setDefault: setDefault
            )
        }
    }
}

/// The sort menu: the keys, then Ascending and Descending; Set as Default
/// in the top right corner.
struct NotchSortPicker: View {
    let options: [(id: String, title: String)]
    @State var sort: NotchSort
    @State var defaultSort: NotchSort
    let change: (NotchSort) -> Void
    let setDefault: () -> Void
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("Sort By")
                    .font(.callout.weight(.semibold))
                Spacer(minLength: 8)
                Button("Set as Default") {
                    setDefault()
                    defaultSort = sort
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(sort == defaultSort)
                .help(String(localized: "Open this page sorted this way from now on"))
            }

            VStack(alignment: .leading, spacing: 2) {
                ForEach(options, id: \.id) { option in
                    row(id: option.id, title: option.title, isOn: sort.key == option.id) {
                        update { $0.key = option.id }
                    }
                }
                Divider().padding(.vertical, 4)
                row(id: "ascending", title: String(localized: "Ascending"), isOn: sort.ascending) {
                    update { $0.ascending = true }
                }
                row(id: "descending", title: String(localized: "Descending"), isOn: !sort.ascending) {
                    update { $0.ascending = false }
                }
            }
        }
        .frame(width: 220)
        .padding(14)
    }

    private func update(_ edit: (inout NotchSort) -> Void) {
        edit(&sort)
        change(sort)
    }

    private func row(id: String, title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .opacity(isOn ? 1 : 0)
                    .frame(width: 14)
                Text(title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovered == id ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? id : (hovered == id ? nil : hovered) }
    }
}
